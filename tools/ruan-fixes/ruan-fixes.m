// Ruan Fixes: menu-bar fallbacks for what macOS itself does not provide on the Redmi Pad Pro 5G port. It stays out of the
// way where the system works: the Rotation menu only shows while System Settings cannot rotate this display.
// Rotation as in ../ruan-rot (SLSSetDisplayRotation via dlsym, then ruan-touch-rotate on NativeLegacyDisplay).
// On-screen keyboard: our own non-activating panel (Apple's Accessibility Keyboard does not appear on this port).
// Build: ./build.sh. Log: /Users/Shared/ruan-fixes.log. Settings: defaults domain com.ruan.fixes (Info.plist is embedded).
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <stdarg.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include "keymap.h"
#include "orient.h"

static FILE *logfile;
static int (*slsSetRotation)(uint32_t, int);
static CFDictionaryRef (*slsCopyDisplayInfo)(uint32_t);

// Private IOHIDEventSystemClient API (exported by IOKit, not in the SDK headers).
typedef void (*HIDEventCallback)(void *target, void *refcon, CFTypeRef service, CFTypeRef event);
static CFTypeRef (*hidCreate)(CFAllocatorRef);
static CFArrayRef (*hidCopyServices)(CFTypeRef);
static void (*hidSetMatching)(CFTypeRef, CFDictionaryRef);
static void (*hidRegister)(CFTypeRef, HIDEventCallback, void *, void *);
static void (*hidSchedule)(CFTypeRef, CFRunLoopRef, CFStringRef);
static CFTypeRef (*hidSvcCopyProp)(CFTypeRef, CFStringRef);
static Boolean (*hidSvcSetProp)(CFTypeRef, CFStringRef, CFTypeRef);
static uint32_t (*hidEventType)(CFTypeRef);
static double (*hidEventFloat)(CFTypeRef, uint32_t);
enum { kHIDEventTypeAccelerometer = 13 };   // IOHIDEventTypes.h; its fields are (type << 16) + 0, 1, 2 for x, y, z

enum { SensorNone, SensorHID, SensorRuanAccel };
static int sensorKind;
static double gx, gy, gz, sampleTime = -1e9;
static io_service_t accelService;

__attribute__((format(printf, 1, 2))) static void say(const char *fmt, ...) {
  char line[2048], stamp[32];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(line, sizeof line, fmt, ap);
  va_end(ap);
  time_t now = time(NULL);
  strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
  fprintf(stderr, "ruan-fixes: %s\n", line);
  if (logfile) {
    fprintf(logfile, "%s [%d] %s\n", stamp, getpid(), line);
    fflush(logfile);
  }
}

static double now_s(void) { return CFAbsoluteTimeGetCurrent(); }
static BOOL valid(int a) { return a == 0 || a == 90 || a == 180 || a == 270; }
static int rotation(void) { return (int)CGDisplayRotation(CGMainDisplayID()); }
static const char *sensorName(void) {
  return sensorKind == SensorHID ? "HID accelerometer" : sensorKind == SensorRuanAccel ? "RuanAccel ruan-accel" : "none";
}

// Same as ruan-rot: WindowServer rotates without telling the driver, so tell RuanTouch through the framebuffer.
static void touch(int r) {
  io_service_t fb = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NativeLegacyDisplay"));
  if (!fb) {
    say("touch: no NativeLegacyDisplay service, touch rotation not set");
    return;
  }
  CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &r);
  kern_return_t kr = IORegistryEntrySetCFProperty(fb, CFSTR("ruan-touch-rotate"), n);
  say("touch: ruan-touch-rotate=%d -> %#x%s", r, kr, kr ? " (kernel without the ruan-touch-rotate patch, or not allowed)" : "");
  CFRelease(n);
  IOObjectRelease(fb);
}

// System Settings offers Rotation itself for this display: then the app's rotation items stay hidden.
static BOOL systemCanRotate(void) {
  CGDirectDisplayID d = CGMainDisplayID();
  if (CGDisplayIsBuiltin(d) || !slsCopyDisplayInfo) return NO;
  CFDictionaryRef dict = slsCopyDisplayInfo(d);
  CFTypeRef v = dict ? CFDictionaryGetValue(dict, CFSTR("kCGDisplaySupportsRotation")) : NULL;
  BOOL yes = v && CFGetTypeID(v) == CFBooleanGetTypeID() && CFBooleanGetValue(v);
  if (dict) CFRelease(dict);
  return yes;
}

static void hidEvent(void *target, void *refcon, CFTypeRef service, CFTypeRef event) {
  (void)target, (void)refcon, (void)service;
  if (hidEventType(event) != kHIDEventTypeAccelerometer) return;
  uint32_t f = kHIDEventTypeAccelerometer << 16;
  gx = hidEventFloat(event, f), gy = hidEventFloat(event, f + 1), gz = hidEventFloat(event, f + 2);
  sampleTime = now_s();
}

static int intProp(CFTypeRef svc, CFStringRef key) {
  CFTypeRef v = hidSvcCopyProp(svc, key);
  int n = -1;
  if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberIntType, &n);
  if (v) CFRelease(v);
  return n;
}

// Sensor sources in order: HID accelerometer service (Apple vendor 0xff00/3 or HID sensor page 0x20/0x73), then an
// IORegistry service named RuanAccel with property ruan-accel = (x, y, z). Both must give gravity in panel coordinates.
static void probeSensor(void) {
  static CFTypeRef client;
  if (sensorKind) return;
  if (hidCreate && hidCopyServices && hidSetMatching && hidRegister && hidSchedule && hidSvcCopyProp && hidEventType && hidEventFloat) {
    if (!client) client = hidCreate(kCFAllocatorDefault);
    CFArrayRef svcs = client ? hidCopyServices(client) : NULL;   // unentitled clients may see none: that is "no sensor"
    for (CFIndex i = 0; svcs && i < CFArrayGetCount(svcs) && !sensorKind; i++) {
      CFTypeRef svc = CFArrayGetValueAtIndex(svcs, i);
      int page = intProp(svc, CFSTR("PrimaryUsagePage")), usage = intProp(svc, CFSTR("PrimaryUsage"));
      if (!((page == 0xff00 && usage == 3) || (page == 0x20 && usage == 0x73))) continue;
      hidSetMatching(client, (__bridge CFDictionaryRef)@{@"PrimaryUsagePage" : @(page), @"PrimaryUsage" : @(usage)});
      hidRegister(client, hidEvent, NULL, NULL);
      hidSchedule(client, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
      if (hidSvcSetProp) hidSvcSetProp(svc, CFSTR("ReportInterval"), (__bridge CFNumberRef)@100000);   // 10 Hz, in us
      sensorKind = SensorHID;
      say("sensor: HID accelerometer usage %#x/%#x", page, usage);
    }
    if (svcs) CFRelease(svcs);
  }
  if (!sensorKind && (accelService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("RuanAccel")))) {
    sensorKind = SensorRuanAccel;
    say("sensor: RuanAccel service found");
  }
}

static void readRuanAccel(void) {
  CFTypeRef v = IORegistryEntryCreateCFProperty(accelService, CFSTR("ruan-accel"), NULL, 0);
  double g[3];
  if (v && CFGetTypeID(v) == CFArrayGetTypeID() && CFArrayGetCount(v) >= 3) {
    int ok = 1;
    for (int i = 0; i < 3; i++) {
      CFTypeRef n = CFArrayGetValueAtIndex(v, i);
      ok &= CFGetTypeID(n) == CFNumberGetTypeID() && CFNumberGetValue(n, kCFNumberDoubleType, &g[i]);
    }
    if (ok) gx = g[0], gy = g[1], gz = g[2], sampleTime = now_s();
  }
  if (v) CFRelease(v);
}

// RuanTune: the staged kernel/ruan-tune.patch publishes "RuanTune" {caps, values} on RuanBacklight and takes {"ruan-tune": {...}}.
static io_service_t tuneService(void) {
  return IOServiceGetMatchingService(kIOMainPortDefault, (__bridge_retained CFDictionaryRef)
      @{@"IOProviderClass" : @"IOService", @"IOPropertyExistsMatch" : @"RuanTune"});   // the call consumes the dictionary
}
static NSDictionary *tuneInfo(void) {
  io_service_t s = tuneService();
  if (!s) return nil;
  NSDictionary *d = CFBridgingRelease(IORegistryEntryCreateCFProperty(s, CFSTR("RuanTune"), NULL, 0));
  IOObjectRelease(s);
  return [d isKindOfClass:NSDictionary.class] ? d : nil;
}
static BOOL tuneHas(NSString *cap) {
  NSArray *c = tuneInfo()[@"caps"];
  return [c isKindOfClass:NSArray.class] && [c containsObject:cap];
}
static kern_return_t tuneSet(NSDictionary *req) {
  io_service_t s = tuneService();
  kern_return_t kr = s ? IORegistryEntrySetCFProperty(s, CFSTR("ruan-tune"), (__bridge CFDictionaryRef)req) : kIOReturnNotFound;
  if (s) IOObjectRelease(s);
  say("tune %s -> %#x", [req.description stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String, kr);
  return kr;
}

// On-screen keyboard, "Built-in keyboard" off: the system's Accessibility Keyboard (AssistiveControl), shown and hidden as
// System Settings does. On this port it launches but never appears, hence the built-in panel below (the default).
static NSString *keyboardAppPath(void) {
  for (NSString *p in @[ @"/System/Library/CoreServices/AssistiveControl.app", @"/System/Library/Input Methods/Assistive Control.app" ])
    if ([NSFileManager.defaultManager fileExistsAtPath:p]) return p;
  return nil;
}
static NSString *keyboardBundleId(void) {
  NSString *p = keyboardAppPath();
  return p ? [NSBundle bundleWithPath:p].bundleIdentifier : nil;
}
static NSArray<NSRunningApplication *> *keyboardRunning(void) {
  NSString *bid = keyboardBundleId();
  return bid ? [NSRunningApplication runningApplicationsWithBundleIdentifier:bid] : @[];
}
static void setKeyboard(BOOL show) {
  // The key System Settings > Accessibility > Keyboard writes; AssistiveControl reads it. The write may be refused (TCC): then
  // launching/quitting the app below is what shows/hides it.
  CFPreferencesSetAppValue(CFSTR("virtualKeyboardOnOff"), show ? kCFBooleanTrue : kCFBooleanFalse, CFSTR("com.apple.universalaccess"));
  CFPreferencesAppSynchronize(CFSTR("com.apple.universalaccess"));
  if (!show) {
    for (NSRunningApplication *a in keyboardRunning()) [a terminate];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      for (NSRunningApplication *a in keyboardRunning()) [a forceTerminate];
    });
    say("keyboard: hide");
    return;
  }
  NSString *p = keyboardAppPath();
  if (!p) {
    say("keyboard: AssistiveControl.app not found");
    return;
  }
  NSWorkspaceOpenConfiguration *c = [NSWorkspaceOpenConfiguration configuration];
  c.activates = NO;   // keep the text field focused
  [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:p] configuration:c
                                  completionHandler:^(NSRunningApplication *app, NSError *err) {
                                    say("keyboard: open %s: %s", p.UTF8String, err ? err.localizedDescription.UTF8String : app ? "ok" : "?");
                                  }];
}

// Built-in on-screen keyboard: a borderless non-activating panel that never becomes key, so the frontmost app keeps focus and
// gets the keys through CGEventPost. Posting needs the Accessibility permission; without it keys do nothing and the bar asks.
static BOOL keyboardAutoShown;
static NSPanel *kbPanel;
enum { kKbBar = 40, kKbGap = 6, kKbMinKey = 44 };
static const CGFloat kKbMinHeight = kKbBar + 5 * kKbGap + 4 * kKbMinKey;
static const CGEventFlags kCombo = kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;

static void openAXSettings(void) {
  AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef) @{(__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES});
  [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

// text: the characters to type whatever the layout; nil with Ctrl/Option/Cmd so the system maps the key code (shortcuts, Option chars).
static void postKey(CGKeyCode code, NSString *text, CGEventFlags flags) {
  if (!AXIsProcessTrusted()) return;
  UniChar buf[4];
  UniCharCount n = text ? MIN(text.length, 4u) : 0;
  if (n) [text getCharacters:buf range:NSMakeRange(0, n)];
  for (int down = 1; down >= 0; down--) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
    if (!e) return;
    CGEventSetFlags(e, flags);
    if (n) CGEventKeyboardSetUnicodeString(e, n, buf);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
  }
}

// Row tokens: one character = a character key, otherwise a kKbSpecial. code -1 = modifier (mod), -2 = page switch.
typedef struct { const char *tok, *label; int code; float w; CGEventFlags mod; BOOL rep; } KbSpecial;
static const KbSpecial kKbSpecial[] = {
    {"tab", "⇥", 0x30, 1.5, 0, NO},     {"del", "⌫", 0x33, 1.5, 0, YES},   {"ret", "return", 0x24, 1.5, 0, NO},
    {"esc", "esc", 0x35, 1, 0, NO},     {"space", "space", 0x31, 4, 0, NO},
    {"left", "←", 0x7B, 1, 0, YES},     {"right", "→", 0x7C, 1, 0, YES},   {"up", "↑", 0x7E, 1, 0, YES},   {"down", "↓", 0x7D, 1, 0, YES},
    {"shift", "⇧", -1, 1.5, kCGEventFlagMaskShift, NO},   {"caps", "⇪", -1, 1.5, kCGEventFlagMaskAlphaShift, NO},
    {"ctrl", "⌃ ctrl", -1, 1, kCGEventFlagMaskControl, NO}, {"opt", "⌥ opt", -1, 1, kCGEventFlagMaskAlternate, NO},
    {"cmd", "⌘ cmd", -1, 1, kCGEventFlagMaskCommand, NO},   {"123", "123", -2, 1, 0, NO},   {"ABC", "ABC", -2, 1, 0, NO},
    {"bar", "", -3, 0, 0, NO},          {"size", "⇕ size", -3, 0, 0, NO},  {"hide", "hide ▾", -3, 0, 0, NO},
};
static const KbSpecial *kbSpecial(NSString *tok) {
  for (size_t i = 0; tok.length > 1 && i < sizeof kKbSpecial / sizeof *kKbSpecial; i++)
    if ([tok isEqualToString:@(kKbSpecial[i].tok)]) return &kKbSpecial[i];
  return NULL;
}
static NSArray<NSString *> *kbRows(BOOL sym) {
  return sym ? @[ @"tab 1 2 3 4 5 6 7 8 9 0 del", @"~ ! @ # $ % ^ & * ( ) ret", @"` - _ = + [ ] { } \\ | ; :",
                  @"esc ctrl opt cmd ABC space left up down right" ]
             : @[ @"tab q w e r t y u i o p del", @"caps a s d f g h j k l ' ret", @"shift z x c v b n m , . / shift",
                  @"esc ctrl opt cmd 123 space left up down right" ];
}

static void panelShow(BOOL show);
static void kbHideByUser(void) {
  keyboardAutoShown = NO;
  [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"KeyboardShown"];
  panelShow(NO);
}

@interface RFKeyPanel : NSPanel
@end
@implementation RFKeyPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface RFKeyView : NSView
@end
@implementation RFKeyView {
  BOOL sym, caps;
  CGEventFlags armed;   // one-shot Shift/Ctrl/Option/Cmd, cleared by the next key
  NSInteger pressed;    // index of the key under the finger, -1 none
  NSTimer *repeat;
  int drag;             // 1 move, 2 height
  NSPoint dragFrom;
  NSRect frameFrom;
}

- (instancetype)initWithFrame:(NSRect)r {
  if ((self = [super initWithFrame:r])) pressed = -1;
  return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)e { (void)e; return YES; }
- (BOOL)isFlipped { return YES; }

// Bar (move / size / hide) first, then the rows; each row is stretched to the full width.
- (void)eachKey:(void (^)(NSInteger i, NSString *tok, NSRect r, BOOL *stop))b {
  NSRect bd = self.bounds;
  CGFloat W = bd.size.width, rowH = (bd.size.height - kKbBar - 5 * kKbGap) / 4, bw = 120;
  NSInteger i = 0;
  BOOL stop = NO;
  b(i++, @"bar", NSMakeRect(kKbGap, 0, W - 2 * bw - 4 * kKbGap, kKbBar), &stop);
  if (!stop) b(i++, @"size", NSMakeRect(W - 2 * bw - 2 * kKbGap, 4, bw, kKbBar - 4), &stop);
  if (!stop) b(i++, @"hide", NSMakeRect(W - bw - kKbGap, 4, bw, kKbBar - 4), &stop);
  NSArray *rows = kbRows(sym);
  for (NSUInteger ri = 0; ri < rows.count && !stop; ri++) {
    NSArray<NSString *> *toks = [rows[ri] componentsSeparatedByString:@" "];
    CGFloat units = 0;
    for (NSString *t in toks) units += kbSpecial(t) ? kbSpecial(t)->w : 1;
    CGFloat unit = (W - kKbGap * (toks.count + 1)) / units, x = kKbGap, y = kKbBar + kKbGap + ri * (rowH + kKbGap);
    for (NSString *t in toks) {
      CGFloat w = unit * (kbSpecial(t) ? kbSpecial(t)->w : 1);
      b(i++, t, NSMakeRect(x, y, w, rowH), &stop);
      if (stop) break;
      x += w + kKbGap;
    }
  }
}

- (NSString *)typed:(NSString *)tok {
  unichar c = [tok characterAtIndex:0];
  BOOL letter = c >= 'a' && c <= 'z';
  BOOL up = (armed & kCGEventFlagMaskShift) || (letter && caps && !(armed & kCombo));
  return up ? [NSString stringWithFormat:@"%C", (unichar)ansi_shifted(c)] : tok;
}

- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  [[NSColor colorWithWhite:0.11 alpha:1] setFill];
  NSRectFill(self.bounds);
  CGFloat rowH = (self.bounds.size.height - kKbBar - 5 * kKbGap) / 4;
  BOOL trusted = AXIsProcessTrusted();
  [self eachKey:^(NSInteger i, NSString *tok, NSRect r, BOOL *stop) {
    (void)stop;
    const KbSpecial *sp = kbSpecial(tok);
    BOOL on = sp && ((sp->mod & armed) || (sp->mod == kCGEventFlagMaskAlphaShift && self->caps));
    NSString *label = sp ? @(sp->label) : [self typed:tok];
    NSColor *fg = NSColor.whiteColor;
    CGFloat size = MIN(rowH * (sp ? 0.3 : 0.42), 30);
    if ([tok isEqual:@"bar"]) {
      label = trusted ? @"⠿  drag here to move, double-tap to dock"
                      : @"Typing needs Accessibility permission: tap here to open Settings";
      fg = trusted ? [NSColor colorWithWhite:0.6 alpha:1] : NSColor.systemOrangeColor;
      size = 15;
    } else {
      NSColor *bg = i == self->pressed ? NSColor.systemBlueColor
                    : on               ? [NSColor colorWithWhite:0.85 alpha:1]
                    : sp               ? [NSColor colorWithWhite:0.22 alpha:1]
                                       : [NSColor colorWithWhite:0.34 alpha:1];
      if (on && i != self->pressed) fg = NSColor.blackColor;
      [bg setFill];
      [[NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7] fill];
      if (sp && sp->code == -3) size = 15;
    }
    NSDictionary *a = @{NSFontAttributeName : [NSFont systemFontOfSize:size], NSForegroundColorAttributeName : fg};
    NSSize ls = [label sizeWithAttributes:a];
    [label drawAtPoint:NSMakePoint(NSMidX(r) - ls.width / 2, NSMidY(r) - ls.height / 2) withAttributes:a];
  }];
}

- (void)stopRepeat {
  [repeat invalidate];
  repeat = nil;
}

- (void)mouseDown:(NSEvent *)e {
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  __block NSInteger hit = -1;
  __block NSString *tok;
  [self eachKey:^(NSInteger i, NSString *t, NSRect r, BOOL *stop) {
    if (NSPointInRect(p, r)) hit = i, tok = t, *stop = YES;
  }];
  [self stopRepeat];
  if (!tok) return;
  const KbSpecial *sp = kbSpecial(tok);
  pressed = hit;
  if ([tok isEqual:@"bar"] || [tok isEqual:@"size"]) {
    pressed = -1;
    if (!AXIsProcessTrusted() && [tok isEqual:@"bar"]) openAXSettings();
    else if (e.clickCount == 2 && [tok isEqual:@"bar"]) panelShow(YES);   // re-dock at the bottom
    else drag = [tok isEqual:@"bar"] ? 1 : 2, dragFrom = NSEvent.mouseLocation, frameFrom = self.window.frame;
  } else if ([tok isEqual:@"hide"]) {
    pressed = -1;
    kbHideByUser();
  } else if (sp && sp->code == -2) {
    sym = !sym;
  } else if (sp && sp->mod == kCGEventFlagMaskAlphaShift) {
    caps = !caps;
  } else if (sp && sp->code == -1) {
    armed ^= sp->mod;
  } else {
    CGKeyCode code;
    NSString *text = nil;
    CGEventFlags flags = armed & kCombo;
    if (sp) {
      code = sp->code;
      flags |= armed & kCGEventFlagMaskShift;
      if (code >= 0x7B) flags |= kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad;   // as the hardware arrow keys
    } else {
      text = [self typed:tok];
      int shift, c = ansi_code([text characterAtIndex:0], &shift);
      code = c < 0 ? 0 : (CGKeyCode)c;
      if (shift) flags |= kCGEventFlagMaskShift;
      if (flags & kCombo) text = nil;
    }
    armed = 0;
    postKey(code, text, flags);
    if (sp && sp->rep) {
      __weak RFKeyView *weak = self;
      repeat = [NSTimer timerWithTimeInterval:0.45 repeats:NO block:^(NSTimer *t) {
        (void)t;
        RFKeyView *v = weak;
        if (!v) return;
        v->repeat = [NSTimer timerWithTimeInterval:0.07 repeats:YES block:^(NSTimer *t2) {
          if (NSEvent.pressedMouseButtons & 1) postKey(code, nil, flags);
          else [t2 invalidate];   // the up got lost
        }];
        [NSRunLoop.mainRunLoop addTimer:v->repeat forMode:NSRunLoopCommonModes];
      }];
      [NSRunLoop.mainRunLoop addTimer:repeat forMode:NSRunLoopCommonModes];
    }
  }
  self.needsDisplay = YES;
}

- (void)mouseDragged:(NSEvent *)e {
  (void)e;
  NSPoint m = NSEvent.mouseLocation;
  CGFloat dx = m.x - dragFrom.x, dy = m.y - dragFrom.y;
  if (drag == 1) [self.window setFrameOrigin:NSMakePoint(frameFrom.origin.x + dx, frameFrom.origin.y + dy)];
  if (drag == 2) {
    CGFloat maxH = MAX(kKbMinHeight, self.window.screen.visibleFrame.size.height * 0.6);
    NSRect f = frameFrom;
    f.size.height = MIN(MAX(f.size.height + dy, kKbMinHeight), maxH);   // the bottom edge stays put
    [self.window setFrame:f display:YES];
  }
}

- (void)mouseUp:(NSEvent *)e {
  (void)e;
  [self stopRepeat];
  if (drag == 2) [NSUserDefaults.standardUserDefaults setDouble:self.window.frame.size.height forKey:@"KeyboardHeight"];
  drag = 0, pressed = -1;
  self.needsDisplay = YES;
}
@end

static void kbDock(void) {
  NSRect v = (NSScreen.screens.firstObject ?: NSScreen.mainScreen).visibleFrame;
  CGFloat h = [NSUserDefaults.standardUserDefaults doubleForKey:@"KeyboardHeight"];
  h = MIN(MAX(h, kKbMinHeight), MAX(kKbMinHeight, v.size.height * 0.6));
  [kbPanel setFrame:NSMakeRect(v.origin.x, v.origin.y, v.size.width, h) display:YES];
}

static void panelShow(BOOL show) {
  if (show && !kbPanel) {
    kbPanel = [[RFKeyPanel alloc] initWithContentRect:NSMakeRect(0, 0, 800, kKbMinHeight)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered defer:NO];
    kbPanel.floatingPanel = YES;
    kbPanel.level = NSStatusWindowLevel;   // above normal windows and the Dock
    kbPanel.becomesKeyOnlyIfNeeded = YES;
    kbPanel.hidesOnDeactivate = NO;         // this accessory app is never active
    kbPanel.releasedWhenClosed = NO;
    kbPanel.worksWhenModal = YES;
    kbPanel.hasShadow = YES;
    kbPanel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary |
                                 NSWindowCollectionBehaviorIgnoresCycle;
    kbPanel.contentView = [[RFKeyView alloc] initWithFrame:NSZeroRect];
    // Rotation changes the screen size: dock again at the new width.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
                                                       (void)n;
                                                       if (kbPanel.visible) kbDock();
                                                     }];
  }
  if (show) {
    kbDock();
    [kbPanel orderFrontRegardless];
    kbPanel.contentView.needsDisplay = YES;
  } else {
    [kbPanel orderOut:nil];
  }
  say("keyboard: built-in %s%s", show ? "show" : "hide", show && !AXIsProcessTrusted() ? " (no Accessibility permission: typing is off)" : "");
}

static BOOL builtinKeyboard(void) { return [NSUserDefaults.standardUserDefaults boolForKey:@"BuiltinKeyboard"]; }
static BOOL keyboardVisible(void) { return builtinKeyboard() ? kbPanel.visible : keyboardRunning().count > 0; }
static void showKeyboard(BOOL show) { builtinKeyboard() ? panelShow(show) : setKeyboard(show); }

// Show keyboard when typing: one AXObserver on the frontmost app's focused-element changes.
static AXObserverRef focusObs;
static void focusChanged(AXObserverRef o, AXUIElementRef el, CFStringRef n, void *ctx) {
  (void)o, (void)n, (void)ctx;
  CFTypeRef role = NULL;
  if (el) AXUIElementCopyAttributeValue(el, kAXRoleAttribute, &role);
  NSString *r = CFBridgingRelease(role);
  BOOL text = r && [@[ @"AXTextField", @"AXTextArea", @"AXComboBox" ] containsObject:r];   // search fields are AXTextField
  if (text && !keyboardVisible()) {
    keyboardAutoShown = YES;
    showKeyboard(YES);
  } else if (!text && keyboardAutoShown) {
    keyboardAutoShown = NO;   // only hide what this feature showed
    showKeyboard(NO);
  }
}
static void watchFocus(NSRunningApplication *app) {
  if (app && [app.bundleIdentifier isEqual:keyboardBundleId()]) return;   // tapping the keyboard itself
  if (app && app.processIdentifier == getpid()) return;   // our own alerts: AX on ourselves would also only hide the panel
  if (focusObs) {
    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(focusObs), kCFRunLoopDefaultMode);
    CFRelease(focusObs);
    focusObs = NULL;
  }
  if (!app || AXObserverCreate(app.processIdentifier, focusChanged, &focusObs) != kAXErrorSuccess) return;
  AXUIElementRef ax = AXUIElementCreateApplication(app.processIdentifier);
  AXObserverAddNotification(focusObs, ax, kAXFocusedUIElementChangedNotification, NULL);
  CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(focusObs), kCFRunLoopDefaultMode);
  CFTypeRef el = NULL;   // the new app may already sit in a text field
  AXUIElementCopyAttributeValue(ax, kAXFocusedUIElementAttribute, &el);
  focusChanged(focusObs, el, NULL, NULL);
  if (el) CFRelease(el);
  CFRelease(ax);
}

// Right-click by long-press: hold the left down; >= 600 ms within 10 px becomes a right click, otherwise the held down is replayed.
// Everything is replayed in order through CGEventPost (returning the live event would overtake the posted down).
enum { kRFSynth = 0x52464958 };   // kCGEventSourceUserData of our own events, so the tap lets them through
static CFMachPortRef tapPort;
static CGEventRef heldDown;
static CGPoint heldAt;
static unsigned heldGen;
static BOOL swallowUntilUp;
static void postSynth(CGEventRef e) {
  CGEventSetIntegerValueField(e, kCGEventSourceUserData, kRFSynth);
  CGEventPost(kCGSessionEventTap, e);
}
static void replayHeld(void) {
  if (!heldDown) return;
  heldGen++;
  postSynth(heldDown);
  CFRelease(heldDown);
  heldDown = NULL;
}
static CGEventRef tapEvent(CGEventTapProxy p, CGEventType t, CGEventRef e, void *ctx) {
  (void)p, (void)ctx;
  if (t == kCGEventTapDisabledByTimeout || t == kCGEventTapDisabledByUserInput) {
    if (tapPort) CGEventTapEnable(tapPort, true);
    return e;
  }
  if (CGEventGetIntegerValueField(e, kCGEventSourceUserData) == kRFSynth) return e;
  CGPoint at = CGEventGetLocation(e);
  if (t == kCGEventLeftMouseDown) {
    replayHeld();
    NSPoint cocoa = NSMakePoint(at.x, NSScreen.screens.firstObject.frame.size.height - at.y);   // CG is top-left based
    if (kbPanel.visible && NSPointInRect(cocoa, kbPanel.frame)) return e;   // keys need the real down (key repeat)
    heldDown = (CGEventRef)CFRetain(e), heldAt = at, swallowUntilUp = NO;
    unsigned gen = ++heldGen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      if (gen != heldGen || !heldDown) return;
      CFRelease(heldDown);
      heldDown = NULL, swallowUntilUp = YES;
      CGEventRef d = CGEventCreateMouseEvent(NULL, kCGEventRightMouseDown, heldAt, kCGMouseButtonRight);
      CGEventRef u = CGEventCreateMouseEvent(NULL, kCGEventRightMouseUp, heldAt, kCGMouseButtonRight);
      if (d && u) postSynth(d), postSynth(u);
      if (d) CFRelease(d);
      if (u) CFRelease(u);
      say("long-press: right click at %.0f,%.0f", heldAt.x, heldAt.y);
    });
    return NULL;
  }
  if (swallowUntilUp) {
    if (t == kCGEventLeftMouseUp) swallowUntilUp = NO;
    return NULL;
  }
  if (heldDown) {
    if (t != kCGEventLeftMouseUp && hypot(at.x - heldAt.x, at.y - heldAt.y) <= 10) return NULL;   // jitter while held
    CGEventRef copy = CGEventCreateCopy(e);
    replayHeld();
    if (copy) postSynth(copy), CFRelease(copy);
    return NULL;
  }
  return e;
}

// Power profiles for RuanTune; keys the kernel does not list in caps are dropped. Balanced = the boot state.
static NSDictionary *powerProfile(NSString *mode) {
  return [mode isEqual:@"low"] ? @{@"idle-us" : @20000, @"cpu-cap-mhz" : @1200, @"bl-cap-pct" : @70}
                               : @{@"idle-us" : @0, @"cpu-cap-mhz" : @0, @"bl-cap-pct" : @100};   // 0 = boot value
}

@interface RFApp : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end

@implementation RFApp {
  NSStatusItem *item;
  NSUserDefaults *defs;
  orient_state st;
  double busyUntil;
  BOOL noSampleLogged;
  NSString *powerApplied;   // profile last sent to RuanTune
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
  (void)n;
  defs = NSUserDefaults.standardUserDefaults;   // domain = the embedded CFBundleIdentifier, com.ruan.fixes
  [defs registerDefaults:@{@"Rotation" : @-1, @"RotationMenu" : @YES, @"RestoreAtLogin" : @YES, @"AutoRotate" : @NO,
                           @"Hold" : @1.0, @"LockWhileTouching" : @YES, @"AutoRotateMirror" : @NO,
                           @"KeyboardMenu" : @YES, @"KeyboardShown" : @NO, @"BuiltinKeyboard" : @YES, @"KeyboardHeight" : @290, @"KeyboardWhenTyping" : @NO, @"LongPressRightClick" : @NO,
                           @"ScreenshotMenu" : @YES, @"ResolutionMenu" : @YES, @"BatteryDetails" : @YES, @"RestartMenu" : @YES,
                           @"PowerMenu" : @YES, @"FollowLowPowerMode" : @YES, @"PowerMode" : @"balanced", @"TouchMode" : @"touch"}];
  item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
  NSImage *img = [NSImage imageWithSystemSymbolName:@"rotate.right" accessibilityDescription:@"Ruan Fixes"];
  if (img) {
    img.template = YES;
    item.button.image = img;
  } else {
    item.button.title = @"RF";   // no SF Symbols on the port: a nil image would leave the item invisible
  }
  item.button.toolTip = @"Ruan Fixes";
  item.menu = [NSMenu new];
  item.menu.delegate = self;
  probeSensor();
  say("started: bundle %s, rotation %d, built-in %d, system rotation %d, sensor %s",
      NSBundle.mainBundle.bundleIdentifier.UTF8String ?: "(none)", rotation(), CGDisplayIsBuiltin(CGMainDisplayID()),
      systemCanRotate(), sensorName());
  st = (orient_state){[self toSensor:rotation()], -1, 0};
  // Restore at login, after WindowServer settled, and only when the system did not restore it itself.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    int saved = (int)[self->defs integerForKey:@"Rotation"];
    if ([self->defs boolForKey:@"RestoreAtLogin"] && valid(saved) && saved != rotation() && !systemCanRotate()) {
      say("restore: %d -> %d", rotation(), saved);
      [self rotateTo:saved];
    }
  });
  [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
  // v2: keyboard state and kernel knobs from the last session, the long-press tap, the focus observer, Low Power Mode.
  if ([defs boolForKey:@"KeyboardMenu"] && [defs boolForKey:@"KeyboardShown"] && !keyboardVisible()) showKeyboard(YES);
  if (![[defs stringForKey:@"TouchMode"] isEqual:@"touch"] && tuneHas(@"touch-mode")) tuneSet(@{@"touch-mode" : [defs stringForKey:@"TouchMode"]});
  [self applyPower];
  [self syncTap];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applyPower) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
  [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(appActivated:)
                                                         name:NSWorkspaceDidActivateApplicationNotification object:nil];
  if ([defs boolForKey:@"KeyboardWhenTyping"] && AXIsProcessTrusted()) watchFocus(NSWorkspace.sharedWorkspace.frontmostApplication);
}

- (void)appActivated:(NSNotification *)n {
  if ([defs boolForKey:@"KeyboardMenu"] && [defs boolForKey:@"KeyboardWhenTyping"] && AXIsProcessTrusted())
    watchFocus(n.userInfo[NSWorkspaceApplicationKey]);
}

- (void)syncTap {
  BOOL want = [defs boolForKey:@"LongPressRightClick"] && AXIsProcessTrusted();
  if (want && !tapPort) {
    CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp) | CGEventMaskBit(kCGEventLeftMouseDragged);
    tapPort = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, tapEvent, NULL);
    if (tapPort) {
      CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, tapPort, 0);
      CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
      CFRelease(src);
    }
    say("long-press: event tap %s", tapPort ? "on" : "refused");
  } else if (!want && tapPort) {
    replayHeld();
    CFMachPortInvalidate(tapPort);
    CFRelease(tapPort);
    tapPort = NULL;
    say("long-press: event tap off");
  }
}

// Low Power Mode is the system's own switch: when FollowLowPowerMode is on it picks our Low Power profile; otherwise the saved mode.
- (void)applyPower {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSString *mode = [self->defs boolForKey:@"FollowLowPowerMode"] && NSProcessInfo.processInfo.lowPowerModeEnabled
                         ? @"low" : [self->defs stringForKey:@"PowerMode"];
    if ([mode isEqual:self->powerApplied] || (!self->powerApplied && [mode isEqual:@"balanced"])) return;   // boot state = balanced
    NSArray *caps = tuneInfo()[@"caps"];
    if (![caps isKindOfClass:NSArray.class]) return;
    NSMutableDictionary *req = [NSMutableDictionary dictionary];
    [powerProfile(mode) enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
      (void)stop;
      if ([caps containsObject:k]) req[k] = v;
    }];
    if (req.count && tuneSet(req) == KERN_SUCCESS) self->powerApplied = mode;
  });
}

// Panel angle <-> sensor sector; AutoRotateMirror swaps 90/270 if the sensor's handedness is the other way round.
- (int)toSensor:(int)a {
  return [defs boolForKey:@"AutoRotateMirror"] ? (360 - a) % 360 : a;
}

- (void)rotateTo:(int)angle {
  if (!slsSetRotation) {
    say("rotate %d: SLSSetDisplayRotation not found in SkyLight", angle);
    return;
  }
  CGDirectDisplayID d = CGMainDisplayID();
  int err = slsSetRotation(d, angle);
  say("SLSSetDisplayRotation(%#x, %d) = %d (was %d)", d, angle, err, rotation());
  busyUntil = now_s() + 2.5;
  // The change takes 0.4-1.9 s and bogus calls return 0 too, so read back later without blocking the menu.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    int now = rotation();
    say("rotation now %d, %zux%zu", now, CGDisplayPixelsWide(d), CGDisplayPixelsHigh(d));
    if (valid(now)) touch(now / 90);
  });
}

- (void)tick {
  if (![defs boolForKey:@"AutoRotate"] || !sensorKind || now_s() < busyUntil) return;
  if (sensorKind == SensorRuanAccel) readRuanAccel();
  if (now_s() - sampleTime > 1) {
    if (!noSampleLogged) say("auto-rotate: %s gives no samples", sensorName());
    noSampleLogged = YES;
    return;
  }
  noSampleLogged = NO;
  if ([defs boolForKey:@"LockWhileTouching"] && (NSEvent.pressedMouseButtons & 1)) {
    st.candidate = -1;   // a finger is down: start the hold over once it lifts
    return;
  }
  st.current = [self toSensor:rotation()];   // follow manual changes
  int r = orient_step(&st, gx, gy, gz, now_s(), [defs doubleForKey:@"Hold"]);
  if (r >= 0) {
    say("auto-rotate: gravity %.2f %.2f %.2f -> %d", gx, gy, gz, [self toSensor:r]);
    [self rotateTo:[self toSensor:r]];
  }
}

- (NSMenuItem *)add:(NSMenu *)m title:(NSString *)t action:(SEL)a tag:(NSInteger)tag on:(BOOL)on {
  NSMenuItem *i = [m addItemWithTitle:t action:a keyEquivalent:@""];
  i.target = self;
  i.tag = tag;
  i.state = on ? NSControlStateValueOn : NSControlStateValueOff;
  if (!a) i.enabled = NO;
  return i;
}

- (NSMenu *)sub:(NSMenu *)m title:(NSString *)t {
  NSMenu *s = [[NSMenu alloc] initWithTitle:t];
  [m setSubmenu:s forItem:[self add:m title:t action:@selector(noop:) tag:0 on:NO]];
  return s;
}

- (void)toggle:(NSMenu *)m title:(NSString *)t key:(NSString *)key {
  [self add:m title:t action:@selector(toggleKey:) tag:0 on:[defs boolForKey:key]].representedObject = key;
}

- (void)menuNeedsUpdate:(NSMenu *)m {
  [m removeAllItems];
  m.autoenablesItems = NO;
  probeSensor();
  [self add:m title:@"Ruan Fixes" action:nil tag:0 on:NO];
  if ([defs boolForKey:@"RotationMenu"]) {
    if (systemCanRotate()) {
      [self add:m title:@"Rotation: use System Settings > Displays" action:nil tag:0 on:NO];
    } else if (!slsSetRotation) {
      [self add:m title:@"Rotation (SkyLight unavailable)" action:nil tag:0 on:NO];
    } else {
      NSMenu *r = [self sub:m title:@"Rotation"];
      int cur = rotation();
      NSArray *names = @[ @"Standard", @"90°", @"180°", @"270°" ];
      for (int a = 0; a < 360; a += 90) [self add:r title:names[a / 90] action:@selector(pickRotation:) tag:a on:a == cur];
    }
  }
  if (!sensorKind) {
    [self add:m title:@"Auto-rotate (no sensor yet)" action:nil tag:0 on:NO];
  } else {
    [self toggle:m title:@"Auto-rotate" key:@"AutoRotate"];
    NSMenu *s = [self sub:m title:@"Smoothing"];
    double hold = [defs doubleForKey:@"Hold"];
    for (NSNumber *h in @[ @500, @1000, @2000 ])
      [self add:s title:[NSString stringWithFormat:@"%g s hold", h.intValue / 1000.0] action:@selector(pickHold:)
            tag:h.intValue on:fabs(hold * 1000 - h.intValue) < 1];
    [s addItem:NSMenuItem.separatorItem];
    [self toggle:s title:@"Lock while touching" key:@"LockWhileTouching"];
  }
  [self addV2:m];
  [m addItem:NSMenuItem.separatorItem];
  NSMenu *f = [self sub:m title:@"Features"];
  [self toggle:f title:@"Rotation menu" key:@"RotationMenu"];
  [self toggle:f title:@"Restore rotation at login" key:@"RestoreAtLogin"];
  [self toggle:f title:@"Auto-rotate" key:@"AutoRotate"];
  [self toggle:f title:@"On-screen keyboard menu" key:@"KeyboardMenu"];
  [self toggle:f title:@"Built-in keyboard" key:@"BuiltinKeyboard"];
  [self toggle:f title:@"Show keyboard when typing" key:@"KeyboardWhenTyping"];
  [self toggle:f title:@"Right-click by long-press" key:@"LongPressRightClick"];
  [self toggle:f title:@"Screenshot menu" key:@"ScreenshotMenu"];
  [self toggle:f title:@"Resolution menu" key:@"ResolutionMenu"];
  [self toggle:f title:@"Battery details" key:@"BatteryDetails"];
  [self toggle:f title:@"Restart menu (Android / fastboot)" key:@"RestartMenu"];
  [self toggle:f title:@"Power mode menu" key:@"PowerMenu"];
  [self toggle:f title:@"Follow macOS Low Power Mode" key:@"FollowLowPowerMode"];
  [self add:m title:@"About / Status…" action:@selector(status:) tag:0 on:NO];
  [m addItem:NSMenuItem.separatorItem];
  [self add:m title:@"Quit Ruan Fixes" action:@selector(quit:) tag:0 on:NO];
}

- (void)addV2:(NSMenu *)m {
  BOOL ax = AXIsProcessTrusted();
  if ([defs boolForKey:@"KeyboardMenu"]) {
    if (!builtinKeyboard() && !keyboardAppPath()) [self add:m title:@"Keyboard (Accessibility Keyboard not found)" action:nil tag:0 on:NO];
    else [self add:m title:@"On-screen keyboard" action:@selector(toggleKeyboard:) tag:0 on:keyboardVisible()];
  }
  if (!ax && ([defs boolForKey:@"LongPressRightClick"] ||
              ([defs boolForKey:@"KeyboardMenu"] && ([defs boolForKey:@"KeyboardWhenTyping"] || builtinKeyboard()))))
    [self add:m title:@"Needs Accessibility permission: open Settings…" action:@selector(openAccessibility:) tag:0 on:NO];
  if ([defs boolForKey:@"ScreenshotMenu"]) {
    [self add:m title:@"Take screenshot" action:@selector(screenshot:) tag:0 on:NO];
    [self add:m title:@"Screenshot (selection)" action:@selector(screenshot:) tag:1 on:NO];
  }
  if ([defs boolForKey:@"ResolutionMenu"]) [self addResolution:m];
  if ([defs boolForKey:@"BatteryDetails"]) [self addBattery:m];
  NSDictionary *tune = tuneInfo();
  NSArray *caps = [tune[@"caps"] isKindOfClass:NSArray.class] ? tune[@"caps"] : @[];
  if ([defs boolForKey:@"PowerMenu"] && tune) {
    NSMenu *p = [self sub:m title:@"Power mode"];
    BOOL lpm = [defs boolForKey:@"FollowLowPowerMode"] && NSProcessInfo.processInfo.lowPowerModeEnabled;
    NSString *cur = [defs stringForKey:@"PowerMode"];
    if (lpm) [self add:p title:@"Low Power (macOS Low Power Mode is on)" action:nil tag:0 on:YES];
    [self add:p title:@"Balanced" action:lpm ? nil : @selector(pickPower:) tag:0 on:!lpm && [cur isEqual:@"balanced"]].representedObject = @"balanced";
    [self add:p title:@"Low Power" action:lpm ? nil : @selector(pickPower:) tag:0 on:!lpm && [cur isEqual:@"low"]].representedObject = @"low";
    [self add:p title:@"Performance (needs runtime GPU clock in the kernel)" action:nil tag:0 on:NO];
    [p addItem:NSMenuItem.separatorItem];
    [self add:p title:[NSString stringWithFormat:@"Now: idle %@ µs, CPU cap %@ MHz, brightness cap %@%%", tune[@"idle-us"] ?: @"?",
                                                 tune[@"cpu-cap-mhz"] ?: @"?", tune[@"bl-cap-pct"] ?: @"?"] action:nil tag:0 on:NO];
  }
  if ([caps containsObject:@"touch-mode"]) {
    NSMenu *t = [self sub:m title:@"Touch mode"];
    for (NSString *mode in @[ @"touch", @"mouse" ])
      [self add:t title:[mode isEqual:@"touch"] ? @"Touch (pointer jumps to the finger)" : @"Mouse (screen as trackpad)"
          action:@selector(pickTouchMode:) tag:0 on:[[defs stringForKey:@"TouchMode"] isEqual:mode]].representedObject = mode;
  }
  if ([caps containsObject:@"usb-mode"]) {
    NSMenu *u = [self sub:m title:@"USB mode"];
    for (NSString *mode in @[ @"device", @"host" ])
      [self add:u title:[mode isEqual:@"device"] ? @"Debug (device)" : @"Host / Dock…" action:@selector(pickUsbMode:) tag:0
             on:[tune[@"usb-mode"] isEqual:mode]].representedObject = mode;
  }
  if ([defs boolForKey:@"RestartMenu"] && [caps containsObject:@"reboot-reason"]) {
    [self add:m title:@"Restart into Android…" action:@selector(restartInto:) tag:0 on:NO];
    [self add:m title:@"Restart into fastboot…" action:@selector(restartInto:) tag:1 on:NO];
  }
}

- (void)toggleKeyboard:(id)sender {
  (void)sender;
  BOOL show = !keyboardVisible();
  keyboardAutoShown = NO;
  [defs setBool:show forKey:@"KeyboardShown"];   // re-shown at login
  showKeyboard(show);
}

- (void)openAccessibility:(id)sender {
  (void)sender;
  openAXSettings();
}

- (void)screenshot:(NSMenuItem *)i {
  NSDateFormatter *f = [NSDateFormatter new];
  f.dateFormat = @"yyyy-MM-dd 'at' HH.mm.ss";
  NSString *path = [NSString stringWithFormat:@"%@/Desktop/Screenshot %@.png", NSHomeDirectory(), [f stringFromDate:NSDate.date]];
  NSArray *args = i.tag ? @[ @"-i", path ] : @[ path ];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{   // let the menu close first
    NSError *err;
    [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/sbin/screencapture"] arguments:args error:&err
                       terminationHandler:^(NSTask *t) { say("screencapture %s -> %d", path.UTF8String, t.terminationStatus); }];
    if (err) say("screencapture: %s", err.localizedDescription.UTF8String);
  });
}

// Only modes whose backing pixels equal the panel (native, its rotation, HiDPI of it); scaled modes freeze our display driver today.
- (void)addResolution:(NSMenu *)m {
  CGDirectDisplayID d = CGMainDisplayID();
  NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(d, (__bridge CFDictionaryRef)
      @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES}));
  size_t pw0 = 1600, ph0 = 2560;   // the panel; a mode flagged native (kDisplayModeNativeFlag) overrides it
  for (id o in modes)
    if (CGDisplayModeGetIOFlags((__bridge CGDisplayModeRef)o) & 0x02000000)
      pw0 = CGDisplayModeGetPixelWidth((__bridge CGDisplayModeRef)o), ph0 = CGDisplayModeGetPixelHeight((__bridge CGDisplayModeRef)o);
  CGDisplayModeRef cur = CGDisplayCopyDisplayMode(d);
  NSMenu *s = [self sub:m title:@"Resolution"];
  NSMutableSet *seen = [NSMutableSet set];
  int scaled = 0;
  for (id o in modes) {
    CGDisplayModeRef md = (__bridge CGDisplayModeRef)o;
    size_t pw = CGDisplayModeGetPixelWidth(md), ph = CGDisplayModeGetPixelHeight(md), w = CGDisplayModeGetWidth(md), h = CGDisplayModeGetHeight(md);
    if (!((pw == pw0 && ph == ph0) || (pw == ph0 && ph == pw0))) {   // scaled HiDPI modes have other backing sizes
      scaled++;
      continue;
    }
    NSString *t = [NSString stringWithFormat:@"%zu × %zu%@", w, h, pw != w ? @" (HiDPI)" : @""];
    if ([seen containsObject:t]) continue;
    [seen addObject:t];
    [self add:s title:t action:@selector(pickMode:) tag:CGDisplayModeGetIODisplayModeID(md)
           on:cur && CGDisplayModeGetIODisplayModeID(md) == CGDisplayModeGetIODisplayModeID(cur)];
  }
  if (cur) CGDisplayModeRelease(cur);
  if (scaled) [self add:s title:[NSString stringWithFormat:@"%d scaled modes: not supported yet", scaled] action:nil tag:0 on:NO];
}

- (void)pickMode:(NSMenuItem *)i {
  CGDirectDisplayID d = CGMainDisplayID();
  NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(d, (__bridge CFDictionaryRef)
      @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES}));
  for (id o in modes)
    if (CGDisplayModeGetIODisplayModeID((__bridge CGDisplayModeRef)o) == i.tag) {
      CGError e = CGDisplaySetDisplayMode(d, (__bridge CGDisplayModeRef)o, NULL);
      say("display mode %ld (%s) -> %d", (long)i.tag, i.title.UTF8String, e);
      return;
    }
}

// IOPMPowerSource (HakiosBattery.cpp) keys, shown as far as the driver publishes them.
- (void)addBattery:(NSMenu *)m {
  io_service_t b = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMPowerSource"));
  CFMutableDictionaryRef props = NULL;
  if (b) IORegistryEntryCreateCFProperties(b, &props, NULL, 0), IOObjectRelease(b);
  NSDictionary *p = CFBridgingRelease(props);
  if (!p) {
    [self add:m title:@"Battery: no power source" action:nil tag:0 on:NO];
    return;
  }
  NSMenu *s = [self sub:m title:@"Battery"];
  NSNumber *cur = p[@"CurrentCapacity"], *max = p[@"MaxCapacity"], *mv = p[@"Voltage"], *ma = p[@"Amperage"], *t = p[@"Temperature"];
  if (cur && max) [self add:s title:[NSString stringWithFormat:@"Level: %ld%%", max.longValue ? cur.longValue * 100 / max.longValue : 0L] action:nil tag:0 on:NO];
  if (mv) [self add:s title:[NSString stringWithFormat:@"Voltage: %.2f V", mv.doubleValue / 1000] action:nil tag:0 on:NO];
  if (ma) [self add:s title:[NSString stringWithFormat:@"Current: %+ld mA", ma.longValue] action:nil tag:0 on:NO];
  if (t) [self add:s title:[NSString stringWithFormat:@"Temperature: %.1f °C", t.doubleValue / 100] action:nil tag:0 on:NO];
  [self add:s title:[NSString stringWithFormat:@"%@, %@", [p[@"ExternalConnected"] boolValue] ? @"on power" : @"on battery",
                                               [p[@"IsCharging"] boolValue] ? @"charging" : @"not charging"] action:nil tag:0 on:NO];
}

- (void)pickPower:(NSMenuItem *)i {
  [defs setObject:i.representedObject forKey:@"PowerMode"];
  [self applyPower];
}

- (void)pickTouchMode:(NSMenuItem *)i {
  if (tuneSet(@{@"touch-mode" : i.representedObject}) == KERN_SUCCESS) [defs setObject:i.representedObject forKey:@"TouchMode"];
}

// Not saved: Debug must stay the boot default, the host PC parks the tablet through it.
- (void)pickUsbMode:(NSMenuItem *)i {
  if ([i.representedObject isEqual:@"host"] && ![self confirm:@"Switch USB to Host / Dock?"
      info:@"This disconnects the USB debug link: the host PC can no longer reach or park the tablet. Without VBUS from the tablet, "
            "use a powered hub or dock. A restart goes back to Debug."]) return;
  tuneSet(@{@"usb-mode" : i.representedObject});
}

- (BOOL)confirm:(NSString *)title info:(NSString *)info {
  NSAlert *a = [NSAlert new];
  a.messageText = title;
  a.informativeText = info;
  [a addButtonWithTitle:@"Continue"];
  [a addButtonWithTitle:@"Cancel"];
  [NSApp activate];
  return [a runModal] == NSAlertFirstButtonReturn;
}

// fastboot: the kernel marks the PMIC reboot reason "bootloader", then macOS restarts normally (apps asked to quit, disks synced).
// Android: a normal restart; the board boots its default slot.
- (void)restartInto:(NSMenuItem *)i {
  if (![self confirm:i.tag ? @"Restart into fastboot?" : @"Restart into Android?"
                info:@"Apps are asked to quit first. If one cancels, the restart does not happen; for fastboot the next restart still goes there."])
    return;
  if (i.tag && tuneSet(@{@"reboot-reason" : @"bootloader"}) != KERN_SUCCESS) {
    [self confirm:@"The kernel refused the reboot reason" info:@"Nothing was changed. See /Users/Shared/ruan-fixes.log."];
    return;
  }
  NSDictionary *err;
  [[[NSAppleScript alloc] initWithSource:@"tell application \"loginwindow\" to «event aevtrest»"] executeAndReturnError:&err];
  say("restart (%s): %s", i.tag ? "fastboot" : "android", err ? [err description].UTF8String : "sent");
}

- (void)noop:(id)sender {
  (void)sender;
}

- (void)pickRotation:(NSMenuItem *)i {
  [defs setInteger:i.tag forKey:@"Rotation"];
  [self rotateTo:(int)i.tag];
}

- (void)pickHold:(NSMenuItem *)i {
  [defs setDouble:i.tag / 1000.0 forKey:@"Hold"];
}

- (void)toggleKey:(NSMenuItem *)i {
  NSString *key = i.representedObject;
  [defs setBool:![defs boolForKey:key] forKey:key];
  say("%s = %d", key.UTF8String, [defs boolForKey:key]);
  BOOL on = [defs boolForKey:key];
  if (on && [@[ @"LongPressRightClick", @"KeyboardWhenTyping", @"BuiltinKeyboard" ] containsObject:key] && !AXIsProcessTrusted())
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef) @{(__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES});
  if ([key isEqual:@"KeyboardWhenTyping"]) {
    if (on && AXIsProcessTrusted()) watchFocus(NSWorkspace.sharedWorkspace.frontmostApplication);
    if (!on) watchFocus(nil), keyboardAutoShown = NO;
  }
  if ([key isEqual:@"BuiltinKeyboard"] && (on ? keyboardRunning().count > 0 : kbPanel.visible)) {   // swap the shown keyboard
    on ? setKeyboard(NO) : panelShow(NO);
    showKeyboard(YES);
  }
  if ([key isEqual:@"FollowLowPowerMode"]) [self applyPower];
  [self syncTap];
}

- (void)status:(id)sender {
  (void)sender;
  CGDirectDisplayID d = CGMainDisplayID();
  NSAlert *a = [NSAlert new];
  a.messageText = @"Ruan Fixes";
  a.informativeText = [NSString stringWithFormat:
      @"Fixes the system does not provide on this hardware.\n\n"
       "Rotation: %d° (saved: %ld)\nDisplay: %zux%zu, %s\nSystem Settings rotation: %s\n"
       "SkyLight: SLSSetDisplayRotation %s\nSensor: %s%s\nLog: /Users/Shared/ruan-fixes.log",
      rotation(), (long)[defs integerForKey:@"Rotation"], CGDisplayPixelsWide(d), CGDisplayPixelsHigh(d),
      CGDisplayIsBuiltin(d) ? "built-in" : "external", systemCanRotate() ? "available" : "not offered",
      slsSetRotation ? "ok" : "missing", sensorName(),
      !sensorKind ? " (no accelerometer driver yet)"
      : now_s() - sampleTime < 1 ? [NSString stringWithFormat:@", gravity %.2f %.2f %.2f", gx, gy, gz].UTF8String
                                 : ", no samples"];
  [NSApp activate];
  [a runModal];
}

- (void)quit:(id)sender {
  say("quit from the menu");
  [NSApp terminate:sender];
}
@end

int main(void) {
  @autoreleasepool {
    logfile = fopen("/Users/Shared/ruan-fixes.log", "a");   // /var/log and ~/Library/Logs did not work on the tablet
    void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    if (sl) {
      slsSetRotation = dlsym(sl, "SLSSetDisplayRotation");
      slsCopyDisplayInfo = dlsym(sl, "SLSCopyDisplayInfoDictionary");
    } else {
      say("dlopen SkyLight: %s", dlerror());
    }
    hidCreate = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreate");
    hidCopyServices = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCopyServices");
    hidSetMatching = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientSetMatching");
    hidRegister = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientRegisterEventCallback");
    hidSchedule = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientScheduleWithRunLoop");
    hidSvcCopyProp = dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyProperty");
    hidSvcSetProp = dlsym(RTLD_DEFAULT, "IOHIDServiceClientSetProperty");
    hidEventType = dlsym(RTLD_DEFAULT, "IOHIDEventGetType");
    hidEventFloat = dlsym(RTLD_DEFAULT, "IOHIDEventGetFloatValue");
    static RFApp *app;   // NSApplication.delegate is weak
    app = [RFApp new];
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];   // no Dock icon
    NSApp.delegate = app;
    [NSApp run];
  }
  return 0;
}
