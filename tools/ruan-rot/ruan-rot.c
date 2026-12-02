// ruan-rot: rotate the built-in display through WindowServer (SLSSetDisplayRotation) and report what the Settings > Displays
// Rotation row depends on. Design: macOS/.planning/research/fable-2026-12-02/rotation.md. Build: ./build.sh
//   ruan-rot info                 display, rotation, the io_service MonitorPanel gets (+ parent, children), safe mode
//   ruan-rot <0|90|180|270>       SLSSetDisplayRotation, then read back
//   ruan-rot touch <0|1|2|3>      set the kernel's touch rotation only (1 = 90, 3 = 270), to fix a wrong direction by hand
//   ruan-rot watch-file <path>    info once, then every 2 s: if <path> holds an angle, apply it and delete the file
// Every line goes to stdout and to /var/log/ruan-rot.log (~/Library/Logs/ruan-rot.log when that is not writable).
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

static FILE *logfile;
static int (*slsSetRotation)(uint32_t, int);
static int (*slsServiceForDisplay)(uint32_t, io_service_t *);
static CFDictionaryRef (*slsCopyDisplayInfo)(uint32_t);

__attribute__((format(printf, 1, 2))) static void say(const char *fmt, ...) {
  char line[2048], stamp[32];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(line, sizeof line, fmt, ap);
  va_end(ap);
  time_t now = time(NULL);
  strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
  printf("%s\n", line);
  fflush(stdout);
  if (logfile) {
    fprintf(logfile, "%s [%d] %s\n", stamp, getpid(), line);
    fflush(logfile);
  }
}

static void open_log(void) {
  char path[1024];
  // /Users/Shared first: neither /var/log nor ~/Library/Logs was readable/writable for the agent on the tablet (2026-12-02).
  logfile = fopen("/Users/Shared/ruan-rot.log", "a");
  if (!logfile) logfile = fopen("/var/log/ruan-rot.log", "a");
  if (!logfile && getenv("HOME")) {
    snprintf(path, sizeof path, "%s/Library/Logs/ruan-rot.log", getenv("HOME"));
    logfile = fopen(path, "a");
  }
  if (!logfile) fprintf(stderr, "ruan-rot: no log file (stdout only)\n");
}

// One registry property as text: numbers in hex, anything else via CFCopyDescription.
static void prop(io_registry_entry_t e, CFStringRef key, char *out, size_t len) {
  CFTypeRef v = IORegistryEntryCreateCFProperty(e, key, NULL, 0);
  long long n = 0;
  snprintf(out, len, "absent");
  if (!v) return;
  if (CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue(v, kCFNumberLongLongType, &n)) {
    snprintf(out, len, "%#llx", n);
  } else {
    CFStringRef d = CFCopyDescription(v);
    if (!CFStringGetCString(d, out, (CFIndex)len, kCFStringEncodingUTF8)) snprintf(out, len, "(unprintable)");
    CFRelease(d);
  }
  CFRelease(v);
}

static void entry(const char *what, io_registry_entry_t e) {
  io_name_t name = "?", cls = "?";
  io_string_t path = "?";
  char probe[256], xform[256];
  IORegistryEntryGetName(e, name);
  IOObjectGetClass(e, cls);
  IORegistryEntryGetPath(e, kIOServicePlane, path);
  prop(e, CFSTR("IOFBProbeOptions"), probe, sizeof probe);
  prop(e, CFSTR("IOFBTransform"), xform, sizeof xform);
  say("  %s: %s class %s IOFBProbeOptions %s IOFBTransform %s", what, name, cls, probe, xform);
  say("    path %s", path);
}

static void state(CGDirectDisplayID d) {
  say("display %#x rotation %.0f size %zux%zu", d, CGDisplayRotation(d), CGDisplayPixelsWide(d), CGDisplayPixelsHigh(d));
}

static void info(void) {
  CGDirectDisplayID d = CGMainDisplayID();
  io_service_t s = 0, parent = 0, child;
  io_iterator_t it = 0;
  int safe = -1, err = -1;
  size_t len = sizeof safe;
  state(d);
  say("symbols: SLSSetDisplayRotation %s, SLSServiceForDisplayNumber %s, SLSCopyDisplayInfoDictionary %s",
      slsSetRotation ? "ok" : "MISSING", slsServiceForDisplay ? "ok" : "MISSING", slsCopyDisplayInfo ? "ok" : "MISSING");
  if (slsServiceForDisplay) err = slsServiceForDisplay(d, &s);
  // -[MPDisplay canChangeOrientation]: !safeMode && (service ? IOFBProbeOptions(service) & 0x400 : kCGDisplaySupportsRotation)
  say("SLSServiceForDisplayNumber: err %d service %#x%s", err, s, s ? "" : " (0: the Settings row then depends on kCGDisplaySupportsRotation)");
  if (s) {
    entry("service", s);
    if (IORegistryEntryGetParentEntry(s, kIOServicePlane, &parent) == KERN_SUCCESS) {
      entry("parent", parent);
      IOObjectRelease(parent);
    }
    if (IORegistryEntryGetChildIterator(s, kIOServicePlane, &it) == KERN_SUCCESS) {
      while ((child = IOIteratorNext(it))) {
        entry("child", child);
        IOObjectRelease(child);
      }
      IOObjectRelease(it);
    }
  }
  CFDictionaryRef dict = slsCopyDisplayInfo ? slsCopyDisplayInfo(d) : NULL;
  CFTypeRef rot = dict ? CFDictionaryGetValue(dict, CFSTR("kCGDisplaySupportsRotation")) : NULL;
  say("kCGDisplaySupportsRotation: %s", !dict ? "no display info dictionary" : !rot ? "absent"
      : CFGetTypeID(rot) == CFBooleanGetTypeID() ? (CFBooleanGetValue(rot) ? "true" : "false") : "present (not a boolean)");
  if (dict) CFRelease(dict);
  if (sysctlbyname("kern.safeboot", &safe, &len, NULL, 0)) safe = -1;
  say("kern.safeboot %d (1 hides the Rotation row)", safe);
}

// WindowServer rotates without telling the driver, so tell it: property ruan-touch-rotate on the framebuffer sets
// native_legacy_rotate, which RuanTouch reads (needs NativeLegacyDisplay.ruan-touch-rotate.patch in the kernel).
static void touch(int r) {
  io_service_t fb = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NativeLegacyDisplay"));
  if (!fb) {
    say("touch: no NativeLegacyDisplay service, touch rotation not set");
    return;
  }
  entry("framebuffer", fb);
  CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &r);
  kern_return_t kr = IORegistryEntrySetCFProperty(fb, CFSTR("ruan-touch-rotate"), n);
  say("touch: ruan-touch-rotate=%d -> %#x%s", r, kr, kr ? " (kernel without the ruan-touch-rotate patch, or not allowed)" : "");
  CFRelease(n);
  IOObjectRelease(fb);
}

static int valid(int angle) { return angle == 0 || angle == 90 || angle == 180 || angle == 270; }

static int rotate(int angle) {
  CGDirectDisplayID d = CGMainDisplayID();
  if (!slsSetRotation) {
    say("SLSSetDisplayRotation not found in SkyLight");
    return 1;
  }
  state(d);
  int err = slsSetRotation(d, angle);
  say("SLSSetDisplayRotation(%#x, %d) = %d", d, angle, err);
  sleep(2);   // the change takes 0.4-1.9 s; bogus calls return 0 too, so the read-back is the result
  state(d);
  int now = (int)CGDisplayRotation(d);
  if (valid(now)) touch(now / 90);   // the angle WindowServer really has; direction not verified on the device: `ruan-rot touch 1|3` swaps it
  return err || now != angle;
}

static void watch(const char *path) {
  say("watching %s", path);
  for (;; sleep(2)) {
    char text[32] = "", *end;
    FILE *f = fopen(path, "r");
    if (!f) continue;
    size_t n = fread(text, 1, sizeof text - 1, f);
    fclose(f);
    if (!n) continue;   // created but not written yet
    long angle = strtol(text, &end, 10);
    if (end != text && valid((int)angle)) rotate((int)angle);
    else say("%s: not an angle (0|90|180|270), ignored", path);
    if (unlink(path)) say("cannot delete %s; stopping so the request is not applied in a loop", path), exit(1);
  }
}

int main(int argc, char **argv) {
  open_log();
  void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
  if (sl) {
    slsSetRotation = dlsym(sl, "SLSSetDisplayRotation");
    slsServiceForDisplay = dlsym(sl, "SLSServiceForDisplayNumber");
    slsCopyDisplayInfo = dlsym(sl, "SLSCopyDisplayInfoDictionary");
  } else {
    say("dlopen SkyLight: %s", dlerror());
  }
  char *end = "x";
  long angle = argc == 2 ? strtol(argv[1], &end, 10) : -1;
  if (argc == 2 && !strcmp(argv[1], "info")) return info(), 0;
  if (argc == 3 && !strcmp(argv[1], "touch") && strlen(argv[2]) == 1 && argv[2][0] >= '0' && argv[2][0] <= '3') return touch(argv[2][0] - '0'), 0;
  if (argc == 3 && !strcmp(argv[1], "watch-file")) return info(), watch(argv[2]), 0;
  if (argc == 2 && !*end && valid((int)angle)) return rotate((int)angle);
  fprintf(stderr, "usage: ruan-rot info | <0|90|180|270> | touch <0|1|2|3> | watch-file <path>\n");
  return 2;
}
