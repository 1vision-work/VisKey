// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// vkdrive.m — in-VM typing driver for VisKey end-to-end tests.
// Posts real CGEvent key events at the HID tap (so VisKey's HID-level event tap sees them like
// hardware keys) and reads the resulting text back from the focused element via Accessibility.
//
// Build:  clang -fobjc-arc -O2 vkdrive.m -framework Cocoa -framework ApplicationServices -framework Carbon -o vkdrive
// Usage:
//   vkdrive run <cases.jsonl> <delay_ms> [settle_ms] [clear_keys] [prefix_keys] [expected_role] [readback_file|@title]   one JSON object per line {"id":..,"keys":".."}
//                                                      -> prints JSONL {"id":..,"got":..,"pre":..}
//   vkdrive type <delay_ms> <keys>                      type a token string once
//   vkdrive read                                        print focused element value
//   vkdrive readtitle                                   print the front window title
//   vkdrive activate <bundle-id>                        bring app to front
//   vkdrive focus <AXRole>                              focus the first element with that role in the front window
//   vkdrive info                                        frontmost app + focused element role
//   vkdrive axinfo                                      focused element: pid, app, role, subrole, value, selection
//   vkdrive stall <ms> <count> <gap_ms>                 ask VisKey to block its main thread <ms>, <count> times
//                                                      (needs `defaults write org.viskey.inputmethod debugStallHook -bool true`)
//   vkdrive sh "<cmd>"                                  run a shell command under VKDrive's TCC identity
//   vkdrive foreigntap <recreate|dropsynthetic|copy> <latency_ms>   another app's key tap (see foreignCb), until killed
// Key token syntax: plain ASCII is typed as-is (US layout; uppercase/symbols use Shift).
//   {BS} {DEL} {LEFT} {RIGHT} {UP} {DOWN} {HOME} {END} {ENTER} {TAB} {ESC} {SPACE}
//   {CMD+x} {CTRL+x} {OPT+x}   {SLEEP:ms}   {BSREP:n} (held Backspace with n autorepeats)
//   {CLEAR} (Cmd+A, Backspace)  {CLICK} (left click at the focused element's text end area)
//   {AXFOCUS:role} (focus the first element with that AX role in the front window: a focus change
//                   inside the app that VisKey sees no key or click for)
//   {AXINFO} (print what `axinfo` prints, from inside a typing run)
//   {AXSET:text} (replace the focused element's whole value over Accessibility, caret at the end:
//                 a text change VisKey cannot see as keys, like another process or autocorrect)
//   {SHIFTDOWN} {SHIFTUP} (physical Shift press/release, for held-Shift typing)
//   {KD:c} {KU:c} (key c down / up alone, unshifted: overlapping presses = keyboard rollover)
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <unistd.h>

static CGEventSourceRef gSrc;
static int gHoldUs = 0;   // time between key down and key up
static CGEventFlags gHeldFlags = 0;

typedef struct { char c; CGKeyCode code; bool shift; } VKKeyMap;
static const VKKeyMap kMap[] = {
  {'a',kVK_ANSI_A,0},{'b',kVK_ANSI_B,0},{'c',kVK_ANSI_C,0},{'d',kVK_ANSI_D,0},{'e',kVK_ANSI_E,0},
  {'f',kVK_ANSI_F,0},{'g',kVK_ANSI_G,0},{'h',kVK_ANSI_H,0},{'i',kVK_ANSI_I,0},{'j',kVK_ANSI_J,0},
  {'k',kVK_ANSI_K,0},{'l',kVK_ANSI_L,0},{'m',kVK_ANSI_M,0},{'n',kVK_ANSI_N,0},{'o',kVK_ANSI_O,0},
  {'p',kVK_ANSI_P,0},{'q',kVK_ANSI_Q,0},{'r',kVK_ANSI_R,0},{'s',kVK_ANSI_S,0},{'t',kVK_ANSI_T,0},
  {'u',kVK_ANSI_U,0},{'v',kVK_ANSI_V,0},{'w',kVK_ANSI_W,0},{'x',kVK_ANSI_X,0},{'y',kVK_ANSI_Y,0},
  {'z',kVK_ANSI_Z,0},
  {'0',kVK_ANSI_0,0},{'1',kVK_ANSI_1,0},{'2',kVK_ANSI_2,0},{'3',kVK_ANSI_3,0},{'4',kVK_ANSI_4,0},
  {'5',kVK_ANSI_5,0},{'6',kVK_ANSI_6,0},{'7',kVK_ANSI_7,0},{'8',kVK_ANSI_8,0},{'9',kVK_ANSI_9,0},
  {')',kVK_ANSI_0,1},{'!',kVK_ANSI_1,1},{'@',kVK_ANSI_2,1},{'#',kVK_ANSI_3,1},{'$',kVK_ANSI_4,1},
  {'%',kVK_ANSI_5,1},{'^',kVK_ANSI_6,1},{'&',kVK_ANSI_7,1},{'*',kVK_ANSI_8,1},{'(',kVK_ANSI_9,1},
  {' ',kVK_Space,0},{'-',kVK_ANSI_Minus,0},{'_',kVK_ANSI_Minus,1},{'=',kVK_ANSI_Equal,0},{'+',kVK_ANSI_Equal,1},
  {'[',kVK_ANSI_LeftBracket,0},{'{',kVK_ANSI_LeftBracket,1},{']',kVK_ANSI_RightBracket,0},{'}',kVK_ANSI_RightBracket,1},
  {'\\',kVK_ANSI_Backslash,0},{'|',kVK_ANSI_Backslash,1},{';',kVK_ANSI_Semicolon,0},{':',kVK_ANSI_Semicolon,1},
  {'\'',kVK_ANSI_Quote,0},{'"',kVK_ANSI_Quote,1},{',',kVK_ANSI_Comma,0},{'<',kVK_ANSI_Comma,1},
  {'.',kVK_ANSI_Period,0},{'>',kVK_ANSI_Period,1},{'/',kVK_ANSI_Slash,0},{'?',kVK_ANSI_Slash,1},
  {'`',kVK_ANSI_Grave,0},{'~',kVK_ANSI_Grave,1},
};

static bool lookup(char c, CGKeyCode *code, bool *shift) {
  char lc = c;
  bool up = false;
  if (c >= 'A' && c <= 'Z') { lc = c - 'A' + 'a'; up = true; }
  for (size_t i = 0; i < sizeof(kMap)/sizeof(kMap[0]); i++) {
    if (kMap[i].c == lc) { *code = kMap[i].code; *shift = kMap[i].shift || up; return true; }
  }
  return false;
}

static void post(CGKeyCode code, bool down, CGEventFlags flags, int64_t autorep) {
  CGEventRef e = CGEventCreateKeyboardEvent(gSrc, code, down);
  CGEventSetFlags(e, flags | gHeldFlags);
  if (autorep) CGEventSetIntegerValueField(e, kCGKeyboardEventAutorepeat, 1);
  CGEventPost(kCGHIDEventTap, e);
  CFRelease(e);
}

static void tap(CGKeyCode code, CGEventFlags flags) {
  post(code, true, flags, 0);
  if (gHoldUs) usleep(gHoldUs);
  post(code, false, flags, 0);
}

static void postFlags(CGKeyCode code, CGEventFlags flags) {
  CGEventRef e = CGEventCreateKeyboardEvent(gSrc, code, true);
  CGEventSetType(e, kCGEventFlagsChanged);
  CGEventSetFlags(e, flags);
  CGEventPost(kCGHIDEventTap, e);
  CFRelease(e);
}

// Types one printable ASCII char like a keyboard would: a real Shift press around shifted
// characters, and the event's Unicode string set explicitly. (A synthetic event otherwise takes
// its Unicode string from the *previous* modifier state of the HID source, which made the
// receiving event tap see "tAa" for "Taa".)
static void vkTypeChar(char ch, CGKeyCode code, bool shift) {
  bool needShift = shift && !(gHeldFlags & kCGEventFlagMaskShift);
  if (needShift) { postFlags(kVK_Shift, kCGEventFlagMaskShift); usleep(2000); }
  CGEventFlags f = (shift ? kCGEventFlagMaskShift : 0) | gHeldFlags;
  UniChar u = (UniChar)ch;
  CGEventRef d = CGEventCreateKeyboardEvent(gSrc, code, true);
  CGEventRef up = CGEventCreateKeyboardEvent(gSrc, code, false);
  CGEventSetFlags(d, f); CGEventSetFlags(up, f);
  CGEventKeyboardSetUnicodeString(d, 1, &u); CGEventKeyboardSetUnicodeString(up, 1, &u);
  CGEventPost(kCGHIDEventTap, d);
  if (gHoldUs) usleep(gHoldUs);
  CGEventPost(kCGHIDEventTap, up);
  CFRelease(d); CFRelease(up);
  if (needShift) { usleep(2000); postFlags(kVK_Shift, gHeldFlags); }
}

static void sleepMs(int ms) { if (ms > 0) usleep(ms * 1000); }

static AXUIElementRef focused(void) {
  AXUIElementRef sys = AXUIElementCreateSystemWide();
  CFTypeRef el = NULL;
  AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute, &el);
  CFRelease(sys);
  if (!el) {  // fall back to the frontmost app's own focus
    pid_t pid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &el);
    CFRelease(app);
  }
  return (AXUIElementRef)el;
}

static void clickFocused(void) {
  AXUIElementRef el = focused();
  if (!el) return;
  CFTypeRef posV = NULL, sizeV = NULL; CGPoint p; CGSize s;
  if (AXUIElementCopyAttributeValue(el, kAXPositionAttribute, &posV) == kAXErrorSuccess &&
      AXUIElementCopyAttributeValue(el, kAXSizeAttribute, &sizeV) == kAXErrorSuccess) {
    AXValueGetValue(posV, kAXValueCGPointType, &p); AXValueGetValue(sizeV, kAXValueCGSizeType, &s);
    // right edge of the first line: puts the caret at the end of one-line content without hitting
    // a textarea's resize handle (bottom-right corner)
    CGPoint at = CGPointMake(p.x + s.width - 30, p.y + MIN(s.height / 2, 12));
    CGEventRef d = CGEventCreateMouseEvent(gSrc, kCGEventLeftMouseDown, at, kCGMouseButtonLeft);
    CGEventRef u = CGEventCreateMouseEvent(gSrc, kCGEventLeftMouseUp, at, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, d); usleep(20000); CGEventPost(kCGHIDEventTap, u);
    CFRelease(d); CFRelease(u);
  }
  if (posV) CFRelease(posV); if (sizeV) CFRelease(sizeV);
  CFRelease(el);
}

static NSString *jsonStr(NSString *s);
static int focusRole(NSString *role);
static int axInfo(void) {
  AXUIElementRef el = focused();
  if (!el) { printf("no focused element\n"); return 1; }
  pid_t pid = 0; AXUIElementGetPid(el, &pid);
  NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  CFTypeRef role = NULL, sub = NULL, val = NULL, sel = NULL, num = NULL;
  AXUIElementCopyAttributeValue(el, kAXRoleAttribute, &role);
  AXUIElementCopyAttributeValue(el, kAXSubroleAttribute, &sub);
  AXUIElementCopyAttributeValue(el, kAXValueAttribute, &val);
  AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute, &sel);
  AXUIElementCopyAttributeValue(el, kAXNumberOfCharactersAttribute, &num);
  CFRange r = {-1, -1};
  if (sel) AXValueGetValue((AXValueRef)sel, kAXValueCFRangeType, &r);
  NSString *v = (val && CFGetTypeID(val) == CFStringGetTypeID()) ? (__bridge NSString *)val : nil;
  printf("pid=%d app=%s role=%s subrole=%s value=%s sel=%ld,%ld nchars=%s\n", pid, a.bundleIdentifier.UTF8String,
         [(__bridge NSString *)role description].UTF8String, [(__bridge NSString *)sub description].UTF8String,
         jsonStr(v).UTF8String, (long)r.location, (long)r.length, [(__bridge id)num description].UTF8String);
  fflush(stdout);
  CFTypeRef refs[] = {role, sub, val, sel, num, el};
  for (size_t i = 0; i < sizeof(refs) / sizeof(refs[0]); i++) if (refs[i]) CFRelease(refs[i]);
  return 0;
}

// Types a token string; delayMs between key presses.
static void typeKeys(NSString *keys, int delayMs) {
  NSUInteger i = 0, n = keys.length;
  while (i < n) {
    unichar ch = [keys characterAtIndex:i];
    if (ch == '{') {
      NSRange close = [keys rangeOfString:@"}" options:0 range:NSMakeRange(i, n - i)];
      if (close.location != NSNotFound && close.location > i + 1) {
        NSString *tok = [keys substringWithRange:NSMakeRange(i + 1, close.location - i - 1)];
        i = close.location + 1;
        CGKeyCode code = 0; bool sh = false;
        if ([tok isEqual:@"BS"]) tap(kVK_Delete, 0);
        else if ([tok isEqual:@"DEL"]) tap(kVK_ForwardDelete, 0);
        else if ([tok isEqual:@"LEFT"]) tap(kVK_LeftArrow, kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn);
        else if ([tok isEqual:@"RIGHT"]) tap(kVK_RightArrow, kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn);
        else if ([tok isEqual:@"UP"]) tap(kVK_UpArrow, kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn);
        else if ([tok isEqual:@"DOWN"]) tap(kVK_DownArrow, kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn);
        else if ([tok isEqual:@"HOME"]) tap(kVK_Home, kCGEventFlagMaskSecondaryFn);
        else if ([tok isEqual:@"END"]) tap(kVK_End, kCGEventFlagMaskSecondaryFn);
        else if ([tok isEqual:@"ENTER"]) tap(kVK_Return, 0);
        else if ([tok isEqual:@"TAB"]) tap(kVK_Tab, 0);
        else if ([tok isEqual:@"ESC"]) tap(kVK_Escape, 0);
        else if ([tok isEqual:@"SPACE"]) tap(kVK_Space, 0);
        else if ([tok isEqual:@"CLICK"]) clickFocused();
        else if ([tok isEqual:@"SHIFTDOWN"]) { gHeldFlags |= kCGEventFlagMaskShift; postFlags(kVK_Shift, gHeldFlags); }
        else if ([tok isEqual:@"SHIFTUP"]) { gHeldFlags &= ~kCGEventFlagMaskShift; postFlags(kVK_Shift, gHeldFlags); }
        else if ([tok isEqual:@"CLEAR"]) { if (lookup('a', &code, &sh)) tap(code, kCGEventFlagMaskCommand); sleepMs(60); tap(kVK_Delete, 0); }
        else if ([tok isEqual:@"AXINFO"]) { axInfo(); continue; }
        else if ([tok hasPrefix:@"AXFOCUS:"]) { focusRole([tok substringFromIndex:8]); }
        else if ([tok hasPrefix:@"AXREPL:"]) {   // {AXREPL:n:text}: replace the n chars left of the caret
          NSArray *parts = [[tok substringFromIndex:7] componentsSeparatedByString:@":"];
          AXUIElementRef el = focused();
          CFTypeRef sel = NULL;
          if (el && parts.count == 2 && AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute, &sel) == kAXErrorSuccess) {
            CFRange r; AXValueGetValue((AXValueRef)sel, kAXValueCFRangeType, &r); CFRelease(sel);
            CFIndex n = [parts[0] intValue];
            CFRange nr = CFRangeMake(r.location - n, n);
            AXValueRef rv = AXValueCreate(kAXValueCFRangeType, &nr);
            AXError e1 = AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute, rv);
            AXError e2 = AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute, (__bridge CFStringRef)parts[1]);
            fprintf(stderr, "AXREPL %d %d\n", e1, e2);
            CFRelease(rv);
          }
          if (el) CFRelease(el);
        }
        else if ([tok hasPrefix:@"AXSET:"]) {
          AXUIElementRef el = focused();
          if (el) {
            NSString *v = [tok substringFromIndex:6];
            AXUIElementSetAttributeValue(el, kAXValueAttribute, (__bridge CFStringRef)v);
            CFRange r = CFRangeMake((CFIndex)v.length, 0);
            AXValueRef rv = AXValueCreate(kAXValueCFRangeType, &r);
            AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute, rv);
            CFRelease(rv);
            CFRelease(el);
          }
        }
        else if ([tok hasPrefix:@"SLEEP:"]) { sleepMs([[tok substringFromIndex:6] intValue]); continue; }
        else if (([tok hasPrefix:@"KD:"] || [tok hasPrefix:@"KU:"]) && tok.length == 4) {
          // {KD:c} / {KU:c}: key c down / up on its own (unshifted keys), for keyboard rollover:
          // the next key goes down before the previous one is released. No delay after it.
          char c = (char)[tok characterAtIndex:3];
          if (lookup(c, &code, &sh) && !sh) {
            UniChar u = (UniChar)c;
            CGEventRef e = CGEventCreateKeyboardEvent(gSrc, code, [tok hasPrefix:@"KD:"]);
            CGEventSetFlags(e, gHeldFlags);
            CGEventKeyboardSetUnicodeString(e, 1, &u);
            CGEventPost(kCGHIDEventTap, e);
            CFRelease(e);
          }
          continue;
        }
        else if ([tok hasPrefix:@"BSREP:"]) {
          int reps = [[tok substringFromIndex:6] intValue];
          post(kVK_Delete, true, 0, 0); sleepMs(300);
          for (int r = 0; r < reps; r++) { post(kVK_Delete, true, 0, 1); sleepMs(35); }
          post(kVK_Delete, false, 0, 0);
        }
        else if ([tok hasPrefix:@"CMD+"] || [tok hasPrefix:@"CTRL+"] || [tok hasPrefix:@"OPT+"]) {
          CGEventFlags f = [tok hasPrefix:@"CMD+"] ? kCGEventFlagMaskCommand
                         : [tok hasPrefix:@"CTRL+"] ? kCGEventFlagMaskControl : kCGEventFlagMaskAlternate;
          NSString *k = [tok substringFromIndex:[tok rangeOfString:@"+"].location + 1];
          if ([k isEqual:@"SPACE"]) tap(kVK_Space, f);
          else if (k.length == 1 && lookup((char)[k characterAtIndex:0], &code, &sh)) tap(code, f | (sh ? kCGEventFlagMaskShift : 0));
        } else {
          fprintf(stderr, "unknown token {%s}\n", tok.UTF8String);
        }
        sleepMs(delayMs);
        continue;
      }
    }
    CGKeyCode code; bool sh;
    if (ch < 128 && lookup((char)ch, &code, &sh)) {
      vkTypeChar((char)ch, code, sh);
    } else {
      fprintf(stderr, "cannot type U+%04X\n", ch);
    }
    i++;
    sleepMs(delayMs);
  }
}

static NSString *readFocused(NSString **role) {
  AXUIElementRef el = focused();
  if (!el) { if (role) *role = @"<none>"; return nil; }
  CFTypeRef v = NULL, r = NULL;
  AXUIElementCopyAttributeValue(el, kAXRoleAttribute, &r);
  if (role) *role = r ? (__bridge_transfer NSString *)r : @"?";
  else if (r) CFRelease(r);
  AXUIElementCopyAttributeValue(el, kAXValueAttribute, &v);
  CFRelease(el);
  if (!v) return nil;
  if (CFGetTypeID(v) != CFStringGetTypeID()) { CFRelease(v); return nil; }
  return (__bridge_transfer NSString *)v;
}

static void enableAXForFront(void) {
  // Chrome / Electron only build their AX tree when asked.
  pid_t pid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
  AXUIElementSetAttributeValue(app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);
  CFRelease(app);
}

// `foreigntap`: another app's active key tap at the HID point, like Logi Options+'s key input
// modifier. Started before VisKey, it sits behind VisKey's tap (both insert at the head), so
// everything VisKey injects right behind its own tap passes through it, as on a Mac where VisKey was
// started after Logi Options+.
//   recreate       returns a new key event built from key code + flags only (the Unicode string an
//                  injected text event carries is lost: it types the key code's letter)
//   dropsynthetic  drops key events whose Unicode string is not what their key code types (injected
//                  text), passes the rest
//   copy           passes every event unchanged
// and holds each key event <latency_ms> in the callback.
static int gForeignMode = 0, gForeignLatencyUs = 0;
static CGEventSourceRef gForeignSrc;
static CGEventRef foreignCb(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ref) {
  if (type != kCGEventKeyDown && type != kCGEventKeyUp) return e;
  if (gForeignLatencyUs) usleep(gForeignLatencyUs);
  CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode);
  if (gForeignMode == 1) {
    CGEventRef n = CGEventCreateKeyboardEvent(gForeignSrc, code, type == kCGEventKeyDown);
    CGEventSetFlags(n, CGEventGetFlags(e));
    CGEventSetIntegerValueField(n, kCGEventSourceUserData, CGEventGetIntegerValueField(e, kCGEventSourceUserData));
    return (CGEventRef)CFAutorelease(n);
  }
  if (gForeignMode == 2) {
    UniChar ch[8]; UniCharCount n = 0;
    CGEventKeyboardGetUnicodeString(e, 8, &n, ch);
    CGEventRef plain = CGEventCreateKeyboardEvent(gForeignSrc, code, true);
    CGEventSetFlags(plain, CGEventGetFlags(e));
    UniChar pch[8]; UniCharCount pn = 0;
    CGEventKeyboardGetUnicodeString(plain, 8, &pn, pch);
    CFRelease(plain);
    bool same = n == pn && (n == 0 || memcmp(ch, pch, n * sizeof(UniChar)) == 0);
    // Shift changes the letter's case only: compare case-insensitively for single letters
    if (!same && n == 1 && pn == 1 && ch[0] < 128 && pch[0] < 128 && tolower(ch[0]) == tolower(pch[0])) same = true;
    if (!same && code != kVK_Delete && code != kVK_ForwardDelete && code != kVK_Return && code != kVK_Tab) return NULL;
  }
  return e;
}

static CGEventRef dumpCb(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ref) {
  if (type == kCGEventKeyDown || type == kCGEventFlagsChanged) {
    UniChar ch[4] = {0}; UniCharCount n = 0;
    CGEventKeyboardGetUnicodeString(e, 4, &n, ch);
    printf("%s key=%lld flags=0x%llx uni=%s srcState=%lld ud=0x%llx\n",
           type == kCGEventKeyDown ? "down" : "flag",
           CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode), (unsigned long long)CGEventGetFlags(e),
           n ? [[NSString stringWithCharacters:ch length:n] UTF8String] : "",
           CGEventGetIntegerValueField(e, kCGEventSourceStateID),
           CGEventGetIntegerValueField(e, kCGEventSourceUserData));
    fflush(stdout);
  }
  return e;
}

// Depth-first search under `el` for the first element with AXRole == role (bounded depth).
static AXUIElementRef findRole(AXUIElementRef el, CFStringRef role, int depth) {
  if (depth > 25) return NULL;
  CFTypeRef r = NULL, sr = NULL;
  if (AXUIElementCopyAttributeValue(el, kAXRoleAttribute, &r) == kAXErrorSuccess && r) {
    bool match = CFEqual(r, role);
    CFRelease(r);
    // never a password field (same role, AXSecureTextField subrole): typing there turns on secure input
    if (match && AXUIElementCopyAttributeValue(el, kAXSubroleAttribute, &sr) == kAXErrorSuccess && sr) {
      if (CFEqual(sr, kAXSecureTextFieldSubrole)) match = false;
      CFRelease(sr);
    }
    if (match) { CFRetain(el); return el; }
  }
  CFTypeRef kids = NULL;
  AXUIElementRef found = NULL;
  if (AXUIElementCopyAttributeValue(el, kAXChildrenAttribute, &kids) == kAXErrorSuccess && kids) {
    CFArrayRef arr = (CFArrayRef)kids;
    for (CFIndex i = 0; i < CFArrayGetCount(arr) && !found; i++) {
      found = findRole((AXUIElementRef)CFArrayGetValueAtIndex(arr, i), role, depth + 1);
    }
    CFRelease(kids);
  }
  return found;
}

// Focuses the first element with the given role in the front window of the frontmost app.
static int focusFirst(NSString *role) {
  enableAXForFront();
  usleep(800000);
  return focusRole(role);
}

static int focusRole(NSString *role) {
  pid_t pid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  CFTypeRef win = NULL;
  AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &win);
  int rc = 1;
  if (win) {
    AXUIElementRef el = findRole((AXUIElementRef)win, (__bridge CFStringRef)role, 0);
    if (el) {
      rc = AXUIElementSetAttributeValue(el, kAXFocusedAttribute, kCFBooleanTrue) == kAXErrorSuccess ? 0 : 1;
      CFRelease(el);
    }
    CFRelease(win);
  }
  CFRelease(app);
  return rc;
}

static NSString *jsonStr(NSString *s) {
  if (!s) return @"null";
  NSData *d = [NSJSONSerialization dataWithJSONObject:@[s] options:0 error:nil];
  NSString *a = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
  return [a substringWithRange:NSMakeRange(1, a.length - 2)];
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    gSrc = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (argc < 2) { fprintf(stderr, "usage: see header\n"); return 2; }
    NSString *cmd = @(argv[1]);
    if (!AXIsProcessTrusted()) fprintf(stderr, "WARNING: vkdrive is not AX-trusted\n");
    if ([cmd isEqual:@"info"]) {
      NSRunningApplication *a = NSWorkspace.sharedWorkspace.frontmostApplication;
      NSString *role; NSString *v = readFocused(&role);
      printf("front=%s role=%s value=%s\n", a.bundleIdentifier.UTF8String, role.UTF8String, jsonStr(v).UTF8String);
      return 0;
    }
    if ([cmd isEqual:@"axinfo"]) return axInfo();
    if ([cmd isEqual:@"stall"] && argc >= 5) {
      int ms = atoi(argv[2]), count = atoi(argv[3]), gap = atoi(argv[4]);
      for (int i = 0; i < count; i++) {
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"org.viskey.debug.stall" object:@(ms).stringValue
                                                                     userInfo:nil deliverImmediately:YES];
        sleepMs(ms + gap);
      }
      return 0;
    }
    if ([cmd isEqual:@"activate"] && argc >= 3) {
      NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@(argv[2])];
      if (apps.count == 0) { fprintf(stderr, "not running\n"); return 1; }
      [apps.firstObject activateWithOptions:NSApplicationActivateAllWindows];
      usleep(500000);
      return 0;
    }
    if ([cmd isEqual:@"foreigntap"] && argc >= 4) {   // foreigntap <recreate|dropsynthetic|copy> <latency_ms>
      gForeignMode = !strcmp(argv[2], "recreate") ? 1 : !strcmp(argv[2], "dropsynthetic") ? 2 : 0;
      gForeignLatencyUs = (int)(atof(argv[3]) * 1000);
      gForeignSrc = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
      CFMachPortRef t = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
          CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp), foreignCb, NULL);
      if (!t) { fprintf(stderr, "tap failed\n"); return 1; }
      CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, t, 0);
      CFRunLoopAddSource(CFRunLoopGetCurrent(), src, kCFRunLoopCommonModes);
      CGEventTapEnable(t, true);
      printf("foreigntap %s %s ms\n", argv[2], argv[3]);
      fflush(stdout);
      CFRunLoopRun();
      return 0;
    }
    if ([cmd isEqual:@"tapdump"] && argc >= 3) {
      // HID-level listen-only tap: logs what an event tap at VisKey's position reads.
      CFMachPortRef t = CGEventTapCreate(kCGHIDEventTap, kCGTailAppendEventTap, kCGEventTapOptionListenOnly,
          CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventFlagsChanged), dumpCb, NULL);
      if (!t) { fprintf(stderr, "tap failed\n"); return 1; }
      CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, t, 0);
      CFRunLoopAddSource(CFRunLoopGetCurrent(), src, kCFRunLoopCommonModes);
      CGEventTapEnable(t, true);
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, atof(argv[2]), false);
      return 0;
    }
    if ([cmd isEqual:@"focus"] && argc >= 3) {
      // e.g. `focus AXTextArea`: focus the first text area of the front window (no coordinates)
      return focusFirst(@(argv[2]));
    }
    if ([cmd isEqual:@"clickat"] && argc >= 4) {
      CGPoint at = CGPointMake(atof(argv[2]), atof(argv[3]));
      CGEventRef d = CGEventCreateMouseEvent(gSrc, kCGEventLeftMouseDown, at, kCGMouseButtonLeft);
      CGEventRef u = CGEventCreateMouseEvent(gSrc, kCGEventLeftMouseUp, at, kCGMouseButtonLeft);
      CGEventPost(kCGHIDEventTap, d); usleep(50000); CGEventPost(kCGHIDEventTap, u);
      return 0;
    }
    if ([cmd isEqual:@"sh"] && argc >= 3) {
      // run a shell command with VKDrive's TCC identity (e.g. screencapture)
      return system(argv[2]) == 0 ? 0 : 1;
    }
    if ([cmd isEqual:@"readtitle"]) {
      // title of the front window (the test page mirrors its password field into document.title)
      pid_t pid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
      AXUIElementRef app = AXUIElementCreateApplication(pid);
      CFTypeRef win = NULL, title = NULL;
      AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &win);
      if (win) AXUIElementCopyAttributeValue((AXUIElementRef)win, kAXTitleAttribute, &title);
      printf("%s\n", jsonStr(title ? (__bridge NSString *)title : nil).UTF8String);
      return 0;
    }
    if ([cmd isEqual:@"read"]) {
      NSString *role; NSString *v = readFocused(&role);
      printf("%s\n", jsonStr(v).UTF8String);
      return 0;
    }
    if ([cmd isEqual:@"type"] && argc >= 4) {
      int delay = atoi(argv[2]);
      gHoldUs = delay > 0 ? MIN(delay / 2, 15) * 1000 : 0;
      typeKeys(@(argv[3]), delay);
      return 0;
    }
    if ([cmd isEqual:@"run"] && argc >= 4) {
      NSString *content = [NSString stringWithContentsOfFile:@(argv[2]) encoding:NSUTF8StringEncoding error:nil];
      int delay = atoi(argv[3]);
      int settle = argc >= 5 ? atoi(argv[4]) : 400;
      NSString *clearKeys = argc >= 6 ? @(argv[5]) : @"{CLEAR}";
      NSString *prefixKeys = argc >= 7 ? @(argv[6]) : @"";
      NSString *wantRole = argc >= 8 ? @(argv[7]) : @"";   // e.g. AXTextArea; "" = any
      NSString *readFile = argc >= 9 ? @(argv[8]) : @"";   // read back by Cmd-S + file (editors w/o AXValue)
      gHoldUs = delay > 0 ? MIN(delay / 2, 15) * 1000 : 0;
      enableAXForFront();
      sleepMs(1500);  // Chrome/Electron build the AX tree lazily
      for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        if (line.length == 0) continue;
        NSDictionary *c = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (!c) continue;
        @autoreleasepool {
          if (prefixKeys.length) { typeKeys(prefixKeys, 60); sleepMs(200); }
          typeKeys(clearKeys, 40);
          sleepMs(150);
          NSString *role;
          NSString *pre = readFocused(&role);
          if (wantRole.length && ![wantRole isEqualToString:role]) {
            // focus is not where we expect (dialog, sheet...): never type blind into it
            printf("{\"id\":%s,\"got\":null,\"skipped\":%s}\n", jsonStr([c[@"id"] description]).UTF8String, jsonStr(role).UTF8String);
            fflush(stdout);
            continue;
          }
          NSDate *t0 = [NSDate date];
          typeKeys(c[@"keys"], delay);
          double ms = -[t0 timeIntervalSinceNow] * 1000.0;
          sleepMs(settle);
          NSString *got = readFocused(&role);
          if ([readFile isEqualToString:@"@title"]) {
            // editors whose focused element is a hidden input: the page mirrors its text in the title
            pid_t fpid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
            AXUIElementRef app = AXUIElementCreateApplication(fpid);
            CFTypeRef win = NULL, title = NULL;
            AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &win);
            if (win) { AXUIElementCopyAttributeValue((AXUIElementRef)win, kAXTitleAttribute, &title); CFRelease(win); }
            CFRelease(app);
            got = title ? (__bridge_transfer NSString *)title : nil;
          } else if (readFile.length) {
            typeKeys(@"{CMD+s}", 40);
            sleepMs(700);
            got = [NSString stringWithContentsOfFile:readFile.stringByExpandingTildeInPath encoding:NSUTF8StringEncoding error:nil];
          }
          printf("{\"id\":%s,\"got\":%s,\"pre\":%s,\"role\":%s,\"type_ms\":%.0f}\n",
                 jsonStr([c[@"id"] description]).UTF8String, jsonStr(got).UTF8String,
                 jsonStr(pre).UTF8String, jsonStr(role).UTF8String, ms);
          fflush(stdout);
        }
      }
      printf("DONE\n");
      fflush(stdout);
      return 0;
    }
    fprintf(stderr, "bad command\n");
    return 2;
  }
}
