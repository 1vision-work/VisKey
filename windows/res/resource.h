// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
// VisKey for Windows - resource IDs. Shared by VisKey.rc and VisKeyWin.cpp.
#pragma once

// Lowest icon ID: Explorer uses it as the application icon.
#define IDI_APP 1

// Notification area icons, built from design/icons/menubar-*.svg by scripts/gen-brand-assets.sh.
// Order matters: IDI_TRAY_VI_LIGHT + state * 2 + theme, state 0 VI / 1 EN / 2 off, theme 0 light / 1 dark taskbar.
#define IDI_TRAY_VI_LIGHT  101
#define IDI_TRAY_VI_DARK   102
#define IDI_TRAY_EN_LIGHT  103
#define IDI_TRAY_EN_DARK   104
#define IDI_TRAY_OFF_LIGHT 105
#define IDI_TRAY_OFF_DARK  106
