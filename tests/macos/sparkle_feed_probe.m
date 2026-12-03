// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// sparkle_feed_probe.m — tiny host app for tests/test_sparkle_feed.sh.
// Runs one Sparkle "probe" check (no UI, nothing downloaded) against the SUFeedURL in its own
// Info.plist and prints one line: FOUND <shortVersion> <build> | NOTFOUND | ABORT <code> <reason>.
#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>

@interface Probe : NSObject <NSApplicationDelegate, SPUUpdaterDelegate, SPUUserDriver>
@property (nonatomic, strong) SPUUpdater *updater;
@property (nonatomic) BOOL done;
@end

@implementation Probe
- (void)finish:(NSString *)line {
    if (self.done) return;
    self.done = YES;
    printf("%s\n", line.UTF8String);
    fflush(stdout);
    exit(0);
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.updater = [[SPUUpdater alloc] initWithHostBundle:[NSBundle mainBundle] applicationBundle:[NSBundle mainBundle]
                                               userDriver:self delegate:self];
    NSError *error = nil;
    if (![self.updater startUpdater:&error]) {
        [self finish:[NSString stringWithFormat:@"ABORT start %@", error.localizedDescription]];
    }
    [self.updater checkForUpdateInformation];
    [NSTimer scheduledTimerWithTimeInterval:30 repeats:NO block:^(NSTimer *t) { [self finish:@"ABORT timeout"]; }];
}
- (NSSet<NSString *> *)allowedChannelsForUpdater:(SPUUpdater *)updater { return [NSSet setWithObject:@"beta"]; }
- (BOOL)updaterShouldPromptForPermissionToCheckForUpdates:(SPUUpdater *)updater { return NO; }
- (void)updater:(SPUUpdater *)updater didFindValidUpdate:(SUAppcastItem *)item {
    [self finish:[NSString stringWithFormat:@"FOUND %@ %@", item.displayVersionString, item.versionString]];
}
- (void)updaterDidNotFindUpdate:(SPUUpdater *)updater error:(NSError *)error {
    [self finish:[NSString stringWithFormat:@"NOTFOUND %ld", (long)error.code]];
}
- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error {
    NSString *reason = [error.userInfo[NSUnderlyingErrorKey] localizedDescription] ?: error.localizedDescription;
    [self finish:[NSString stringWithFormat:@"ABORT %ld %@", (long)error.code, reason]];
}
- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    if (error) [self finish:[NSString stringWithFormat:@"ABORT %ld %@", (long)error.code, error.localizedDescription]];
}
// SPUUserDriver: a probe check shows nothing; these are never expected to be called.
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)r reply:(void (^)(SUUpdatePermissionResponse *))reply {}
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))c {}
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)i state:(SPUUserUpdateState *)s reply:(void (^)(SPUUserUpdateChoice))reply { reply(SPUUserUpdateChoiceDismiss); }
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)d {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)e {}
- (void)showUpdateNotFoundWithError:(NSError *)e acknowledgement:(void (^)(void))ack { ack(); }
- (void)showUpdaterError:(NSError *)e acknowledgement:(void (^)(void))ack { ack(); }
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))c {}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)l {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)l {}
- (void)showDownloadDidStartExtractingUpdate {}
- (void)showExtractionReceivedProgress:(double)p {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply { reply(SPUUserUpdateChoiceDismiss); }
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)t retryTerminatingApplication:(void (^)(void))r {}
- (void)showUpdateInstalledAndRelaunched:(BOOL)r acknowledgement:(void (^)(void))ack { ack(); }
- (void)dismissUpdateInstallation {}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyProhibited;
        Probe *p = [[Probe alloc] init];
        app.delegate = p;
        [app run];
    }
    return 0;
}
