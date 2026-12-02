#!/bin/bash
# guard.sh: unattended safeguard, run in the background (nohup bash guard.sh &). Every 60 s it looks at the tablet and gets it
# back to fastboot when a macOS test is stuck, so nobody has to hold Power+Vol-down:
#   - DarwinBoot receiver (unixnu-ramdisk) waiting > 6 min   -> "fastboot reboot" (lands in Android) -> adb reboot bootloader
#   - macOS up (USB debug tty) but no desktop after 25 min, a GPU hang (cmd gpu HANG0), or no heartbeat for 5 min
#     -> ruan-usbdbg reboot-fastboot (the kernel marks "bootloader" in the PMIC, so panics/resets already end in fastboot)
#   - macOS idle after the desktop for 30 min with no test running and no keep file -> park in fastboot (battery)
# A running ruan-usbdbg.py (a test or a person) owns the tty: the guard then skips that round. Touch /tmp/guard-keep to keep
# macOS running; touch /tmp/guard-stop to end the guard. Log: $GUARD_LOG (default /tmp/guard.log).
U="$(cd "$(dirname "$0")/.." && pwd)/ruan-usbdbg.py"; LOG=${GUARD_LOG:-/tmp/guard.log};   mkdir -p "$(dirname "$LOG")"
say() { echo "$(date '+%m-%d %T') $*" >> "$LOG"; }
now() { date +%s; }
park_mac() { say "$1 -> reboot-fastboot"; for i in 1 2 3; do timeout 60 python3 "$U" reboot-fastboot >/dev/null 2>&1 && return; sleep 10; done; say "reboot-fastboot failed (tty dead?)"; }
rd_since=0; mac_since=0; hb_last=0; desk=0; desk_at=0; gpu_chk=0; park_android=0
say "guard start"
while [ ! -e /tmp/guard-stop ]; do
	t=$(now)
	if fastboot devices 2>/dev/null | grep -q 'unixnu-ramdisk'; then
		[ $rd_since = 0 ] && rd_since=$t
		if [ $((t - rd_since)) -gt 360 ] && ! pgrep -f 'fastboot -s unixnu-ramdisk stage' >/dev/null; then
			say "receiver waiting $((t - rd_since)) s -> fastboot reboot"; fastboot -s unixnu-ramdisk reboot >/dev/null 2>&1; park_android=1; rd_since=0
		fi
	else rd_since=0; fi
	if [ $park_android = 1 ] && adb devices 2>/dev/null | grep -q 'device$'; then
		say "Android up after a receiver reset -> adb reboot bootloader"; adb reboot bootloader >/dev/null 2>&1; park_android=0
	fi
	if [ -e /dev/ttyACM0 ]; then
		[ $mac_since = 0 ] && { mac_since=$t; hb_last=$t; desk=0; say "macOS USB tty up"; }
		if ! pgrep -f 'ruan-usbdbg.py' >/dev/null; then
			st=$(timeout 40 python3 "$U" cmd status 2>/dev/null | grep -a '^\[hb\]' | tail -1)
			if [ -n "$st" ]; then
				hb_last=$t; g=$(echo "$st" | grep -oE 'gpu=[0-9]+M' | tr -dc 0-9)
				[ "${g:-0}" -gt 100 ] && [ $desk = 0 ] && { desk=1; desk_at=$t; say "desktop (gpu ${g}M)"; }
				# no GPU-hang trigger: a HANG0 line parked two healthy boots (2026-12-02); a real hang shows as "no desktop" anyway
			fi
			if [ $((t - hb_last)) -gt 300 ]; then park_mac "no heartbeat for $((t - hb_last)) s"; mac_since=0
			elif [ $desk = 0 ] && [ $((t - mac_since)) -gt 1500 ]; then park_mac "no desktop after $((t - mac_since)) s"; mac_since=0
			elif [ $desk = 1 ] && [ ! -e /tmp/guard-keep ] && [ $((t - desk_at)) -gt 1800 ]; then park_mac "idle 30 min after desktop (no keep file)"; mac_since=0
			fi
		else hb_last=$t   # a test or a person is using the tty: the tablet is being watched, not stale
		fi
	else mac_since=0; fi
	sleep 60
done
say "guard stop"
