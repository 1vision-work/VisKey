// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VKSparkle.mm — see VKSparkle.h.

#import "VKSparkle.h"
#import "VKModel.h"
#import "VKUpdate.h"

#if __has_include(<Sparkle/Sparkle.h>)
#import <Sparkle/Sparkle.h>
#define VK_HAVE_SPARKLE_HEADERS 1
#else
#define VK_HAVE_SPARKLE_HEADERS 0
#endif

#if VK_HAVE_SPARKLE_HEADERS

/// Defaults key: also offer beta releases (sparkle:channel "beta") while running a stable version.
/// Pre-release builds (version with "-", e.g. 1.1.0-beta.6) always follow the beta channel.
static NSString *const kVKBetaChannelKey = @"VKUpdateBetaChannel";

@interface VKSparkleUpdater () <SPUUpdaterDelegate, SPUStandardUserDriverDelegate>
@property (nonatomic, weak) VKModel *model;
// Created through NSClassFromString: the class symbols are never linked, Sparkle is loaded at run time.
@property (nonatomic, strong) SPUStandardUpdaterController *controller;
@end

@implementation VKSparkleUpdater

+ (nullable instancetype)startWithModel:(VKModel *)model {
    if (@available(macOS 12.0, *)) {
    } else {
        NSLog(@"[VisKey] Sparkle needs macOS 12+: using the release-page update check");
        return nil;
    }
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    NSString *feed = info[@"SUFeedURL"], *key = info[@"SUPublicEDKey"];
    if (![feed isKindOfClass:[NSString class]] || !feed.length || ![key isKindOfClass:[NSString class]] || !key.length) {
        NSLog(@"[VisKey] No SUFeedURL/SUPublicEDKey in Info.plist: Sparkle disabled");
        return nil;
    }
    NSString *path = [[NSBundle mainBundle].privateFrameworksPath stringByAppendingPathComponent:@"Sparkle.framework"];
    NSBundle *fw = [NSBundle bundleWithPath:path];
    NSError *error = nil;
    if (!fw || ![fw loadAndReturnError:&error]) {
        NSLog(@"[VisKey] Sparkle.framework not loaded (%@): using the release-page update check",
              error.localizedDescription ?: path);
        return nil;
    }
    Class cls = NSClassFromString(@"SPUStandardUpdaterController");
    if (!cls) {
        NSLog(@"[VisKey] SPUStandardUpdaterController missing: using the release-page update check");
        return nil;
    }
    VKSparkleUpdater *u = [[VKSparkleUpdater alloc] init];
    u.model = model;
    u.controller = [[cls alloc] initWithStartingUpdater:NO updaterDelegate:u userDriverDelegate:u];
    SPUUpdater *updater = u.controller.updater;
    if (![updater startUpdater:&error]) {
        NSLog(@"[VisKey] Sparkle failed to start: %@", error.localizedDescription);
        return nil;
    }
    // The "Tự động kiểm tra cập nhật" switch drives Sparkle's scheduled check (24 h, SUScheduledCheckInterval).
    updater.automaticallyChecksForUpdates = model.autoUpdateCheck;
    [[NSNotificationCenter defaultCenter] addObserver:u selector:@selector(modelChanged:)
                                                 name:VKModelDidChangeNotification object:model];
    return u;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)modelChanged:(NSNotification *)n {
    SPUUpdater *updater = self.controller.updater;
    BOOL on = self.model.autoUpdateCheck;
    if (updater.automaticallyChecksForUpdates != on) updater.automaticallyChecksForUpdates = on;
}

- (void)checkForUpdates {
    [self.controller checkForUpdates:nil];
}

/// A completed check (feed loaded and verified): "Lần kiểm tra cuối" + the About page status.
- (void)recordCheckWithResult:(VKUpdateResult *)result {
    VKModel *m = self.model;
    if (!m) return;
    NSDate *last = self.controller.updater.lastUpdateCheckDate;
    m.lastUpdateCheck = last ? last.timeIntervalSince1970 : [NSDate date].timeIntervalSince1970;
    m.lastUpdateResult = result;
    [m saveUpdateState];
    [m notifyUpdateStateChanged];
}

#pragma mark SPUUpdaterDelegate

- (NSSet<NSString *> *)allowedChannelsForUpdater:(SPUUpdater *)updater {
    NSString *current = [self.model versionString] ?: @"";
    BOOL beta = [current containsString:@"-"] || [[NSUserDefaults standardUserDefaults] boolForKey:kVKBetaChannelKey];
    return beta ? [NSSet setWithObject:@"beta"] : [NSSet set];
}

- (void)updater:(SPUUpdater *)updater didFindValidUpdate:(SUAppcastItem *)item {
    VKModel *m = self.model;
    NSString *v = item.displayVersionString ?: item.versionString;
    m.availableUpdateVersion = v;
    m.availableUpdateURL = item.fullReleaseNotesURL.absoluteString ?: [VKRepoURL stringByAppendingString:@"/releases"];
    [self recordCheckWithResult:[VKUpdateResult resultWithStatus:VKUpdateStatusAvailable currentVersion:[m versionString]
                                                   latestVersion:v releaseURL:m.availableUpdateURL httpCode:200]];
}

- (void)updaterDidNotFindUpdate:(SPUUpdater *)updater error:(NSError *)error {
    VKModel *m = self.model;
    m.availableUpdateVersion = nil;
    m.availableUpdateURL = nil;
    m.updateNoticePending = NO;
    [self recordCheckWithResult:[VKUpdateResult resultWithStatus:VKUpdateStatusUpToDate currentVersion:[m versionString]
                                                   latestVersion:nil releaseURL:nil httpCode:200]];
}

- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error {
    NSLog(@"[VisKey] Sparkle update aborted: %@", error.localizedDescription);
    // The feed could not be loaded or verified (network, or an unsigned/tampered appcast): show the
    // error on the About page but keep the last successful check time. Other aborts (download
    // cancelled, translocated app, ...) are shown by Sparkle itself and change nothing here.
    // Codes from <Sparkle/SUErrors.h>: SUAppcastParseError 1000, SUAppcastError 1002.
    BOOL feedFailed = [error.domain isEqualToString:@"SUSparkleErrorDomain"] && (error.code == 1000 || error.code == 1002);
    VKModel *m = self.model;
    if (!m || !feedFailed) return;
    m.lastUpdateResult = [VKUpdateResult resultWithStatus:VKUpdateStatusNetworkError currentVersion:[m versionString]
                                            latestVersion:nil releaseURL:nil httpCode:0];
    [m notifyUpdateStateChanged];
}

#pragma mark SPUStandardUserDriverDelegate (gentle reminders: VisKey is a menu bar app)

- (BOOL)supportsGentleScheduledUpdateReminders {
    return YES;
}

- (BOOL)standardUserDriverShouldHandleShowingScheduledUpdate:(SUAppcastItem *)update andInImmediateFocus:(BOOL)immediateFocus {
    // Right after launch Sparkle may show its window; otherwise a background check never pops a window
    // over the user's work: the popover line + sidebar dot announce it (once per version).
    return immediateFocus;
}

- (void)standardUserDriverWillHandleShowingUpdate:(BOOL)handleShowingUpdate forUpdate:(SUAppcastItem *)update
                                            state:(SPUUserUpdateState *)state {
    if (handleShowingUpdate || state.userInitiated) return;
    VKModel *m = self.model;
    NSString *v = update.displayVersionString ?: update.versionString;
    m.availableUpdateVersion = v;
    if (![v isEqualToString:m.lastNotifiedVersion ?: @""]) {
        m.updateNoticePending = YES;
        m.lastNotifiedVersion = v;
    }
    [m saveUpdateState];
    [m notifyUpdateStateChanged];
}

- (void)standardUserDriverDidReceiveUserAttentionForUpdate:(SUAppcastItem *)update {
    VKModel *m = self.model;
    if (m.updateNoticePending) {
        m.updateNoticePending = NO;
        [m notifyUpdateStateChanged];
    }
}

- (void)standardUserDriverWillFinishUpdateSession {
    VKModel *m = self.model;
    if (m.updateNoticePending) {
        m.updateNoticePending = NO;
        [m notifyUpdateStateChanged];
    }
}

@end

#else  // !VK_HAVE_SPARKLE_HEADERS: built without scripts/fetch_sparkle.sh (e.g. a plain CMake build).

@implementation VKSparkleUpdater
+ (nullable instancetype)startWithModel:(VKModel *)model {
    NSLog(@"[VisKey] Built without Sparkle: using the release-page update check");
    return nil;
}
- (void)checkForUpdates {
}
@end

#endif
