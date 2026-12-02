#!/bin/bash
# run-test.sh SETDIR [keep]: RAM-boot one macOS test set (a dir with ruan-ramroot-usb-macos.img, root-usb.*, trust.bundle,
# SHA256SUMS-macos, boot-macos-local.sh), wait for the desktop, collect every diagnostic into SETDIR/result-<time>.txt,
# then park the tablet in fastboot (unless "keep"). Nothing is flashed. Desktop = a Dock exec in dmesg or gpu>0 in the heartbeat.
set -u
S=${1:?set dir}; KEEP=${2:-}; U="$(cd "$(dirname "$0")/.." && pwd)/ruan-usbdbg.py"
R=$S/result-$(date +%m%d-%H%M).txt; : > "$R"; say() { echo "$*" | tee -a "$R"; }
[ -n "${NOBOOT:-}" ] || fastboot devices | grep -q . || { say "no fastboot device"; exit 1; }
say "== boot $(basename "$S") $(date +%T)"; [ -n "${NOBOOT:-}" ] || (cd "$S" && bash boot-macos-local.sh 2>&1 | tail -2) >> "$R"
for i in $(seq 1 60); do [ -e /dev/ttyACM0 ] && break; sleep 2; done
st=timeout; end=$((SECONDS+1500))
while [ $SECONDS -lt $end ]; do
	[ -e /dev/ttyACM0 ] || { st="RESET (USB port gone) $(date +%T)"; break; }
	python3 "$U" dmesg -o "$S/dmesg.log" >/dev/null 2>&1
	grep -aqE 'exec: pid [0-9]+ Dock' "$S/dmesg.log" && { st="desktop (Dock) $(date +%T)"; break; }
	g=$(timeout 30 python3 "$U" cmd status 2>/dev/null | grep -aoE 'gpu=[0-9]+M' | tail -1 | tr -dc 0-9)
	[ "${g:-0}" -gt 100 ] && { st="desktop (gpu ${g}M) $(date +%T)"; break; }
	sleep 20
done
say "== $st"; [ "${st#desktop}" = "$st" ] && exit 1
sleep 60
for c in status cpu cpufreq gpu.owners touch touch.rot gpu; do
	echo "== cmd $c" >> "$R"; timeout 40 python3 "$U" cmd $c 2>&1 | grep -avE '^\[ev\]|^$|ramoops' | head -40 >> "$R"
done
python3 "$U" dmesg -o "$S/dmesg.log" >/dev/null 2>&1
echo "== iconservicesagent exits: $(grep -ac 'exit: pid [0-9]* iconservicesagen' "$S/dmesg.log")" >> "$R"
echo "== slow waits:" >> "$R"; grep -aoE 'ruan-slow: [A-Za-z ]+ tid [0-9]+ waited [0-9]+ ms' "$S/dmesg.log" | tail -8 >> "$R"
timeout 300 python3 "$U" shot -o "$S/shot.png" --edge 640 >> "$R" 2>&1
[ -z "$KEEP" ] && { timeout 60 python3 "$U" reboot-fastboot >/dev/null 2>&1; say "== parked in fastboot"; }
say "== done $(date +%T)"
