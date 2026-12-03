// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VKPopover.h — menu-bar popover content (design 02, top).

#import <Cocoa/Cocoa.h>
#import "VKModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface VKPopoverController : NSViewController
- (instancetype)initWithModel:(VKModel *)model;
- (void)reload;
@end

NS_ASSUME_NONNULL_END
