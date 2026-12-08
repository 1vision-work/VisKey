// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VisKeyApp.mm
// Complete Native macOS Vietnamese Input Method Application
// Features:
//  - CGEventTap Low-Level Keyboard & Mouse Hook (Zero Preedit Underline) on its own thread/run loop
//  - Inline-completion fix: Spotlight / search fields over Accessibility, browsers (U+202F injection)
//  - Optional Accessibility cross-check of the text left of the caret before replacing a word
//  - Per-app VI/EN rules (persisted; terminals default to EN) + policy for new apps
//  - Configurable hotkeys (toggle VI/EN, secondary toggle, Telex <-> VNI)
//  - EventTap Timeout Watchdog & SecureEventInput (Password field) protection
//  - Settings window, menu-bar popover, VI/EN HUD and onboarding (macos/ui/*)
//  - Launch at Login (LaunchAgents plist generator)
//  - `--ui-snapshot <dir>`: renders the UI offscreen to PNG files and exits (no event tap, no real settings)

#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#include <os/log.h>
#include <atomic>
#include <memory>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <string>
#include <time.h>
#include <unistd.h>
#include <vector>
#include "../core/viskey_engine.hpp"
#import "ui/VKUIKit.h"
#import "ui/VKModel.h"
#import "ui/VKSettingsWindow.h"
#import "ui/VKPopover.h"
#import "ui/VKHUD.h"
#import "ui/VKOnboarding.h"
#import "ui/VKUpdate.h"
#import "ui/VKSparkle.h"

static const int64_t kVisKeyEventMagic = 0x564B5821; // 'VKX!' synthetic event marker

// Virtual key code of the key events that carry VisKey's text (CGEventKeyboardSetUnicodeString).
// It must be a code no keyboard sends. The window server tracks which keys are down. A key-down
// for a code that is already down is marked as an autorepeat (kCGKeyboardEventAutorepeat = 1),
// and apps drop autorepeated keys or treat them as a held key: Cocoa text views with press-and-hold,
// Chromium / Electron. VisKey used to send its text as key code 0, the physical A key. When A was
// still held (fast typing: "laf", "nhaw"), the text event arrived marked as a repeat of A and was
// ignored while the Backspaces before it went through: "là" -> "l", "nhắn" -> "nắn".
// 0x44 is not an Apple key (no kVK_ constant), and no installed keyboard layout gives it any output
// (UCKeyTranslate over all 264 layouts of macOS 26, every modifier combination: nothing, except
// U+0000 in Unicode Hex Input). Apps that work the characters out again from the key code (Firefox's
// keyCode, terminals' key reporting, Java / Qt toolkits) therefore see no character, not a letter,
// arrow or "+". (0x46, used briefly, gives U+001C or "+" in every layout.)
static const CGKeyCode kVKUnicodeKeyCode = 0x44;

@interface VisKeyController : NSObject <NSApplicationDelegate, NSPopoverDelegate, VKAppActions>
@property (strong, nonatomic) NSStatusItem *statusItem;
@property (strong, nonatomic) VKModel *model;
@property (strong, nonatomic) VKSettingsWindowController *settings;
@property (strong, nonatomic) VKOnboardingWindowController *onboarding;
@property (strong, nonatomic) NSPopover *popover;
@property (strong, nonatomic) VKPopoverController *popoverController;
@property (strong, nonatomic) VKHUDController *hud;
@property (strong, nonatomic) id popoverMonitor;
@property (strong, nonatomic) NSTimer *permissionTimer;
@property (strong, nonatomic) VKUpdateChecker *updater;   // fallback when Sparkle is unavailable
@property (strong, nonatomic) VKSparkleUpdater *sparkle;  // in-app updates (nil: not loaded)
@property (assign, nonatomic) CFMachPortRef eventTap;
@property (assign, nonatomic) CFRunLoopSourceRef runLoopSource;
@property (copy, nonatomic) NSString *snapshotDir;
@property (assign, nonatomic) BOOL snapshotMode;
@property (assign, nonatomic) BOOL lastTrusted;
@property (assign, nonatomic) BOOL loggedTapFailure;
@property (assign, nonatomic) BOOL tapTrusted;  // Accessibility trust seen by the last tap refresh
@property (assign, nonatomic) NSUInteger permissionTicks;
@property (copy, nonatomic) NSArray<NSString *> *lastTextSubstitutions;

- (void)toggleVietnameseMode:(id)sender;
- (void)toggleInputMethod:(id)sender;
- (void)setVietnamese:(BOOL)vietnamese showHUD:(BOOL)showHUD;
- (void)setInputMethod:(NSString *)method;
- (void)openSettingsWindow:(id)sender;
- (void)recordMacroUse:(NSString *)key;
- (void)syncStatusItem;
@end

static VisKeyController *gController = nil;

#pragma mark - Event-tap thread

// The event tap runs on its own high-priority thread with its own CFRunLoop (the "tap thread"),
// so main-thread work (Settings window, popover, update check, a slow notification) can neither
// delay keys nor get the tap disabled for timing out. Everything marked [tap] below is touched
// only on that thread: the main thread hands it changes with VKOnTapThread(), and the tap thread
// hands UI work back with dispatch_async(main).

static CFRunLoopRef gTapRunLoop = NULL;  // written once by the tap thread before VKStartTapThread returns
static CFMachPortRef gTap = NULL;        // [tap] the live tap; set / cleared on the tap thread with its source

/// Runs `block` on the tap thread, after anything already queued there.
static void VKOnTapThread(dispatch_block_t block) {
    if (!gTapRunLoop) {  // snapshot mode: no tap thread, nothing to race with
        block();
        return;
    }
    CFRunLoopPerformBlock(gTapRunLoop, kCFRunLoopCommonModes, ^{
        @autoreleasepool {
            block();
        }
    });
    CFRunLoopWakeUp(gTapRunLoop);
}

static void VKStartTapThread(void) {
    if (gTapRunLoop) return;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        gTapRunLoop = (CFRunLoopRef)CFRetain(CFRunLoopGetCurrent());
        // Keeps the run loop waiting (not spinning) until the tap source is added.
        CFRunLoopSourceContext ctx = {};
        CFRunLoopSourceRef keepAlive = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx);
        CFRunLoopAddSource(gTapRunLoop, keepAlive, kCFRunLoopDefaultMode);
        // Process-wide default Accessibility timeout, set once and on purpose (setting a timeout on
        // the system-wide element does exactly this): the system-wide focused-element query uses it;
        // every other call gets the time left in its key's budget (see VKAXBudget).
        AXUIElementRef systemWide = AXUIElementCreateSystemWide();
        AXUIElementSetMessagingTimeout(systemWide, 0.1f);
        CFRelease(systemWide);
        dispatch_semaphore_signal(ready);
        for (;;) {
            @autoreleasepool {  // drained after every run-loop pass (perform blocks have their own pool)
                CFRunLoopRunInMode(kCFRunLoopDefaultMode, 60, true);
            }
        }
    }];
    thread.name = @"VisKey event tap";
    thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [thread start];
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
}

// Hotkeys honoured by the event tap (mirrors VKModel).
struct VKHotkeyBinding {
    long keyCode;          // -1 = none
    unsigned long mods;    // NSEventModifierFlagControl | Option | Shift | Command
};

// [tap] adapter state, copied from the model by -applyModelToEngine / app activation.
static viskey::VisKeyEngine gEngine;
static bool gVietnamese = false;
static VKHotkeyBinding gHotPrimary = {kVK_Space, (unsigned long)NSEventModifierFlagControl};
static VKHotkeyBinding gHotSecondary = {-1, 0};
static VKHotkeyBinding gHotMethod = {-1, 0};
static NSString *gFrontBundle = @"";   // frontmost app (the app behind Spotlight while it is open)
static pid_t gFrontPid = 0;
static bool gAXCrossCheck = true;      // defaults `axCrossCheck` (default on)
static NSDictionary<NSString *, NSNumber *> *gInjectDelayUs = nil;  // defaults `injectDelayUs` {bundle: µs}
// Read by the tap, written on main; a plain flag is enough.
static std::atomic<bool> gHotkeyRecording{false};
// The VI/EN and Telex/VNI hotkeys switch on the tap thread at once and number each switch
// ([tap] counters). Main follows with the model, HUD and per-app memory and remembers the last
// number it has handled ([main] copies); a value main pushes back is applied only when main has
// caught up, so a late push after two quick presses cannot undo the second one mid-word.
static unsigned gVIToggleSeq = 0, gMethodToggleSeq = 0;          // [tap]
static unsigned gMainVIToggleSeq = 0, gMainMethodToggleSeq = 0;  // [main]

// [tap] Raw keys of the word the engine is currently composing (used to detect macro expansions).
static std::string gLastRawWord;
// [tap] What the current word has shown on screen, oldest first (AX cross-check tolerance for an
// app that has not caught up with the previous replacement yet).
static std::vector<std::u32string> gWordScreens;
// [tap] Uptime (ns) when the previous key reached the tap.
static uint64_t gLastKeyNs = 0;

static pid_t gSpotlightPid = 0;  // [tap] owner of the open Spotlight window (valid while it is open)

// [tap] The focused text element, looked up over Accessibility at most once per reset and only when
// a replacement needs it (see VKCurrentFocus).
struct VKFocus {
    bool known = false;            // looked up since the last reset
    AXUIElementRef element = NULL; // retained
    pid_t pid = 0;
    NSString *bundle = nil;        // bundle id of the process that owns the focused element
    bool completionField = false;  // search field / Spotlight: inline completion handled with AX + Forward Delete
    bool textAX = false;           // AXSelectedTextRange answered (cleared on an error or timeout)
    bool spotlight = false;        // looked up while Spotlight was open
    unsigned spotlightAnswers = 0; // Spotlight answers seen when looked up (see VKCurrentFocus)
};
static VKFocus gFocus;

static void VKForgetFocus(void) {
    if (gFocus.element) CFRelease(gFocus.element);
    gFocus = VKFocus();
}

static void resetEngine() {
    gEngine.reset();
    gLastRawWord.clear();
    gWordScreens.clear();
    VKForgetFocus();
}

// [tap] When a key, click or app switch VisKey saw last reset the word (see VKFocusChangedCallback).
static uint64_t gLastEventResetNs = 0;
static uint64_t VKNowNs(void);

static void VKWatchSpotlight(void);

/// Reset caused by an input event VisKey saw (click, Tab, arrows, shortcut, app switch).
/// `spotlightMayChange`: a modifier shortcut, a click, Esc or Return, the events that open or close
/// the Spotlight panel, which is then looked for again in the background.
static void resetEngineForEvent(bool spotlightMayChange = false) {
    resetEngine();
    gLastEventResetNs = VKNowNs();
    if (spotlightMayChange) VKWatchSpotlight();
}

static unsigned long VKModsFromCGFlags(CGEventFlags flags) {
    unsigned long m = 0;
    if (flags & kCGEventFlagMaskControl) m |= NSEventModifierFlagControl;
    if (flags & kCGEventFlagMaskAlternate) m |= NSEventModifierFlagOption;
    if (flags & kCGEventFlagMaskShift) m |= NSEventModifierFlagShift;
    if (flags & kCGEventFlagMaskCommand) m |= NSEventModifierFlagCommand;
    return m;
}

static bool VKHotkeyMatches(const VKHotkeyBinding &hk, CGKeyCode keyCode, unsigned long mods) {
    return hk.keyCode >= 0 && hk.keyCode == (long)keyCode && hk.mods == mods;
}

static VKHotkeyBinding VKBindingFromHotkey(VKHotkey *hk) {
    VKHotkeyBinding b;
    b.keyCode = (hk && !hk.isEmpty) ? (long)hk.keyCode : -1;
    b.mods = (hk && !hk.isEmpty) ? (unsigned long)hk.modifiers : 0;
    return b;
}

static std::string VKAsciiLower(const std::string &s) {
    std::string r = s;
    for (auto &c : r) c = (char)std::tolower((unsigned char)c);
    return r;
}

static uint64_t VKNowNs(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

/// Browser families: their address bars insert an inline completion ahead of the caret, handled
/// with the U+202F work-around. Matched by bundle-id prefix so channels and forks are covered
/// (Chrome Beta/Canary, Firefox Developer Edition/Nightly, Safari Technology Preview, ...).
static bool VKIsBrowserFamily(NSString *bundle) {
    static NSArray<NSString *> *prefixes = @[
        @"com.apple.Safari",                                   // + SafariTechnologyPreview
        @"com.google.Chrome", @"org.chromium.",                // Chrome (all channels), Chromium
        @"org.mozilla.", @"com.microsoft.edgemac",             // Firefox family, Edge (all channels)
        @"com.brave.", @"com.vivaldi.", @"com.operasoftware.",
        @"company.thebrowser.",                                // Arc, Dia
        @"com.kagi.kagimacOS",                                 // Orion
        @"app.zen-browser.", @"com.duckduckgo.",
    ];
    if (bundle.length == 0) return false;
    for (NSString *p in prefixes) {
        if ([bundle hasPrefix:p]) return true;
    }
    return false;
}

/// Apps that get the U+202F work-around when no Accessibility answer is available: browsers and
/// Excel (inline completion in cells). Spotlight is detected separately (it is never frontmost).
static bool VKIsAutocompleteApp(NSString *bundle) {
    return VKIsBrowserFamily(bundle) || [bundle hasPrefix:@"com.microsoft.Excel"];
}

/// Apps whose text is never inspected over Accessibility: Chromium-based browsers, Electron apps and
/// Gecko browsers build (and keep) their whole accessibility tree as soon as a client asks for the
/// focused element or registers an observer, which costs them memory and speed for the session.
static bool VKAvoidsAX(pid_t pid, NSString *bundle) {
    static NSMutableDictionary<NSNumber *, NSNumber *> *cache = [NSMutableDictionary dictionary];  // tap + observer queue
    if (pid <= 0) return true;
    @synchronized (cache) {
        NSNumber *hit = cache[@(pid)];
        if (hit) return hit.boolValue;
    }
    bool avoid = [bundle hasPrefix:@"com.google.Chrome"] || [bundle hasPrefix:@"org.chromium."] ||
                 [bundle hasPrefix:@"com.microsoft.edgemac"] || [bundle hasPrefix:@"com.brave."] ||
                 [bundle hasPrefix:@"com.vivaldi."] || [bundle hasPrefix:@"com.operasoftware."] ||
                 [bundle hasPrefix:@"company.thebrowser."] ||
                 // Gecko (Firefox family, Zen) also switches its accessibility engine on for the session
                 [bundle hasPrefix:@"org.mozilla."] || [bundle hasPrefix:@"app.zen-browser."];
    if (!avoid) {
        NSURL *url = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL;
        NSString *electron = [url.path stringByAppendingPathComponent:@"Contents/Frameworks/Electron Framework.framework"];
        avoid = electron && [[NSFileManager defaultManager] fileExistsAtPath:electron];
    }
    @synchronized (cache) {
        if (cache.count > 64) [cache removeAllObjects];
        cache[@(pid)] = @(avoid);
    }
    return avoid;
}

// Spotlight-open state. Spotlight takes keyboard focus while the app behind it stays frontmost, so
// the frontmost bundle id does not tell; an on-screen Spotlight window does. Listing the windows is
// a window-server round trip that grows with the number of windows and with load (tens of ms on a
// busy Mac), far too slow for the event tap, which holds every key until it answers and is switched
// off by the system when it answers late (keys then pass unconverted and replacements go missing).
// So the tap never lists windows: it reads the last answer of a background watcher. The events that
// open or close the panel (a modifier shortcut, a click, Esc, Return) reach VisKey before Spotlight
// has reacted to them, so each one starts a short burst of looks: at once and again after 60, 150,
// 300 and 800 ms, stopping as soon as the answer changes or a newer burst takes over.
static dispatch_queue_t gSpotlightQueue = NULL;
static std::atomic<bool> gSpotlightOpenAsync{false};
static std::atomic<pid_t> gSpotlightPidAsync{0};
static std::atomic<unsigned> gSpotlightAnswers{0};   // bumped whenever the answer changes
static std::atomic<unsigned> gSpotlightBurst{0};     // newest burst (older bursts stop)
static std::atomic<int> gDebugSlowWindowListMs{0};   // test hook `debugSlowWindowListMs` (VM harness only)

/// Lists the on-screen windows (background queue only). Returns whether a Spotlight panel shows.
static bool VKSpotlightWindowOpen(pid_t *pid) {
    const int slow = gDebugSlowWindowListMs.load(std::memory_order_relaxed);
    if (slow > 0) usleep((useconds_t)MIN(slow, 3000) * 1000);
    bool open = false;
    CFArrayRef windows = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                    kCGNullWindowID);
    if (windows) {
        for (NSDictionary *w in (__bridge NSArray *)windows) {
            if (![w[(id)kCGWindowOwnerName] isEqual:@"Spotlight"]) continue;
            NSDictionary *b = w[(id)kCGWindowBounds];
            if ([w[(id)kCGWindowLayer] intValue] > 0 && [b[@"Height"] doubleValue] > 30 &&
                [w[(id)kCGWindowAlpha] doubleValue] > 0) {
                open = true;
                *pid = [w[(id)kCGWindowOwnerPID] intValue];
                break;
            }
        }
        CFRelease(windows);
    }
    return open;
}

/// [spotlight queue] One look; true when the answer changed.
static bool VKSpotlightLook(void) {
    pid_t pid = 0;
    const bool open = VKSpotlightWindowOpen(&pid);
    const bool changed = open != gSpotlightOpenAsync.load() || (open && pid != gSpotlightPidAsync.load());
    gSpotlightPidAsync = pid;
    gSpotlightOpenAsync = open;
    if (changed) gSpotlightAnswers++;
    return changed;
}

/// [tap] Starts a burst of background looks (see above).
static void VKWatchSpotlight(void) {
    if (!gSpotlightQueue) {
        gSpotlightQueue = dispatch_queue_create("org.viskey.spotlight-state",
                                                dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    }
    const unsigned burst = ++gSpotlightBurst;
    static const int64_t kAfterMs[] = {0, 60, 150, 300, 800};
    auto stillWanted = [burst]() { return gSpotlightBurst.load() == burst; };
    auto changed = std::make_shared<std::atomic<bool>>(false);
    for (int64_t ms : kAfterMs) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC), gSpotlightQueue, ^{
            // A newer burst covers what comes after it; an answer that changed ends this one.
            if (*changed || (ms > 0 && !stillWanted())) return;
            if (VKSpotlightLook() && ms > 0) *changed = true;
        });
    }
}

/// [tap] Whether the Spotlight panel is open, by the latest background answer (no window list).
static bool VKSpotlightHasFocus(void) {
    const bool open = gSpotlightOpenAsync.load();
    if (open) gSpotlightPid = gSpotlightPidAsync.load();
    return open;
}

#pragma mark - Accessibility (time-boxed, tap thread)

// All Accessibility calls made for one key share one time budget: each call gets the time left as
// its timeout and none is made once the budget is spent, so a slow or hung app can hold the HID tap
// (and with it every key and click) for at most kVKAXBudgetNs. Spotlight answers from a main thread
// that is busy searching after every key, and there the AX replacement is what keeps the word
// right, so it gets a larger budget. An app that times out is left alone (no AX) for kVKAXBackoffNs.
static const uint64_t kVKMs = 1000000ull;
static const uint64_t kVKAXBudgetNs = 120 * kVKMs;
static const uint64_t kVKAXBudgetCompletionNs = 250 * kVKMs;
static const uint64_t kVKAXRecoveryNs = 60 * kVKMs;   // extra, only to find out what a failed AX edit did
static const uint64_t kVKAXMinCallNs = 5 * kVKMs;
static const uint64_t kVKAXBackoffNs = 30000 * kVKMs;
// The cross-check runs only when the previous key came at least this long ago: with keys arriving
// back-to-back the app has not drawn the previous replacement yet, so its text would be stale.
static const uint64_t kVKCrossCheckIdleNs = 250 * kVKMs;
// Consecutive cross-check contradictions (no match in between) after which the check stays off for
// that process: an editor whose AX text is not what is on screen must not keep losing words.
static const int kVKCrossCheckMaxStrikes = 2;

static uint64_t gAXKeyStart = 0;    // [tap]
static uint64_t gAXDeadline = 0;    // [tap]
static pid_t gAXBackoffPid = 0;     // [tap]
static uint64_t gAXBackoffUntil = 0;
static NSMutableDictionary<NSNumber *, NSNumber *> *gCrossCheckStrikes = nil;  // [tap] pid -> strikes

static void VKAXStartKey(void) {
    gAXKeyStart = VKNowNs();
    gAXDeadline = gAXKeyStart + kVKAXBudgetNs;
}

/// Gives `el` the time left in this key's budget as its messaging timeout; false when it is spent.
static bool VKAXBudget(AXUIElementRef el) {
    const uint64_t now = VKNowNs();
    if (!el || now + kVKAXMinCallNs > gAXDeadline) return false;
    AXUIElementSetMessagingTimeout(el, (float)((double)(gAXDeadline - now) / 1e9));
    return true;
}

static void VKAXFailed(AXError err) {
    gFocus.textAX = false;
    if (err == kAXErrorCannotComplete && !gFocus.completionField) {  // timed out / not answering
        gAXBackoffPid = gFocus.pid;
        gAXBackoffUntil = VKNowNs() + kVKAXBackoffNs;
    }
}

static NSString *VKBundleForPid(pid_t pid) {
    static NSMutableDictionary<NSNumber *, NSString *> *cache = [NSMutableDictionary dictionary];  // [tap]
    NSString *b = cache[@(pid)];
    if (b) return b;
    b = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier ?: @"";
    if (cache.count > 64) [cache removeAllObjects];
    cache[@(pid)] = b;
    return b;
}

/// Value of one attribute out of an AXUIElementCopyMultipleAttributeValues answer (nil for an
/// attribute the app reported an error for).
static id VKAXMultiValue(NSArray *values, NSUInteger i) {
    if (i >= values.count) return nil;
    id v = values[i];
    if (CFGetTypeID((__bridge CFTypeRef)v) == AXValueGetTypeID() &&
        AXValueGetType((__bridge AXValueRef)v) == kAXValueTypeAXError) return nil;
    return v == (id)kCFNull ? nil : v;
}

/// The focused element, its owner and whether it is an inline-completion field: looked up once
/// per reset, and only when a replacement needs it. The owner comes from the element's pid, not
/// from the frontmost app (Spotlight takes focus while another app stays frontmost).
static VKFocus &VKCurrentFocus(void) {
    const unsigned answers = gSpotlightAnswers.load();
    if (gFocus.known) {
        // Spotlight opened or closed since the lookup (its answer arrives after the shortcut that
        // opened it): look again for the element that has focus now.
        if (answers == gFocus.spotlightAnswers || VKSpotlightHasFocus() == gFocus.spotlight) {
            gFocus.spotlightAnswers = answers;
            return gFocus;
        }
        VKForgetFocus();
    }
    gFocus.known = true;
    const bool spotlight = VKSpotlightHasFocus();
    gFocus.spotlight = spotlight;
    gFocus.spotlightAnswers = answers;
    // Chromium/Electron/Firefox: no AX at all (see VKAvoidsAX) unless Spotlight sits in front of them.
    if (!spotlight && VKAvoidsAX(gFrontPid, gFrontBundle)) return gFocus;
    if (!AXIsProcessTrusted()) return gFocus;

    // Spotlight open: ask its process directly, with the larger budget (the system-wide query goes
    // through the frontmost app's focus first and is the one that fails or times out most).
    const bool askSpotlight = spotlight && gSpotlightPid > 0;
    if (askSpotlight) gAXDeadline = std::max(gAXDeadline, gAXKeyStart + kVKAXBudgetCompletionNs);
    AXUIElementRef root = askSpotlight ? AXUIElementCreateApplication(gSpotlightPid) : AXUIElementCreateSystemWide();
    // The system-wide element is never given a timeout here: that would set the process-wide default
    // (set once, deliberately, in VKStartTapThread).
    CFTypeRef el = NULL;
    AXError err = kAXErrorCannotComplete;
    if (!askSpotlight || VKAXBudget(root)) err = AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute, &el);
    CFRelease(root);
    if (err != kAXErrorSuccess || !el) {
        if (el) CFRelease(el);
        if (askSpotlight) gFocus.known = false;  // Spotlight busy: try again on the next replacement
        return gFocus;
    }
    gFocus.element = (AXUIElementRef)el;
    AXUIElementGetPid(gFocus.element, &gFocus.pid);
    gFocus.bundle = VKBundleForPid(gFocus.pid);
    if (VKAvoidsAX(gFocus.pid, gFocus.bundle)) return gFocus;
    const bool spotlightField = [gFocus.bundle isEqualToString:@"com.apple.Spotlight"];
    if (spotlightField) {
        gAXDeadline = std::max(gAXDeadline, gAXKeyStart + kVKAXBudgetCompletionNs);
        gFocus.completionField = true;  // no role round trip needed
        gFocus.textAX = true;
        return gFocus;
    }
    if (gFocus.pid == gAXBackoffPid && VKNowNs() < gAXBackoffUntil) return gFocus;

    CFArrayRef values = NULL;  // role + subrole in one round trip
    NSArray *attrs = @[(id)kAXRoleAttribute, (id)kAXSubroleAttribute];
    if (VKAXBudget(gFocus.element)) {
        err = AXUIElementCopyMultipleAttributeValues(gFocus.element, (__bridge CFArrayRef)attrs, 0, &values);
        if (err != kAXErrorSuccess) VKAXFailed(err);
    }
    if (!values) return gFocus;
    NSArray *v = (__bridge_transfer NSArray *)values;
    id role = VKAXMultiValue(v, 0), subrole = VKAXMultiValue(v, 1);
    gFocus.completionField = [role isEqual:@"AXSearchField"] || [subrole isEqual:@"AXSearchField"];
    if (gFocus.completionField) gAXDeadline = std::max(gAXDeadline, gAXKeyStart + kVKAXBudgetCompletionNs);
    gFocus.textAX = true;
    return gFocus;
}

/// Caret / selection (UTF-16 units) and, when `length` is given, the text length, in one round
/// trip. False when the app does not tell.
static bool VKAXSelection(CFRange *sel, CFIndex *length) {
    if (length) *length = -1;
    if (!VKAXBudget(gFocus.element)) return false;
    NSArray *attrs = length ? @[(id)kAXSelectedTextRangeAttribute, (id)kAXNumberOfCharactersAttribute]
                            : @[(id)kAXSelectedTextRangeAttribute];
    CFArrayRef values = NULL;
    AXError err = AXUIElementCopyMultipleAttributeValues(gFocus.element, (__bridge CFArrayRef)attrs, 0, &values);
    if (err != kAXErrorSuccess || !values) {
        if (values) CFRelease(values);
        VKAXFailed(err);
        return false;
    }
    NSArray *v = (__bridge_transfer NSArray *)values;
    id r = VKAXMultiValue(v, 0);
    if (!r || CFGetTypeID((__bridge CFTypeRef)r) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)r, kAXValueTypeCFRange, sel) || sel->location < 0 || sel->length < 0) {
        gFocus.textAX = false;
        return false;
    }
    id n = length ? VKAXMultiValue(v, 1) : nil;
    if ([n isKindOfClass:[NSNumber class]]) *length = (CFIndex)[(NSNumber *)n longValue];
    return true;
}

/// Up to `maxLen` UTF-16 units of text right before `caret`; nil when the app does not tell.
static NSString *VKAXTextBefore(CFIndex caret, CFIndex maxLen) {
    CFIndex start = caret > maxLen ? caret - maxLen : 0;
    CFRange r = CFRangeMake(start, caret - start);
    if (r.length == 0) return @"";
    if (!VKAXBudget(gFocus.element)) return nil;
    AXValueRef rv = AXValueCreate(kAXValueTypeCFRange, &r);
    CFTypeRef s = NULL;
    AXError err = AXUIElementCopyParameterizedAttributeValue(gFocus.element, kAXStringForRangeParameterizedAttribute, rv, &s);
    CFRelease(rv);
    if (err == kAXErrorSuccess && s && CFGetTypeID(s) == CFStringGetTypeID()) return (__bridge_transfer NSString *)s;
    if (s) CFRelease(s);
    if (err == kAXErrorCannotComplete) {
        VKAXFailed(err);
        return nil;
    }
    // No AXStringForRange: fall back to the whole AXValue (small fields only).
    if (!VKAXBudget(gFocus.element)) return nil;
    CFTypeRef v = NULL;
    err = AXUIElementCopyAttributeValue(gFocus.element, kAXValueAttribute, &v);
    NSString *value = (err == kAXErrorSuccess && v && CFGetTypeID(v) == CFStringGetTypeID())
        ? (__bridge_transfer NSString *)v : nil;
    if (!value && v) CFRelease(v);
    if (err == kAXErrorCannotComplete) VKAXFailed(err);
    if (!value || (CFIndex)value.length < caret || value.length > 100000) return nil;
    return [value substringWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)(caret - start))];
}

static NSString *VKNSString(const std::u32string &s) {
    NSString *r = [NSString stringWithUTF8String:viskey::u32_to_utf8(s).c_str()];
    return (r ?: @"").precomposedStringWithCanonicalMapping;
}

enum class VKCrossCheckResult { Match, Unknown, Contradiction };

/// Compares the text left of the caret with what the engine believes this word shows. Only a
/// positive contradiction counts: no text, a caret at 0 or less text than the word (editors whose
/// focused element is a hidden input, custom editors reporting nothing) is "unknown", and text
/// ending with an earlier state of the word means the app is still drawing the last replacement.
static VKCrossCheckResult VKCrossCheck(NSString *left, const std::u32string &shown) {
    if (!left) return VKCrossCheckResult::Unknown;
    NSString *l = left.precomposedStringWithCanonicalMapping;
    NSString *word = VKNSString(shown);
    if (l.length < word.length) return VKCrossCheckResult::Unknown;
    if ([l hasSuffix:word]) return VKCrossCheckResult::Match;
    for (const auto &w : gWordScreens) {
        if (!w.empty() && [l hasSuffix:VKNSString(w)]) return VKCrossCheckResult::Match;
    }
    return VKCrossCheckResult::Contradiction;
}

static bool VKCrossCheckEnabledFor(pid_t pid) {
    return [gCrossCheckStrikes[@(pid)] intValue] < kVKCrossCheckMaxStrikes;
}

static void VKCrossCheckRecord(pid_t pid, bool contradiction) {
    if (!gCrossCheckStrikes) gCrossCheckStrikes = [NSMutableDictionary dictionary];
    int strikes = contradiction ? [gCrossCheckStrikes[@(pid)] intValue] + 1 : 0;
    if (gCrossCheckStrikes.count > 64) [gCrossCheckStrikes removeAllObjects];
    gCrossCheckStrikes[@(pid)] = @(strikes);
}

#pragma mark - Replacement

struct VKReplacePlan {
    bool axReplace = false;        // replace axRange with the new text over AX (inline-completion fields)
    CFRange axRange = {0, 0};
    CFRange axOriginal = {0, 0};   // selection before the replacement (restored when it fails half-way)
    bool clearCompletion = false;  // Forward Delete before the Backspaces (inline-completion fields)
    bool u202f = false;            // U+202F + Delete work-around before the Backspaces (browsers)
};

/// Decides how to replace the word that currently shows `shown` on screen. Returns false when the
/// optional AX cross-check finds that the text left of the caret positively contradicts that word
/// (caret moved, text changed by someone else): the caller then resets the engine instead of
/// deleting blindly.
static bool VKPlanReplacement(const viskey::KeyProcessResult &res, const std::u32string &shown, uint64_t gapNs,
                              VKReplacePlan &plan) {
    if (res.backspaces <= 0) return true;
    VKAXStartKey();
    VKFocus &f = VKCurrentFocus();
    NSString *owner = f.bundle.length ? f.bundle : gFrontBundle;
    const bool browser = VKIsBrowserFamily(owner);
    const bool axCompletion = f.textAX && f.completionField && !browser && gEngine.config().fix_autocomplete;
    const bool crossCheck = f.textAX && gAXCrossCheck && gapNs >= kVKCrossCheckIdleNs && !shown.empty() &&
                            VKCrossCheckEnabledFor(f.pid);

    if (axCompletion || crossCheck) {
        CFRange sel;
        CFIndex len = -1;
        // The text length comes in the same round trip, for the keystroke fallback's Forward Delete.
        if (VKAXSelection(&sel, axCompletion ? &len : NULL)) {
            NSString *word = VKNSString(shown);
            NSString *left = VKAXTextBefore(sel.location, (CFIndex)word.length + 8);
            if (crossCheck) {
                VKCrossCheckResult c = VKCrossCheck(left, shown);
                if (c != VKCrossCheckResult::Unknown) VKCrossCheckRecord(f.pid, c == VKCrossCheckResult::Contradiction);
                if (c == VKCrossCheckResult::Contradiction) return false;
            }
            if (axCompletion) {
                // Spotlight computes its inline completion asynchronously and draws it after the caret
                // (it is not part of the AX text); a Backspace that arrives while it is shown only
                // removes the completion. Replacing the word over AX is immune to that: select the
                // word's characters (plus a selected completion) and set the selected text. Only when
                // the text left of the caret is verifiably the word (the app has caught up).
                if ((size_t)res.backspaces <= shown.size() && left &&
                    [left.precomposedStringWithCanonicalMapping hasSuffix:word]) {
                    NSString *gone = VKNSString(shown.substr(shown.size() - (size_t)res.backspaces));
                    if ((CFIndex)gone.length <= sel.location) {
                        plan.axReplace = true;
                        plan.axRange = CFRangeMake(sel.location - (CFIndex)gone.length, (CFIndex)gone.length + sel.length);
                        plan.axOriginal = sel;
                    }
                }
                // Keystroke fallback: a Forward Delete first removes a completion shown at that moment
                // (or a selected one) and does nothing at the end of the text without one.
                plan.clearCompletion = sel.length > 0 || (len >= 0 && sel.location == len);
                return true;
            }
        }
    }

    // No AX answer (or not a completion field): the U+202F work-around for browser families and for
    // Spotlight recognised by its window, as before.
    if (!gEngine.config().fix_autocomplete) return true;
    if (!res.autocomplete_fix_needed && res.backspaces != 1) return true;
    plan.u202f = VKIsAutocompleteApp(owner) || VKSpotlightHasFocus();
    return true;
}

static void VKNotePosted(int units);
static void VKLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// Replacement events are posted through the tap proxy of the key being handled, so they enter
// the event stream right where that key was and stay ahead of keys already queued behind it.
// (CGEventPost to the session tap is a separate path: when keys arrive back-to-back, queued real
// keys overtook the injected Backspaces/text and garbled the word: "Tooi ddi" -> "Tôọ di".)
// All of them go out back-to-back; an app listed in `injectDelayUs` gets a short pause between
// the Backspaces and the text (default: none).
static void sendReplacementEvents(CGEventTapProxy proxy, int backspaces, const std::string &commitText,
                                  const VKReplacePlan &plan) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) {
        VKLog(@"[VisKey] replacement dropped: CGEventSourceCreate failed");
        return;
    }

    auto post = [&](CGEventRef ev) {
        if (proxy) {
            CGEventTapPostEvent(proxy, ev);
        } else {
            CGEventPost(kCGSessionEventTap, ev);
        }
    };

    auto postKey = [&](CGKeyCode keyCode, bool keyDown) {
        CGEventRef ev = CGEventCreateKeyboardEvent(source, keyCode, keyDown);
        CGEventSetFlags(ev, 0); // a held Shift/Option must not turn Delete into another combo
        CGEventSetIntegerValueField(ev, kCGKeyboardEventAutorepeat, 0);
        CGEventSetIntegerValueField(ev, kCGEventSourceUserData, kVisKeyEventMagic);
        if (keyDown) VKNotePosted(0);
        post(ev);
        CFRelease(ev);
    };

    auto postUnicode = [&](const UniChar *chars, UniCharCount len) {
        // Never key code 0 (A): see kVKUnicodeKeyCode.
        CGEventRef down = CGEventCreateKeyboardEvent(source, kVKUnicodeKeyCode, true);
        CGEventRef up   = CGEventCreateKeyboardEvent(source, kVKUnicodeKeyCode, false);
        CGEventSetFlags(down, 0);
        CGEventSetFlags(up, 0);
        CGEventSetIntegerValueField(down, kCGKeyboardEventAutorepeat, 0);
        CGEventSetIntegerValueField(up,   kCGKeyboardEventAutorepeat, 0);
        CGEventSetIntegerValueField(down, kCGEventSourceUserData, kVisKeyEventMagic);
        CGEventSetIntegerValueField(up,   kCGEventSourceUserData, kVisKeyEventMagic);
        CGEventKeyboardSetUnicodeString(down, len, chars);
        CGEventKeyboardSetUnicodeString(up,   len, chars);
        VKNotePosted((int)len);
        post(down);
        post(up);
        CFRelease(down);
        CFRelease(up);
    };

    if (plan.u202f && backspaces > 0) {
        UniChar emptyFix = 0x202F;
        postUnicode(&emptyFix, 1);
        postKey((CGKeyCode)kVK_Delete, true);
        postKey((CGKeyCode)kVK_Delete, false);
    }

    if (plan.clearCompletion && backspaces > 0) {
        postKey((CGKeyCode)kVK_ForwardDelete, true);
        postKey((CGKeyCode)kVK_ForwardDelete, false);
    }

    for (int i = 0; i < backspaces; ++i) {
        postKey((CGKeyCode)kVK_Delete, true);
        postKey((CGKeyCode)kVK_Delete, false);
    }

    if (!commitText.empty()) {
        NSString *nsText = [NSString stringWithUTF8String:commitText.c_str()];
        if (nsText && nsText.length > 0) {
            if (backspaces > 0 && gInjectDelayUs.count) {
                // The pause only holds this thread before the text event is posted; events already
                // posted through the proxy are on their way, so it only spaces Backspaces and text
                // for apps that mishandle them back-to-back. Not needed by any app measured so far.
                NSString *owner = gFocus.bundle.length ? gFocus.bundle : gFrontBundle;
                id value = gInjectDelayUs[owner];
                int us = [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSString class]] ? [value intValue] : 0;
                if (us > 0) usleep((useconds_t)MIN(us, 20000));
            }
            std::vector<UniChar> buffer(nsText.length);
            [nsText getCharacters:buffer.data() range:NSMakeRange(0, nsText.length)];
            postUnicode(buffer.data(), (UniCharCount)buffer.size());
        }
    }

    CFRelease(source);
}

enum class VKAXEdit { Applied, NotApplied, Unknown };

static bool VKAXSetRange(CFRange r, AXError *errOut) {
    AXValueRef rv = AXValueCreate(kAXValueTypeCFRange, &r);
    AXError err = VKAXBudget(gFocus.element)
        ? AXUIElementSetAttributeValue(gFocus.element, kAXSelectedTextRangeAttribute, rv) : kAXErrorCannotComplete;
    CFRelease(rv);
    if (errOut) *errOut = err;
    return err == kAXErrorSuccess;
}

static bool VKRangeEqual(CFRange a, CFRange b) { return a.location == b.location && a.length == b.length; }

/// Replaces `plan.axRange` of the focused element with `text` over Accessibility: select it, then set
/// the selected text. A timed-out request may still be carried out later (the app answers in
/// order), so after any failure the field is read back before anything else is sent:
///   Applied     the field holds the new text (possibly after a late answer);
///   NotApplied  the field is as before (a half-done edit was undone): keystrokes are safe;
///   Unknown     could not tell: the caller must not send keystrokes on top.
static VKAXEdit VKAXReplace(const VKReplacePlan &plan, const std::string &text) {
    NSString *ns = [NSString stringWithUTF8String:text.c_str()];
    if (!ns || !gFocus.element) return VKAXEdit::NotApplied;
    const CFRange target = plan.axRange;
    AXError err;
    if (!VKAXSetRange(target, &err)) {
        if (err != kAXErrorCannotComplete) return VKAXEdit::NotApplied;  // refused outright: nothing changed
        gAXDeadline = VKNowNs() + kVKAXRecoveryNs;
        CFRange now;
        if (!VKAXSelection(&now, NULL)) return VKAXEdit::Unknown;
        if (VKRangeEqual(now, plan.axOriginal)) return VKAXEdit::NotApplied;
        if (!VKRangeEqual(now, target)) return VKAXEdit::Unknown;
        // the late selection did land: go on with the text
    }
    err = VKAXBudget(gFocus.element)
        ? AXUIElementSetAttributeValue(gFocus.element, kAXSelectedTextAttribute, (__bridge CFStringRef)ns)
        : kAXErrorCannotComplete;
    if (err == kAXErrorSuccess) return VKAXEdit::Applied;

    // The word is selected but the text did not arrive (yet). Find out which, and put the caret back
    // where it was when the text was not set, so the keystroke fallback starts from the old state.
    gAXDeadline = VKNowNs() + kVKAXRecoveryNs;
    CFRange now;
    if (!VKAXSelection(&now, NULL)) return VKAXEdit::Unknown;
    const CFIndex newLen = (CFIndex)ns.length;
    if (now.length == 0 && now.location == target.location + newLen) {
        NSString *left = VKAXTextBefore(now.location, newLen);
        if ([left.precomposedStringWithCanonicalMapping isEqualToString:ns.precomposedStringWithCanonicalMapping]) {
            return VKAXEdit::Applied;  // the late answer went through
        }
    }
    if (VKRangeEqual(now, target) && VKAXSetRange(plan.axOriginal, NULL)) return VKAXEdit::NotApplied;
    return VKAXEdit::Unknown;
}

// Diagnostic trace (defaults `debugTrace`, off by default; meant for test VMs and for a short,
// consented session on a user's Mac). It never logs typed text: only counts, lengths, timings,
// bundle ids and pids. Lines start with "[VisKey]" (read them with /usr/bin/log, not zsh's `log`).
static bool gDebugTrace = false;
static uint64_t gTraceKeyNs = 0;     // [tap] when the key being handled reached the tap
static uint64_t gTraceGapNs = 0;     // [tap] time since the key before it

/// Logs one line with every argument public: the unified log redacts dynamic strings from NSLog
/// ("<private>"), and these lines hold only bundle ids, pids, counts and timings.
static void VKLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    // Written from a background queue: the tap thread only formats the line.
    static dispatch_queue_t queue = dispatch_queue_create("org.viskey.trace", DISPATCH_QUEUE_SERIAL);
    dispatch_async(queue, ^{
        os_log(OS_LOG_DEFAULT, "%{public}s", line.UTF8String);
    });
}

/// Like VKLog for a delivery line: the target pid's bundle id is looked up on the log queue.
static void VKLogDelivery(unsigned seq, int units, pid_t target, double ms) {
    static dispatch_queue_t queue = dispatch_queue_create("org.viskey.trace-delivery", DISPATCH_QUEUE_SERIAL);
    dispatch_async(queue, ^{
        NSString *bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:target].bundleIdentifier ?: @"?";
        NSString *what = units ? [NSString stringWithFormat:@"text(%d)", units] : @"backspace";
        os_log(OS_LOG_DEFAULT, "%{public}s",
               [NSString stringWithFormat:@"[VisKey] delivery #%u: %@ -> pid %d (%@) after %.1f ms", seq, what,
                                          target, bundle, ms].UTF8String);
    });
}
#define VKTrace(...) do { if (gDebugTrace) VKLog(__VA_ARGS__); } while (0)

// Delivery check (debugTrace only): a listen-only tap at the annotated session point, the last
// stop before an app's event queue, sees every VisKey-injected key down after all other HID and
// session taps, together with the pid the window server routes it to. Each replacement's events
// are queued here when posted and matched when seen, so a log shows whether the Backspaces and the
// text both reached the app the word is typed in, how long it took, and which ones never arrived.
struct VKPostedKey {
    uint64_t postedNs;
    int units;       // 0 = Backspace / Delete / Forward Delete, > 0 = text event of that many UTF-16 units
    unsigned seq;    // replacement number
};
static std::vector<VKPostedKey> gPostedKeys;   // [tap] posted, not seen yet (oldest first)
static unsigned gReplaceSeq = 0;               // [tap]
static CFMachPortRef gDeliveryTap = NULL;      // [tap]
static CFRunLoopSourceRef gDeliverySource = NULL;
static const uint64_t kVKDeliveryLostNs = 1000 * 1000 * 1000ULL;

static void VKNotePosted(int units) {
    if (!gDeliveryTap) return;
    if (gPostedKeys.size() > 256) gPostedKeys.erase(gPostedKeys.begin(), gPostedKeys.begin() + 128);
    gPostedKeys.push_back({VKNowNs(), units, gReplaceSeq});
}

static void VKReportLostPosts(uint64_t now) {
    while (!gPostedKeys.empty() && now - gPostedKeys.front().postedNs > kVKDeliveryLostNs) {
        const VKPostedKey &k = gPostedKeys.front();
        VKLog(@"[VisKey] delivery #%u: %@ NOT seen at the session tap after %llu ms",
              k.seq, k.units ? [NSString stringWithFormat:@"text(%d)", k.units] : @"backspace",
              (now - k.postedNs) / 1000000ULL);
        gPostedKeys.erase(gPostedKeys.begin());
    }
}

static CGEventRef VKDeliveryCallback(CGEventTapProxy, CGEventType type, CGEventRef event, void *) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        VKLog(@"[VisKey] delivery tap disabled (%d), re-enabling", (int)type);
        if (gDeliveryTap) CGEventTapEnable(gDeliveryTap, true);
        return event;
    }
    if (type != kCGEventKeyDown || CGEventGetIntegerValueField(event, kCGEventSourceUserData) != kVisKeyEventMagic) {
        return event;
    }
    const uint64_t now = VKNowNs();
    UniChar chars[16];
    UniCharCount n = 0;
    const CGKeyCode code = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    const bool deletion = code == kVK_Delete || code == kVK_ForwardDelete;
    if (!deletion) CGEventKeyboardGetUnicodeString(event, 16, &n, chars);
    const int units = deletion ? 0 : (int)n;
    const pid_t target = (pid_t)CGEventGetIntegerValueField(event, kCGEventTargetUnixProcessID);
    // Match the oldest posted event of the same kind; anything older than it was skipped.
    size_t i = 0;
    while (i < gPostedKeys.size() && (gPostedKeys[i].units == 0) != (units == 0)) i++;
    if (i < gPostedKeys.size()) {
        const VKPostedKey k = gPostedKeys[i];
        if (k.units != units) {
            VKLog(@"[VisKey] delivery #%u: text arrived with %d units, %d posted", k.seq, units, k.units);
        }
        VKLogDelivery(k.seq, units, target, (now - k.postedNs) / 1e6);
        gPostedKeys.erase(gPostedKeys.begin() + (long)i);
    } else {
        VKLog(@"[VisKey] delivery: unexpected injected %@ -> pid %d",
              units ? [NSString stringWithFormat:@"text(%d)", units] : @"backspace", target);
    }
    VKReportLostPosts(now);
    return event;
}

/// [tap] Creates / removes the delivery-check tap when debugTrace is switched on / off.
/// Lives only alongside the main tap (which exists only while VisKey is trusted): created with it,
/// removed with it and rebuilt with it after Accessibility is revoked and granted again, so it can
/// never be the one asking for a permission.
static void VKSetDeliveryCheck(bool on) {
    on = on && gTap != NULL && AXIsProcessTrusted();
    if (on == (gDeliveryTap != NULL)) return;
    if (!on) {
        CFRunLoopSourceInvalidate(gDeliverySource);
        CFRelease(gDeliverySource);
        CGEventTapEnable(gDeliveryTap, false);
        CFMachPortInvalidate(gDeliveryTap);
        CFRelease(gDeliveryTap);
        gDeliveryTap = NULL;
        gDeliverySource = NULL;
        gPostedKeys.clear();
        return;
    }
    gDeliveryTap = CGEventTapCreate(kCGAnnotatedSessionEventTap, kCGTailAppendEventTap, kCGEventTapOptionListenOnly,
                                    CGEventMaskBit(kCGEventKeyDown), VKDeliveryCallback, NULL);
    if (!gDeliveryTap) {
        VKLog(@"[VisKey] debugTrace: could not create the delivery-check tap");
        return;
    }
    gDeliverySource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gDeliveryTap, 0);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), gDeliverySource, kCFRunLoopCommonModes);
    CGEventTapEnable(gDeliveryTap, true);
    VKLog(@"[VisKey] debugTrace on: replacement and delivery lines follow (no typed text is logged)");
}

static void VKApplyReplacement(CGEventTapProxy proxy, const viskey::KeyProcessResult &res, const VKReplacePlan &plan) {
    VKAXEdit ax = plan.axReplace ? VKAXReplace(plan, res.commit_text) : VKAXEdit::NotApplied;
    ++gReplaceSeq;
    if (gDebugTrace) {
        NSString *text = [NSString stringWithUTF8String:res.commit_text.c_str()] ?: @"";
        VKLog(@"[VisKey] replace #%u bs=%d text=%lu owner=%@ front=%@ focusApp=%@ completionField=%d textAX=%d ax=%d "
              @"axResult=%d range=%ld,%ld fwdDel=%d u202f=%d gap=%.0fms planned=%.1fms",
              gReplaceSeq, res.backspaces, (unsigned long)text.length,
              gFocus.bundle.length ? gFocus.bundle : gFrontBundle, gFrontBundle, gFocus.bundle ?: @"-",
              gFocus.completionField, gFocus.textAX, plan.axReplace, (int)ax, (long)plan.axRange.location,
              (long)plan.axRange.length, plan.clearCompletion, plan.u202f,
              gTraceGapNs == UINT64_MAX ? -1.0 : gTraceGapNs / 1e6, (VKNowNs() - gTraceKeyNs) / 1e6);
    }
    if (ax == VKAXEdit::Applied) return;
    if (ax == VKAXEdit::Unknown) {
        // The field may still change under a pending AX edit: never type on top of it. The key is
        // dropped and the word forgotten; keystrokes take over from the next key on.
        resetEngine();
        gFocus.known = true;  // (reset cleared it) no AX for the rest of this word...
        gFocus.textAX = false;
        return;
    }
    sendReplacementEvents(proxy, res.backspaces, res.commit_text, plan);
}

/// Remembers what the word now shows (see gWordScreens).
static void VKNoteWordScreen(void) {
    if (gLastRawWord.empty()) {
        gWordScreens.clear();
        return;
    }
    std::u32string now = gEngine.get_displayed_u32();
    if (gWordScreens.empty() || gWordScreens.back() != now) gWordScreens.push_back(now);
    if (gWordScreens.size() > 32) gWordScreens.erase(gWordScreens.begin());
}

#pragma mark - Focus changes inside an app (AX observer)

// [tap] Observer for focus moving to another element inside the frontmost app (a new tab, a
// dialog's field, a field focused by the app itself): any of those resets the word. Registration
// talks to the app, so it runs on a background queue and never holds up a key.
static AXObserverRef gFocusObserver = NULL;
static std::atomic<unsigned> gFocusObserverGen{0};  // bumped on main per app activation
static AXUIElementRef gLastObservedFocus = NULL;   // [tap] element of the last focus notification
// A focus notification arrives asynchronously; one that comes this soon after a click / Tab /
// shortcut / app switch (which already reset the word) belongs to that event, not to the keys typed
// since.
static const uint64_t kVKFocusNoteGraceNs = 200ull * 1000000ull;

static void VKFocusChangedCallback(AXObserverRef, AXUIElementRef element, CFStringRef notification, void *) {
    @autoreleasepool {  // delivered on the tap thread (the observer's source lives in its run loop)
        if (CFEqual(notification, kAXFocusedUIElementChangedNotification)) {
            // Re-announced element (JS refocusing the same input, a re-render keeping it): not a move.
            const bool same = element && gLastObservedFocus && CFEqual(element, gLastObservedFocus);
            if (gLastObservedFocus) CFRelease(gLastObservedFocus);
            gLastObservedFocus = element ? (AXUIElementRef)CFRetain(element) : NULL;
            if (same) return;
            if (element && gFocus.element && CFEqual(element, gFocus.element)) return;  // the field we type in
        }
        if (VKNowNs() - gLastEventResetNs < kVKFocusNoteGraceNs) return;
        resetEngine();
    }
}

static void VKWatchFocusChanges(pid_t pid, NSString *bundle) {
    const unsigned gen = ++gFocusObserverGen;
    static dispatch_queue_t queue = dispatch_queue_create("org.viskey.ax-observer", DISPATCH_QUEUE_SERIAL);
    dispatch_async(queue, ^{
        AXObserverRef obs = NULL;
        if (pid > 0 && AXIsProcessTrusted() && !VKAvoidsAX(pid, bundle) &&
            AXObserverCreate(pid, VKFocusChangedCallback, &obs) == kAXErrorSuccess) {
            AXUIElementRef app = AXUIElementCreateApplication(pid);
            AXUIElementSetMessagingTimeout(app, 0.5f);
            AXError a = AXObserverAddNotification(obs, app, kAXFocusedUIElementChangedNotification, NULL);
            AXObserverAddNotification(obs, app, kAXFocusedWindowChangedNotification, NULL);
            CFRelease(app);
            if (a != kAXErrorSuccess) {
                CFRelease(obs);
                obs = NULL;
            }
        }
        VKOnTapThread(^{
            if (gen != gFocusObserverGen) {  // another app was activated meanwhile
                if (obs) CFRelease(obs);
                return;
            }
            if (gFocusObserver) {
                CFRunLoopRemoveSource(gTapRunLoop, AXObserverGetRunLoopSource(gFocusObserver), kCFRunLoopDefaultMode);
                CFRelease(gFocusObserver);
            }
            gFocusObserver = obs;
            if (obs) CFRunLoopAddSource(gTapRunLoop, AXObserverGetRunLoopSource(obs), kCFRunLoopDefaultMode);
        });
    });
}

#pragma mark - Event tap callback (tap thread)

/// Keys that move the caret or leave the field: the word on screen can no longer be edited.
static bool VKIsWordBoundaryKey(CGKeyCode keyCode, CGEventFlags flags) {
    switch (keyCode) {
        case kVK_LeftArrow: case kVK_RightArrow: case kVK_UpArrow: case kVK_DownArrow:
        case kVK_Home: case kVK_End: case kVK_PageUp: case kVK_PageDown:
        case kVK_ForwardDelete: case kVK_Help:
        case kVK_Escape: case kVK_Tab: case kVK_Return: case kVK_ANSI_KeypadEnter:
            return true;
        default:
            break;
    }
    // Fn/Globe + key: Fn-arrows (Home/End/Page keys on laptops) and the Globe shortcuts.
    return (flags & kCGEventFlagMaskSecondaryFn) != 0;
}

static CGEventRef VKHandleKeyDown(CGEventTapProxy proxy, CGEventRef event) {
    if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == kVisKeyEventMagic) {
        return event;
    }
    const uint64_t now = VKNowNs();
    const uint64_t gapNs = gLastKeyNs ? now - gLastKeyNs : UINT64_MAX;
    gLastKeyNs = now;
    gTraceKeyNs = now;
    gTraceGapNs = gapNs;

    // While the user records a hotkey in Settings, let every key through untouched.
    if (gHotkeyRecording.load(std::memory_order_relaxed)) {
        resetEngine();
        return event;
    }

    if (IsSecureEventInputEnabled()) {
        resetEngine();
        return event;
    }

    CGEventFlags flags = CGEventGetFlags(event);
    CGKeyCode keyCode  = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);

    bool ctrlPressed  = (flags & kCGEventFlagMaskControl) != 0;
    bool cmdPressed   = (flags & kCGEventFlagMaskCommand) != 0;
    bool optPressed   = (flags & kCGEventFlagMaskAlternate) != 0;
    unsigned long mods = VKModsFromCGFlags(flags);

    if (VKHotkeyMatches(gHotPrimary, keyCode, mods) || VKHotkeyMatches(gHotSecondary, keyCode, mods)) {
        // Switch here, at once, so the very next keys are already in the new mode (the model, HUD
        // and per-app memory follow on main and push the same value back).
        gVietnamese = !gVietnamese;
        resetEngineForEvent();
        const unsigned seq = ++gVIToggleSeq;
        const BOOL vietnamese = gVietnamese;
        dispatch_async(dispatch_get_main_queue(), ^{
            gMainVIToggleSeq = seq;
            [gController setVietnamese:vietnamese showHUD:YES];
        });
        return NULL;
    }
    if (VKHotkeyMatches(gHotMethod, keyCode, mods)) {
        gEngine.config().input_method = gEngine.config().input_method == "telex" ? "vni" : "telex";
        resetEngineForEvent();
        const unsigned seq = ++gMethodToggleSeq;
        NSString *method = gEngine.config().input_method == "vni" ? @"vni" : @"telex";
        dispatch_async(dispatch_get_main_queue(), ^{
            gMainMethodToggleSeq = seq;
            [gController setInputMethod:method];
        });
        return NULL;
    }

    if (cmdPressed || ctrlPressed || optPressed) {
        resetEngineForEvent(true);
        return event;
    }

    if (!gVietnamese) {
        return event;
    }

    if (VKIsWordBoundaryKey(keyCode, flags)) {
        // Esc / Return close the Spotlight panel.
        resetEngineForEvent(keyCode == kVK_Escape || keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter);
        return event;
    }

    const std::u32string shown = gEngine.get_displayed_u32();

    if (keyCode == kVK_Delete) {
        auto res = gEngine.process_backspace();
        gLastRawWord = res.raw_word;
        if (res.handled) {
            VKReplacePlan plan;
            if (!VKPlanReplacement(res, shown, gapNs, plan)) {
                resetEngine();   // the screen is not what we think: let the Backspace do its plain job
                return event;
            }
            VKApplyReplacement(proxy, res, plan);
            VKNoteWordScreen();
            return NULL;
        }
        VKNoteWordScreen();
        return event;
    }

    UniChar chars[4] = {0};
    UniCharCount actualLen = 0;
    CGEventKeyboardGetUnicodeString(event, 4, &actualLen, chars);
    if (actualLen != 1 || chars[0] > 127) {
        resetEngine();
        return event;
    }

    char ch = static_cast<char>(chars[0]);
    std::string prevRaw = gLastRawWord;
    auto res = gEngine.process_key(ch);
    gLastRawWord = res.raw_word;

    VKReplacePlan plan;
    if (res.handled && !VKPlanReplacement(res, shown, gapNs, plan)) {
        // AX cross-check mismatch: forget the word and treat this key as the start of a new one.
        resetEngine();
        prevRaw.clear();
        res = gEngine.process_key(ch);
        gLastRawWord = res.raw_word;
        plan = VKReplacePlan();
        if (res.backspaces > 0) {  // cannot happen from an empty word; never delete blindly
            resetEngine();
            return event;
        }
    }

    // Macro usage counter: the engine expands a macro when a non-word key ends a word whose
    // raw keys match a macro. Mirror that condition here without touching the engine.
    const auto &cfg = gEngine.config();
    bool isWordKey = std::isalpha((unsigned char)ch) != 0 ||
                     (cfg.input_method == "vni" && std::isdigit((unsigned char)ch) != 0 && !prevRaw.empty());
    if (res.handled && !isWordKey && cfg.enable_macros && !prevRaw.empty()) {
        std::string lower = VKAsciiLower(prevRaw);
        if (cfg.macros.find(lower) != cfg.macros.end()) {
            NSString *key = [NSString stringWithUTF8String:lower.c_str()];
            if (key) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [gController recordMacroUse:key];
                });
            }
        }
    }

    VKNoteWordScreen();
    if (!res.handled) {
        return event;
    }

    VKApplyReplacement(proxy, res, plan);
    return NULL;
}

static CGEventRef VisKeyEventCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void * /*refcon*/) {
    @autoreleasepool {
        if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
            // Timeout: re-enable at once. User input / Accessibility revoked: re-enabling fails until
            // permission is back; -permissionTick then rebuilds the tap. Either way, refresh the icon.
            if (gTap) CGEventTapEnable(gTap, true);
            VKLog(@"[VisKey] event tap disabled by %@, re-enabled (word reset)",
                  type == kCGEventTapDisabledByTimeout ? @"timeout" : @"user input");
            resetEngine();
            dispatch_async(dispatch_get_main_queue(), ^{
                [gController syncStatusItem];
            });
            return event;
        }

        if (type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown) {
            VKTrace(@"[VisKey] click: word reset");
            resetEngineForEvent(true);
            return event;
        }

        if (type == kCGEventFlagsChanged) {
            // Caps Lock toggled: the next letters change case, start a new word.
            if (CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == kVK_CapsLock) resetEngine();
            return event;
        }

        if (type != kCGEventKeyDown) {
            return event;
        }
        const uint64_t start = VKNowNs();
        CGEventRef out = VKHandleKeyDown(proxy, event);
        const uint64_t took = VKNowNs() - start;
        // The system switches a tap off when it answers late; say so whenever a key came close.
        if (took > 250 * kVKMs || (gDebugTrace && took > 20 * kVKMs)) {
            VKLog(@"[VisKey] slow key: the tap held it %.1f ms", took / 1e6);
        }
        return out;
    }
}

@implementation VisKeyController

- (NSDictionary<NSString *, NSString *> *)engineDefaultMacros {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    viskey::EngineConfig defaults;
    for (const auto &kv : defaults.macros) {
        NSString *k = [NSString stringWithUTF8String:kv.first.c_str()];
        NSString *v = [NSString stringWithUTF8String:kv.second.c_str()];
        if (k && v) d[k] = v;
    }
    return d;
}

- (NSString *)ownBundleId {
    return [NSBundle mainBundle].bundleIdentifier ?: @"org.viskey.inputmethod";
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    gController = self;

    if (self.snapshotDir) {
        self.snapshotMode = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self runSnapshotsInto:self.snapshotDir];
        });
        return;
    }

    self.model = [[VKModel alloc] initPersistent:YES defaultMacros:[self engineDefaultMacros]];
    [self.model load];
    self.model.actions = self;
    [VKModel setShared:self.model];
    VKStartTapThread();
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    [self frontAppDidChange:front vietnamese:nil];
    if (front.bundleIdentifier && ![front.bundleIdentifier isEqualToString:[self ownBundleId]]) {
        self.model.currentAppBundleId = front.bundleIdentifier;
        self.model.currentAppName = front.localizedName;
    }
    [self applyModelToEngine];
    [self installDebugStallHook];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(modelDidChange:)
                                                 name:VKModelDidChangeNotification object:self.model];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(environmentDidChange:)
                                                 name:VKEnvironmentDidChangeNotification object:self.model];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(environmentDidChange:)
                                                 name:VKUpdateStateDidChangeNotification object:self.model];

    self.hud = [[VKHUDController alloc] init];
    [self setupMainMenu];
    [self setupStatusBar];
    [self setupEventTap];

    self.lastTrusted = AXIsProcessTrusted() && self.eventTap ? YES : NO;
    self.model.accessibilityRefused = AXIsProcessTrusted() && !self.eventTap;
    __weak VisKeyController *weakSelf = self;
    self.permissionTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *timer) {
        [weakSelf permissionTick];
    }];

    [[[NSWorkspace sharedWorkspace] notificationCenter]
        addObserver:self
           selector:@selector(handleActiveAppChanged:)
               name:NSWorkspaceDidActivateApplicationNotification
             object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserverForName:NSWorkspaceDidWakeNotification
                                                                    object:nil
                                                                     queue:[NSOperationQueue mainQueue]
                                                                usingBlock:^(NSNotification *note) {
        [weakSelf probeEventTapPermission];
    }];

    if (!self.model.onboardingDone || !self.lastTrusted) {
        [self showOnboarding];
    }

    // Updates: Sparkle downloads, verifies (EdDSA) and installs them. If it cannot load, the old
    // check (GitHub releases API, opens the release page) runs instead: main-run-loop timers, the
    // request itself on a background session.
    self.sparkle = [VKSparkleUpdater startWithModel:self.model];
    self.model.inAppUpdates = self.sparkle != nil;
    if (!self.sparkle) {
        self.updater = [[VKUpdateChecker alloc] initWithModel:self.model];
        [self.updater start];
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (!self.snapshotMode) [self openSettingsWindow:nil];
    return YES;
}

#pragma mark Model <-> engine

/// Copies the settings the event tap needs to the tap thread (engine config, hotkeys, VI/EN).
- (void)applyModelToEngine {
    VKModel *m = self.model;
    viskey::EngineConfig cfg;
    cfg.input_method = [m isTelex] ? "telex" : "vni";
    cfg.modern_orthography = m.modernOrthography;
    cfg.auto_restore_english = m.autoRestoreEnglish;
    cfg.fix_autocomplete = m.fixAutocomplete;
    cfg.enable_macros = m.enableMacros;
    cfg.quick_telex = m.quickTelex;
    cfg.macros.clear();
    for (NSString *k in m.macros) {
        NSString *v = m.macros[k];
        const char *ck = k.UTF8String;
        const char *cv = v.UTF8String;
        if (ck && cv) cfg.macros[ck] = cv;
    }
    VKHotkeyBinding hotPrimary = VKBindingFromHotkey(m.primaryHotkey);
    VKHotkeyBinding hotSecondary = VKBindingFromHotkey(m.secondaryHotkey);
    VKHotkeyBinding hotMethod = VKBindingFromHotkey(m.methodHotkey);
    bool vietnamese = m.vietnameseEnabled;
    // Adapter tuning without UI: `defaults write org.viskey.inputmethod axCrossCheck -bool false`,
    // `defaults write org.viskey.inputmethod injectDelayUs -dict com.example.app 2000`.
    NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
    bool axCrossCheck = [defs objectForKey:@"axCrossCheck"] ? [defs boolForKey:@"axCrossCheck"] : true;
    NSDictionary *delays = [[defs dictionaryForKey:@"injectDelayUs"] copy];
    bool debugTrace = [defs boolForKey:@"debugTrace"];
    // Test hook (VM harness only): makes the Spotlight window list this slow.
    gDebugSlowWindowListMs = (int)[defs integerForKey:@"debugSlowWindowListMs"];
    const unsigned viSeq = gMainVIToggleSeq, methodSeq = gMainMethodToggleSeq;
    VKOnTapThread(^{
        viskey::EngineConfig next = cfg;
        if (methodSeq != gMethodToggleSeq) next.input_method = gEngine.config().input_method;  // newer hotkey press
        bool methodChanged = gEngine.config().input_method != next.input_method;
        gEngine.config() = next;
        if (methodChanged) resetEngine();
        gHotPrimary = hotPrimary;
        gHotSecondary = hotSecondary;
        gHotMethod = hotMethod;
        if (viSeq == gVIToggleSeq && vietnamese != gVietnamese) {
            resetEngine();
            gVietnamese = vietnamese;
        }
        gAXCrossCheck = axCrossCheck;
        gInjectDelayUs = delays;
        gDebugTrace = debugTrace;
        VKSetDeliveryCheck(debugTrace);
    });
}

/// Tells the tap thread which app is frontmost (resets the word), and in the same step the VI/EN
/// mode that app's rule asks for (nil = unchanged), so keys typed right after the switch already
/// use it; watches focus changes in the app.
- (void)frontAppDidChange:(NSRunningApplication *)app vietnamese:(NSNumber *)vietnamese {
    NSString *bundle = [app.bundleIdentifier copy] ?: @"";
    pid_t pid = app ? app.processIdentifier : 0;
    VKOnTapThread(^{
        VKTrace(@"[VisKey] front app -> %@ (pid %d)%@: word reset", bundle, pid,
                vietnamese ? (vietnamese.boolValue ? @", VI" : @", EN") : @"");
        resetEngineForEvent();
        gFrontBundle = bundle;
        gFrontPid = pid;
        if (vietnamese) gVietnamese = vietnamese.boolValue;
    });
    VKWatchFocusChanges(pid, bundle);
}

/// Test hook for the end-to-end harness (off unless `debugStallHook` is set): blocks the main thread
/// for the requested milliseconds, like a slow Settings window would, to show typing is unaffected.
/// Once enabled, any local process can trigger it with a distributed notification, so it only ever
/// gets enabled in throw-away test VMs (tools/macos-typing-harness); it is capped at 5 s per request
/// and can only slow VisKey's own UI, never typing.
- (void)installDebugStallHook {
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"debugStallHook"]) return;
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"org.viskey.debug.stall" object:nil queue:nil
                                                             usingBlock:^(NSNotification *n) {
        int ms = MAX(0, MIN([(NSString *)n.object intValue], 5000));
        usleep((useconds_t)ms * 1000);
    }];
}

- (void)modelDidChange:(NSNotification *)n {
    [self applyModelToEngine];
    [self syncStatusItem];
    if (self.popover.shown) [self.popoverController reload];
}

- (void)environmentDidChange:(NSNotification *)n {
    [self syncStatusItem];  // Accessibility granted / revoked -> off icon
    if (self.popover.shown) [self.popoverController reload];
}

- (void)recordMacroUse:(NSString *)key {
    [self.model recordMacroUse:key];
}

#pragma mark Event tap & permission

- (void)setupEventTap {
    if (self.eventTap) return;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) |
                       CGEventMaskBit(kCGEventFlagsChanged) |
                       CGEventMaskBit(kCGEventLeftMouseDown) |
                       CGEventMaskBit(kCGEventRightMouseDown) |
                       CGEventMaskBit(kCGEventOtherMouseDown);

    self.eventTap = CGEventTapCreate(kCGHIDEventTap,
                                     kCGHeadInsertEventTap,
                                     kCGEventTapOptionDefault,
                                     mask,
                                     VisKeyEventCallback,
                                     NULL);
    if (!self.eventTap) {
        if (!self.loggedTapFailure) {
            NSLog(@"[VisKey] Failed to create CGEventTap. Grant Accessibility permission in System Settings.");
            self.loggedTapFailure = YES;
        }
        return;
    }

    self.loggedTapFailure = NO;
    self.tapTrusted = YES;  // a tap can only be created while trusted
    self.runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, self.eventTap, 0);
    CFRunLoopSourceRef source = self.runLoopSource;
    CFMachPortRef tap = self.eventTap;
    VKOnTapThread(^{
        gTap = tap;
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopCommonModes);
        CGEventTapEnable(tap, true);
        VKSetDeliveryCheck(gDebugTrace);
        dispatch_async(dispatch_get_main_queue(), ^{
            [gController syncStatusItem];  // leave the "off" menu bar icon once the tap is enabled
        });
    });
    NSLog(@"[VisKey] Event tap installed (own thread).");
    [self syncStatusItem];
}

/// Removes the current tap. The main thread forgets it now; the tap thread (which may be inside the
/// callback) detaches the source and releases both, so a key in flight never sees a freed tap.
- (void)teardownEventTap {
    CFMachPortRef tap = self.eventTap;
    CFRunLoopSourceRef source = self.runLoopSource;
    if (!tap) return;
    self.eventTap = NULL;
    self.runLoopSource = NULL;
    VKOnTapThread(^{
        if (gTap == tap) gTap = NULL;
        VKSetDeliveryCheck(false);
        if (source) {
            CFRunLoopSourceInvalidate(source);
            CFRelease(source);
        }
        CGEventTapEnable(tap, false);
        CFMachPortInvalidate(tap);
        CFRelease(tap);
        resetEngine();
    });
    NSLog(@"[VisKey] Event tap removed.");
}

static CGEventRef VKProbeTapCallback(CGEventTapProxy, CGEventType, CGEventRef event, void *) {
    return event;
}

/// Asks the window server whether this process may still install VisKey's tap, by creating (and at once
/// dropping) a probe tap. AXIsProcessTrusted() is cached per process and can keep answering YES after
/// Accessibility is revoked (seen with `tccutil reset Accessibility`), and the old tap keeps reporting
/// enabled while the window server holds every key for it; a new tap is refused at once.
/// The probe needs the same privilege as the real tap: a filtering (kCGEventTapOptionDefault) tap.
/// A listen-only keyboard probe would also pass with Input Monitoring alone and miss the revoke.
/// Its mask is kCGEventNull, an event that is never delivered, and it sits at the tail and is never
/// added to a run loop, so it cannot delay or drop an event. Only called while a tap is installed,
/// i.e. permission was granted to this process: no permission prompt (checked in a VM).
static BOOL VKCanCreateEventTap(void) {
    CFMachPortRef probe = CGEventTapCreate(kCGHIDEventTap, kCGTailAppendEventTap, kCGEventTapOptionDefault,
                                           CGEventMaskBit(kCGEventNull), VKProbeTapCallback, NULL);
    if (!probe) return NO;
    CFMachPortInvalidate(probe);
    CFRelease(probe);
    return YES;
}

/// YES when keys actually reach VisKey: a valid tap the window server has not disabled.
- (BOOL)eventTapEnabled {
    CFMachPortRef tap = self.eventTap;
    return tap && CFMachPortIsValid(tap) && CGEventTapIsEnabled(tap);
}

/// Accessibility can be revoked and granted again while VisKey runs. A tap created before the revoke
/// is dead: while revoked the window server holds every key and click for it (nothing reaches any app),
/// and after the re-grant it still gets no keys. So it is rebuilt: dropped as soon as trust goes away
/// (which gives the user their keyboard back), created again when trust returns, and replaced if the
/// window server disabled it and it will not re-enable.
- (void)refreshEventTapTrusted:(BOOL)trusted {
    BOOL regranted = trusted && !self.tapTrusted;
    self.tapTrusted = trusted;
    if (!trusted) {
        [self teardownEventTap];
        return;
    }
    if (regranted) [self teardownEventTap];  // revoked and granted between two ticks: never reuse the old tap
    if (self.eventTap && ![self eventTapEnabled]) {
        if (CFMachPortIsValid(self.eventTap)) CGEventTapEnable(self.eventTap, true);
        if (![self eventTapEnabled]) [self teardownEventTap];
    }
    if (!self.eventTap) [self setupEventTap];
}

// The probe tap runs every 4th permission tick (6 s), and right away on app activation and wake.
static const NSUInteger kVKProbeEveryTicks = 4;

- (void)permissionTick {
    self.permissionTicks++;
    [self refreshPermissionProbing:self.permissionTicks % kVKProbeEveryTicks == 0];
}

/// App switch / wake: re-check a cached "trusted" with the probe tap now instead of at the next slow tick.
- (void)probeEventTapPermission {
    if (self.eventTap && !VKCanCreateEventTap()) [self refreshPermissionProbing:YES];
}

- (void)refreshPermissionProbing:(BOOL)probe {
    BOOL axTrusted = AXIsProcessTrusted() ? YES : NO;
    BOOL wasEnabled = [self eventTapEnabled];
    // A cached YES is double-checked while a tap is installed: a revoked tap swallows every key and
    // click system-wide, so it must go as soon as permission is gone. (Without a tap, creating one is
    // the check.)
    BOOL trusted = axTrusted;
    if (trusted && probe && self.eventTap && !VKCanCreateEventTap()) trusted = NO;
    [self refreshEventTapTrusted:trusted];
    // Effective trust: AX says yes and the window server let us install the tap. Onboarding, Settings and
    // the popover read it through the model, so they agree with the off icon and do not flap while the
    // cached AX answer and the refused tap disagree.
    BOOL effective = axTrusted && self.eventTap != NULL;
    self.model.accessibilityRefused = axTrusted && !effective;
    if (wasEnabled != [self eventTapEnabled]) [self syncStatusItem];
    NSArray<NSString *> *subs = [self.model activeTextSubstitutions];
    BOOL subsChanged = self.lastTextSubstitutions && ![subs isEqualToArray:self.lastTextSubstitutions];
    self.lastTextSubstitutions = subs;
    if (effective != self.lastTrusted || subsChanged) {
        self.lastTrusted = effective;
        [self.model notifyEnvironmentChanged];
    }
}

#pragma mark Menus & status item

- (void)setupMainMenu {
    NSMenu *main = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"VisKey" action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"VisKey"];
    NSMenuItem *prefs = [appMenu addItemWithTitle:@"Bảng điều khiển…" action:@selector(openSettingsWindow:) keyEquivalent:@","];
    prefs.target = self;
    NSMenuItem *check = [appMenu addItemWithTitle:@"Kiểm tra cập nhật…" action:@selector(checkForUpdatesMenu:) keyEquivalent:@""];
    check.target = self;
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Thoát VisKey" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [main addItem:appItem];

    NSMenuItem *editItem = [[NSMenuItem alloc] initWithTitle:@"Sửa" action:nil keyEquivalent:@""];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Sửa"];
    [edit addItemWithTitle:@"Hoàn tác" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Làm lại" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:[NSMenuItem separatorItem]];
    [edit addItemWithTitle:@"Cắt" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Sao chép" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Dán" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Chọn tất cả" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = edit;
    [main addItem:editItem];
    NSApp.mainMenu = main;
}

- (void)setupStatusBar {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = self.statusItem.button;
    // Brand menu bar glyphs (design/icons/menubar-*.svg): the icon alone carries the VI / EN / off state.
    button.imagePosition = NSImageOnly;
    button.target = self;
    button.action = @selector(statusItemClicked:);
    [button sendActionOn:(NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp)];

    self.popoverController = [[VKPopoverController alloc] initWithModel:self.model];
    self.popover = [[NSPopover alloc] init];
    self.popover.behavior = NSPopoverBehaviorTransient;
    self.popover.animates = YES;
    self.popover.contentViewController = self.popoverController;
    self.popover.delegate = self;
    [self syncStatusItem];
}

- (void)syncStatusItem {
    NSStatusBarButton *button = self.statusItem.button;
    if (!button) return;
    BOOL vi = self.model.vietnameseEnabled;
    // "Off" = keys are not reaching VisKey (no Accessibility permission, or no enabled event tap). Snapshot mode
    // never installs a tap, so it shows the VI / EN state of the model.
    BOOL off = !self.snapshotMode && (!AXIsProcessTrusted() || ![self eventTapEnabled]);
    VKStatusIconState state = off ? VKStatusIconOff : (vi ? VKStatusIconVietnamese : VKStatusIconEnglish);
    button.image = VKStatusIconImage(state);
    button.title = @"";
    button.toolTip = off ? @"VisKey — chưa nhận phím (cần quyền Trợ năng)"
                   : (vi ? @"VisKey — đang gõ Tiếng Việt" : @"VisKey — đang gõ Tiếng Anh");
}

- (void)statusItemClicked:(id)sender {
    NSEvent *event = NSApp.currentEvent;
    BOOL secondary = event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl) != 0;
    if (secondary) {
        [self.popover performClose:nil];
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@"VisKey"];
        NSMenuItem *prefs = [menu addItemWithTitle:@"Bảng điều khiển…" action:@selector(openSettingsWindow:) keyEquivalent:@","];
        prefs.target = self;
        NSMenuItem *check = [menu addItemWithTitle:@"Kiểm tra cập nhật…" action:@selector(checkForUpdatesMenu:) keyEquivalent:@""];
        check.target = self;
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItemWithTitle:@"Thoát VisKey" action:@selector(terminate:) keyEquivalent:@"q"];
        self.statusItem.menu = menu;
        [self.statusItem.button performClick:nil];
        self.statusItem.menu = nil;
        return;
    }
    if (self.popover.shown) {
        [self.popover performClose:nil];
        return;
    }
    [self.popoverController reload];
    [self.popover showRelativeToRect:self.statusItem.button.bounds ofView:self.statusItem.button preferredEdge:NSRectEdgeMinY];
    __weak VisKeyController *weakSelf = self;
    if (!self.popoverMonitor) {
        self.popoverMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent *e) {
            [weakSelf.popover performClose:nil];
        }];
    }
}

- (void)popoverDidClose:(NSNotification *)notification {
    if (self.popoverMonitor) {
        [NSEvent removeMonitor:self.popoverMonitor];
        self.popoverMonitor = nil;
    }
}

#pragma mark Windows

- (void)activateApp {
    if (@available(macOS 14.0, *)) {
        [NSApp activate];
    } else {
        [NSApp activateIgnoringOtherApps:YES];
    }
}

- (void)openSettingsWindow:(id)sender {
    [self vk_openSettingsPage:VKSettingsPageGeneral];
}

- (void)showOnboarding {
    if (!self.onboarding) {
        self.onboarding = [[VKOnboardingWindowController alloc] initWithModel:self.model snapshot:NO];
        __weak VisKeyController *weakSelf = self;
        self.onboarding.onPermissionGranted = ^{
            [weakSelf refreshPermissionProbing:YES];
        };
    }
    [self.onboarding showStep:self.model.onboardingDone ? 2 : 1];
    [self activateApp];
    [self.onboarding.window makeKeyAndOrderFront:nil];
}

#pragma mark VI / EN switching

/// Frontmost app the VI/EN choice should be remembered for (never VisKey itself).
- (NSString *)targetAppBundleId {
    NSString *front = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier;
    if (front && ![front isEqualToString:[self ownBundleId]]) return front;
    if (self.popover.shown) return self.model.currentAppBundleId;
    return nil;
}

- (void)rememberStateForCurrentApp {
    if (!self.model.smartPerAppMode) return;
    NSString *bundleId = [self targetAppBundleId];
    if (!bundleId) return;
    VKAppRule *rule = [self.model ruleForBundle:bundleId];
    if (!rule) {
        rule = [VKAppRule ruleWithBundleId:bundleId name:nil mode:VKAppModeRemember source:VKRuleSourceAuto];
        [self.model setRule:rule];
    }
    rule.lastVietnamese = @(self.model.vietnameseEnabled);
}

- (void)setVietnamese:(BOOL)vietnamese showHUD:(BOOL)showHUD {
    BOOL changed = (vietnamese != self.model.vietnameseEnabled);
    self.model.vietnameseEnabled = vietnamese;
    // Only when the tap is not already there and has no newer hotkey press: after the VI/EN hotkey
    // it switched (and reset) at once, and a late reset from here would cut into the word typed since.
    const unsigned seq = gMainVIToggleSeq;
    VKOnTapThread(^{
        if (seq == gVIToggleSeq && gVietnamese != (bool)vietnamese) {
            gVietnamese = vietnamese;
            resetEngine();
        }
    });
    [self rememberStateForCurrentApp];
    [self.model commit];
    if (showHUD && changed && self.model.showHUD && !self.snapshotMode) {
        [self.hud showVietnamese:vietnamese hint:[self.model hudHint]];
    }
}

- (void)toggleVietnameseMode:(id)sender {
    [self setVietnamese:!self.model.vietnameseEnabled showHUD:YES];
}

- (void)toggleInputMethod:(id)sender {
    [self setInputMethod:[self.model isTelex] ? @"vni" : @"telex"];
}

/// (After the Telex/VNI hotkey the tap has already switched; -applyModelToEngine resets only if it
/// differs and no newer press is pending.)
- (void)setInputMethod:(NSString *)method {
    self.model.inputMethod = method;
    [self.model commit];
}

- (void)handleActiveAppChanged:(NSNotification *)notification {
    [self probeEventTapPermission];
    NSRunningApplication *app = notification.userInfo[NSWorkspaceApplicationKey];
    NSString *bundleId = app.bundleIdentifier;
    const bool own = !bundleId || [bundleId isEqualToString:[self ownBundleId]];
    NSNumber *target = nil;
    if (!own && self.model.smartPerAppMode) {
        VKAppRule *rule = [self.model ruleForBundle:bundleId];
        if (rule) {
            target = [rule effectiveVietnamese];
        } else if (self.model.unknownAppPolicy == VKNewAppPolicyVI) {
            target = @YES;
        } else if (self.model.unknownAppPolicy == VKNewAppPolicyEN) {
            target = @NO;
        }
    }
    [self frontAppDidChange:app vietnamese:target];
    if (own) return;
    self.model.currentAppBundleId = bundleId;
    self.model.currentAppName = app.localizedName;
    [self.model notifyEnvironmentChanged];
    if (target && target.boolValue != self.model.vietnameseEnabled) {
        self.model.vietnameseEnabled = target.boolValue;
        [self.model commit];
    }
}

#pragma mark VKAppActions

- (void)vk_setVietnamese:(BOOL)vietnamese {
    if (self.snapshotMode) return;
    [self setVietnamese:vietnamese showHUD:YES];
}

- (void)vk_openSettingsPage:(VKSettingsPage)page {
    if (self.snapshotMode) return;
    [self.popover performClose:nil];
    if (!self.settings) {
        self.settings = [[VKSettingsWindowController alloc] initWithModel:self.model snapshot:NO];
    }
    [self.settings showPage:page];
    [self activateApp];
    [self.settings.window makeKeyAndOrderFront:nil];
}

- (void)vk_setLaunchAtLogin:(BOOL)on {
    if (self.snapshotMode) return;
    self.model.launchAtLogin = on;
    NSString *agentsDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"];
    NSString *plistPath = [agentsDir stringByAppendingPathComponent:@"org.viskey.inputmethod.plist"];
    NSFileManager *fm = [NSFileManager defaultManager];

    if (on) {
        [fm createDirectoryAtPath:agentsDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *execPath = [[NSBundle mainBundle] executablePath] ?: @"/Applications/VisKey.app/Contents/MacOS/VisKey";
        NSDictionary *plist = @{
            @"Label": @"org.viskey.inputmethod",
            @"ProgramArguments": @[execPath],
            @"RunAtLoad": @YES,
            @"KeepAlive": @NO
        };
        [plist writeToFile:plistPath atomically:YES];
    } else {
        [fm removeItemAtPath:plistPath error:nil];
    }
    [self.model commit];
}

- (void)vk_setRuleForCurrentApp:(VKAppMode)mode {
    if (self.snapshotMode) return;
    NSString *bundleId = self.model.currentAppBundleId;
    if (!bundleId.length) return;
    VKAppRule *rule = [self.model ruleForBundle:bundleId];
    if (!rule) {
        rule = [VKAppRule ruleWithBundleId:bundleId name:nil mode:mode source:VKRuleSourceUser];
        [self.model setRule:rule];
    }
    rule.mode = mode;
    rule.source = VKRuleSourceUser;
    if (mode == VKAppModeVI || mode == VKAppModeEN) {
        [self setVietnamese:(mode == VKAppModeVI) showHUD:YES];
    } else {
        [self.model commit];
    }
}

- (void)vk_requestAccessibility {
    if (self.snapshotMode) return;
    NSDictionary *options = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)vk_openTextInputSettings {
    if (self.snapshotMode) return;
    // macOS 13+: Keyboard settings (Text Input → Edit… holds autocorrect & co.); older: Keyboard → Text.
    NSString *u = @"x-apple.systempreferences:com.apple.preference.keyboard?Text";
    if (@available(macOS 13.0, *)) u = @"x-apple.systempreferences:com.apple.Keyboard-Settings.extension";
    NSURL *url = [NSURL URLWithString:u];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)vk_hotkeyRecordingChanged:(BOOL)recording {
    gHotkeyRecording = recording;
    VKOnTapThread(^{ resetEngine(); });
}

- (void)vk_closePopover {
    [self.popover performClose:nil];
}

- (void)vk_quit {
    if (self.snapshotMode) return;
    [NSApp terminate:nil];
}

- (void)vk_checkForUpdates {
    if (self.snapshotMode) return;
    if (self.sparkle) {
        [self.popover performClose:nil];
        [self.sparkle checkForUpdates];
        return;
    }
    [self.updater checkNow];
}

/// "Kiểm tra cập nhật…" in the app menu and the status item's right-click menu.
- (void)checkForUpdatesMenu:(id)sender {
    if (self.snapshotMode) return;
    // Without Sparkle the result is shown on the About page, so open it.
    if (!self.sparkle) [self vk_openSettingsPage:VKSettingsPageAbout];
    [self vk_checkForUpdates];
}

- (void)vk_openUpdateDownload {
    if (self.snapshotMode) return;
    if (self.sparkle) {
        // Shows the update Sparkle found in the background: one click to download, verify and install.
        [self.popover performClose:nil];
        [self.sparkle checkForUpdates];
        if (self.model.updateNoticePending) {
            self.model.updateNoticePending = NO;
            [self.model notifyUpdateStateChanged];
        }
        return;
    }
    NSString *u = self.model.availableUpdateURL;
    if (!u.length) u = [VKRepoURL stringByAppendingString:@"/releases"];
    NSURL *url = [NSURL URLWithString:u];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
    [self.popover performClose:nil];
    if (self.model.updateNoticePending) {
        self.model.updateNoticePending = NO;
        [self.model notifyUpdateStateChanged];
    }
}

#pragma mark Snapshot mode

- (NSWindow *)hostWindowForView:(NSView *)view {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:view.bounds
                                              styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.releasedWhenClosed = NO;
    w.opaque = NO;
    w.backgroundColor = [NSColor clearColor];
    w.contentView = view;
    return w;
}

- (BOOL)renderView:(NSView *)view window:(NSWindow *)window appearance:(NSAppearance *)appearance path:(NSString *)path {
    window.appearance = appearance;
    window.alphaValue = 0.0;            // on screen for layout (tables load rows) but invisible
    window.ignoresMouseEvents = YES;
    [window orderFrontRegardless];
    [window.contentView layoutSubtreeIfNeeded];
    [window displayIfNeeded];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];

    __block BOOL ok = NO;
    [appearance performAsCurrentDrawingAppearance:^{
        NSRect r = view.bounds;
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:r];
        if (!rep || rep.pixelsWide < (NSInteger)(r.size.width * 2.0)) {
            // Force 2x even on a 1x screen (CI runners).
            rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                          pixelsWide:(NSInteger)(r.size.width * 2.0)
                                                          pixelsHigh:(NSInteger)(r.size.height * 2.0)
                                                       bitsPerSample:8
                                                     samplesPerPixel:4
                                                            hasAlpha:YES
                                                            isPlanar:NO
                                                      colorSpaceName:NSDeviceRGBColorSpace
                                                         bytesPerRow:0
                                                        bitsPerPixel:0];
            rep.size = r.size;
        }
        if (!rep) return;
        [view cacheDisplayInRect:r toBitmapImageRep:rep];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        ok = png && [png writeToFile:path atomically:YES];
    }];
    [window orderOut:nil];
    return ok;
}

/// Demo "new version found" state for the update snapshots (in memory only, nothing is fetched).
- (void)setDemoUpdate:(BOOL)on model:(VKModel *)m {
    NSString *current = [m versionString];
    if (on) {
        m.availableUpdateVersion = @"1.1.0";
        m.availableUpdateURL = [VKRepoURL stringByAppendingString:@"/releases"];
        m.updateNoticePending = YES;
        m.lastUpdateResult = [VKUpdateResult resultWithStatus:VKUpdateStatusAvailable currentVersion:current
                                                latestVersion:@"1.1.0" releaseURL:m.availableUpdateURL httpCode:200];
    } else {
        m.availableUpdateVersion = nil;
        m.availableUpdateURL = nil;
        m.updateNoticePending = NO;
        m.lastUpdateResult = [VKUpdateResult resultWithStatus:VKUpdateStatusUpToDate currentVersion:current
                                                latestVersion:nil releaseURL:nil httpCode:200];
    }
}

/// The three status item images (VI, EN, off) as the menu bar draws template images: black at 85 % on a
/// light bar, white on a dark bar. Rendered at 2x.
- (BOOL)writeMenuBarStripDark:(BOOL)dark path:(NSString *)path {
    const CGFloat W = 132, H = 24, scale = 2.0;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)(W * scale)
                                                                    pixelsHigh:(NSInteger)(H * scale)
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) return NO;
    rep.size = NSMakeSize(W, H);
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    [(dark ? VKHex(0x1E1F22) : VKHex(0xF2F2F4)) setFill];
    NSRectFill(NSMakeRect(0, 0, W, H));
    NSColor *ink = dark ? [NSColor whiteColor] : VKHexA(0x000000, 0.85);
    const VKStatusIconState states[3] = {VKStatusIconVietnamese, VKStatusIconEnglish, VKStatusIconOff};
    for (int i = 0; i < 3; i++) {
        NSImage *img = VKStatusIconImage(states[i]);
        NSRect dst = NSMakeRect(15 + i * 40, (H - 18) / 2.0, 18, 18);
        NSImage *tinted = [NSImage imageWithSize:dst.size flipped:NO drawingHandler:^BOOL(NSRect b) {
            [img drawInRect:b];
            [ink set];
            NSRectFillUsingOperation(b, NSCompositingOperationSourceAtop);
            return YES;
        }];
        [tinted drawInRect:dst];
    }
    [ctx flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png && [png writeToFile:path atomically:YES];
}

- (void)runSnapshotsInto:(NSString *)dir {
    NSString *outDir = [dir stringByStandardizingPath];
    NSError *err = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:&err]) {
        fprintf(stderr, "VisKey: cannot create %s: %s\n", outDir.UTF8String, err.localizedDescription.UTF8String ?: "?");
        fflush(stderr);
        exit(1);
    }

    // In-memory model only: defaults + demo data, never the real NSUserDefaults domain.
    VKModel *m = [[VKModel alloc] initPersistent:NO defaultMacros:[self engineDefaultMacros]];
    [m loadDemoData];
    m.actions = self;
    [VKModel setShared:m];
    self.model = m;

    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSMutableArray<NSString *> *written = [NSMutableArray array];
    NSInteger failures = 0;

    struct Shot { VKSettingsPage page; BOOL dark; BOOL update; const char *name; };
    const Shot shots[] = {
        {VKSettingsPageGeneral, NO, NO, "macos-general-light.png"},
        {VKSettingsPageGeneral, YES, NO, "macos-general-dark.png"},
        {VKSettingsPageMacros, YES, NO, "macos-macros-dark.png"},
        {VKSettingsPageApps, NO, NO, "macos-perapp-light.png"},
        {VKSettingsPageShortcuts, NO, NO, "macos-shortcuts-light.png"},
        {VKSettingsPagePrivacy, NO, NO, "macos-privacy-light.png"},
        {VKSettingsPageAbout, NO, NO, "macos-about-light.png"},
        {VKSettingsPageAbout, NO, YES, "macos-about-update-light.png"},
    };
    for (const Shot &s : shots) {
        @autoreleasepool {
            [self setDemoUpdate:s.update model:m];
            // A fresh window per shot so every view resolves colors for its own appearance.
            VKSettingsWindowController *wc = [[VKSettingsWindowController alloc] initWithModel:m snapshot:YES];
            NSAppearance *app = s.dark ? dark : light;
            wc.window.appearance = app;
            [wc showPage:s.page];
            NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithUTF8String:s.name]];
            if ([self renderView:wc.window.contentView window:wc.window appearance:app path:path]) [written addObject:path];
            else failures++;
            [wc close];
        }
    }

    for (int variant = 0; variant < 2; variant++) {
        @autoreleasepool {
            [self setDemoUpdate:(variant == 1) model:m];
            VKPopoverController *pc = [[VKPopoverController alloc] initWithModel:m];
            NSView *pv = pc.view;
            [pc reload];
            NSWindow *w = [self hostWindowForView:pv];
            NSString *path = [outDir stringByAppendingPathComponent:
                                         (variant == 1 ? @"macos-popover-update-light.png" : @"macos-popover-light.png")];
            if ([self renderView:pv window:w appearance:light path:path]) [written addObject:path];
            else failures++;
            [w close];
        }
    }
    [self setDemoUpdate:NO model:m];

    @autoreleasepool {
        NSView *hv = [VKHUDController hudViewVietnamese:YES hint:[m hudHint]];
        NSWindow *w = [self hostWindowForView:hv];
        NSString *path = [outDir stringByAppendingPathComponent:@"macos-hud-dark.png"];
        if ([self renderView:hv window:w appearance:dark path:path]) [written addObject:path];
        else failures++;
        [w close];
    }

    for (int dark = 0; dark < 2; dark++) {
        NSString *path = [outDir stringByAppendingPathComponent:
                                     dark ? @"macos-menubar-dark.png" : @"macos-menubar-light.png"];
        if ([self writeMenuBarStripDark:dark path:path]) [written addObject:path];
        else failures++;
    }

    @autoreleasepool {
        VKOnboardingWindowController *oc = [[VKOnboardingWindowController alloc] initWithModel:m snapshot:YES];
        oc.window.appearance = light;
        [oc showStep:2];
        NSString *path = [outDir stringByAppendingPathComponent:@"macos-onboarding-light.png"];
        if ([self renderView:oc.window.contentView window:oc.window appearance:light path:path]) [written addObject:path];
        else failures++;
        [oc close];
    }

    for (NSString *p in written) printf("%s\n", p.UTF8String);
    fflush(stdout);
    if (failures > 0) {
        fprintf(stderr, "VisKey: %ld snapshot(s) failed\n", (long)failures);
        fflush(stderr);
    }
    exit(failures > 0 ? 1 : 0);
}

@end

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        NSString *snapshotDir = nil;
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--ui-snapshot") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "usage: VisKey --ui-snapshot <outdir>\n");
                    return 2;
                }
                snapshotDir = [NSString stringWithUTF8String:argv[i + 1]];
                break;
            }
        }
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        VisKeyController *delegate = [[VisKeyController alloc] init];
        delegate.snapshotDir = snapshotDir;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
