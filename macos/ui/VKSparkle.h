// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VKSparkle.h — in-app updates with Sparkle 2 (download, EdDSA check, replace, relaunch).
// Sparkle.framework is embedded in Contents/Frameworks by scripts/build_macos_installer.sh and loaded
// at run time (not linked), so the app still starts when it is missing or cannot load (macOS 11:
// Sparkle 2.10 needs macOS 12). In that case VKUpdateChecker (VKUpdate.h) stays the update check.
// Feed, public key and check interval: macos/Info.plist (SUFeedURL, SUPublicEDKey, ...).

#import <Cocoa/Cocoa.h>

@class VKModel;

NS_ASSUME_NONNULL_BEGIN

@interface VKSparkleUpdater : NSObject
/// Loads Sparkle and starts the updater, or returns nil (no framework, macOS < 12, load error, or
/// no SUFeedURL / SUPublicEDKey in Info.plist). The reason is logged.
+ (nullable instancetype)startWithModel:(VKModel *)model;
/// "Kiểm tra cập nhật…": user-initiated check with Sparkle's window. Also brings an update that was
/// found in the background (and only announced in the popover / sidebar) to the front.
- (void)checkForUpdates;
@end

NS_ASSUME_NONNULL_END
