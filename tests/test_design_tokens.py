#!/usr/bin/env python3
# Checks design/tokens.json: valid JSON, colors are #RRGGBB, and the UI v2 "layout" section is complete.
# Standard library only. Run: python3 tests/test_design_tokens.py  (exit code 1 on failure)
# MIT License, 1VISION.

import json
import os
import re
import sys

TOKENS_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "design", "tokens.json")
HEX_COLOR = re.compile(r"^#[0-9A-Fa-f]{6}$")

# Non-color metadata keys allowed inside color groups.
COLOR_META_KEYS = {"label", "notes", "use", "contrast"}

REQUIRED_LAYOUT = {
    "radius": ["window", "card", "option-card", "control", "chip", "keycap", "popover", "hud", "tray-flyout"],
    "spacing": ["xs", "sm", "md", "lg", "xl", "xxl", "xxxl", "page-padding", "card-padding", "section-gap"],
    "control-height": ["button", "text-field", "search-field", "segmented", "keycap", "sidebar-item",
                       "row", "row-with-subtitle", "table-row", "toggle-width", "toggle-height"],
    "typography": ["page-title", "section-label", "row-title", "row-subtitle", "body", "caption", "mono", "button"],
    "window": ["settings", "onboarding", "menubar-popover", "hud", "tray-flyout"],
    "platform": ["macos", "windows", "linux"],
}
REQUIRED_PLATFORM = {
    "macos": ["sidebar-width"],
    "windows": ["nav-width"],
    "linux": ["clamp-width"],
}

# VKTheme (macos/ui/VKUIKit.mm) colors that must equal a tokens.json role, light and dark.
# Not listed on purpose: VKTheme.surface (dark #16181C, an inset well inside a group-bg card, where the token's
# #1F2226 would vanish) and helper tints that have no token (sidebarBg, hoverBg, warningTint, ...).
MACOS_THEME_ROLES = {
    "windowBg": "window-bg", "groupBg": "group-bg", "separator": "separator", "text": "text",
    "textSecondary": "text-secondary", "primary": "primary", "primaryFill": "primary-fill",
    "primaryTint": "primary-tint", "sidebarSelected": "sidebar-selected", "accentText": "accent-text",
    "accentGraphic": "accent-graphic", "accentTint": "accent-tint", "warning": "warning", "error": "error", "controlBg": "control-bg",
    "controlBorder": "control-border", "toggleOff": "toggle-off",
}
VKUIKIT_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "macos", "ui", "VKUIKit.mm")
# Contrast keys: background role in tokens, or "on-primary" (white text on the role itself).
CONTRAST_BACKGROUNDS = {"bg": ("semantic", "bg"), "surface": ("semantic", "surface"),
                        "accent-tint": ("ui", "accent-tint")}
AA_TEXT = 4.5

failures = []


def check(cond, msg):
    if not cond:
        failures.append(msg)


def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def check_color_group(path, group):
    """Every value in a color group that is not metadata must be #RRGGBB."""
    for key, value in group.items():
        if key in COLOR_META_KEYS:
            continue
        check(isinstance(value, str) and HEX_COLOR.match(value) is not None,
              "%s.%s: not a #RRGGBB color: %r" % (path, key, value))


def walk_hash_strings(path, node):
    """Any string anywhere that starts with '#' must be a #RRGGBB color."""
    if isinstance(node, dict):
        for k, v in node.items():
            walk_hash_strings("%s.%s" % (path, k), v)
    elif isinstance(node, list):
        for i, v in enumerate(node):
            walk_hash_strings("%s[%d]" % (path, i), v)
    elif isinstance(node, str) and node.startswith("#"):
        check(HEX_COLOR.match(node) is not None, "%s: malformed color %r" % (path, node))


def luminance(hex_color):
    c = [int(hex_color[i:i + 2], 16) / 255.0 for i in (1, 3, 5)]
    c = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def contrast(a, b):
    la, lb = luminance(a), luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def check_contrast(tokens):
    """Documented contrast numbers (issue #6) must match the colors, and text roles must pass WCAG AA."""
    for section in ("semantic", "ui"):
        for name, role in tokens.get(section, {}).items():
            spec = role.get("contrast")
            if spec is None:
                continue
            path = "%s.%s.contrast" % (section, name)
            check(isinstance(spec, dict) and spec, "%s must be an object {background: \"light / dark\"}" % path)
            for bg_key, text in (spec.items() if isinstance(spec, dict) else []):
                m = re.match(r"^(\d+\.\d\d) / (\d+\.\d\d)$", text if isinstance(text, str) else "")
                check(m is not None, "%s.%s: expected \"x.xx / y.yy\", got %r" % (path, bg_key, text))
                if not m:
                    continue
                for i, mode in enumerate(("light", "dark")):
                    if bg_key == "on-primary":
                        fg, bg = tokens["semantic"]["on-primary"][mode], role[mode]
                    else:
                        check(bg_key in CONTRAST_BACKGROUNDS, "%s: unknown background %r" % (path, bg_key))
                        if bg_key not in CONTRAST_BACKGROUNDS:
                            break
                        sec, bg_name = CONTRAST_BACKGROUNDS[bg_key]
                        fg, bg = role[mode], tokens[sec][bg_name][mode]
                    actual = contrast(fg, bg)
                    documented = float(m.group(i + 1))
                    check(abs(actual - documented) <= 0.006,
                          "%s.%s %s: documented %.2f, computed %.2f" % (path, bg_key, mode, documented, actual))
                    check(actual >= AA_TEXT, "%s.%s %s: %.2f is below WCAG AA %.1f" % (path, bg_key, mode, actual, AA_TEXT))


def check_macos_theme(tokens):
    try:
        src = open(VKUIKIT_PATH, encoding="utf-8").read()
    except OSError as e:
        failures.append("cannot read %s: %s" % (VKUIKIT_PATH, e))
        return
    defined = {m.group(1): ("#" + m.group(2).upper(), "#" + m.group(3).upper())
               for m in re.finditer(r"VK_COLOR\((\w+),\s*0x([0-9A-Fa-f]{6}),\s*0x([0-9A-Fa-f]{6})\)", src)}
    roles = dict(tokens.get("semantic", {}), **tokens.get("ui", {}))
    for theme_name, role_name in MACOS_THEME_ROLES.items():
        check(theme_name in defined, "VKUIKit.mm: VKTheme.%s not found" % theme_name)
        role = roles.get(role_name)
        check(role is not None, "tokens: role %s missing" % role_name)
        if theme_name in defined and role is not None:
            want = (role["light"].upper(), role["dark"].upper())
            check(defined[theme_name] == want, "VKTheme.%s is %s / %s, tokens %s is %s / %s"
                  % ((theme_name,) + defined[theme_name] + (role_name,) + want))


def main():
    try:
        with open(TOKENS_PATH, encoding="utf-8") as f:
            tokens = json.load(f)
    except (OSError, ValueError) as e:
        print("FAIL: cannot load %s: %s" % (TOKENS_PATH, e))
        return 1

    check(isinstance(tokens, dict), "top level must be an object")
    check(isinstance(tokens.get("_note"), str) and tokens["_note"], "_note must be a non-empty string")
    check(is_number(tokens.get("version")) and tokens["version"] >= 2, "version must be a number >= 2")

    # Colors
    for name, scale in tokens.get("scales", {}).items():
        check(isinstance(scale, dict), "scales.%s must be an object" % name)
        if isinstance(scale, dict):
            check_color_group("scales." + name, scale)
    for section in ("semantic", "ui"):
        roles = tokens.get(section)
        check(isinstance(roles, dict) and roles, "%s section missing" % section)
        for name, role in (roles or {}).items():
            check("light" in role and "dark" in role, "%s.%s needs light and dark" % (section, name))
            check_color_group("%s.%s" % (section, name), role)
    walk_hash_strings("tokens", tokens)

    # Every colorset name refers to a defined semantic/ui role.
    roles = set(tokens.get("semantic", {})) | set(tokens.get("ui", {}))
    for name in tokens.get("colorsets", []):
        check(name in roles, "colorsets: %r is not defined in semantic or ui" % name)

    check_contrast(tokens)
    check_macos_theme(tokens)

    # Layout
    layout = tokens.get("layout")
    check(isinstance(layout, dict), "layout section missing")
    layout = layout if isinstance(layout, dict) else {}
    for section, keys in REQUIRED_LAYOUT.items():
        group = layout.get(section)
        check(isinstance(group, dict), "layout.%s missing" % section)
        for key in keys:
            check(isinstance(group, dict) and key in group, "layout.%s.%s missing" % (section, key))
    for section in ("radius", "spacing", "control-height"):
        for key, value in (layout.get(section) or {}).items():
            check(is_number(value) and value >= 0, "layout.%s.%s must be a non-negative number" % (section, key))
    for key, value in (layout.get("typography") or {}).items():
        if key == "font-family":
            continue
        check(isinstance(value, dict) and is_number(value.get("size")) and is_number(value.get("weight")),
              "layout.typography.%s needs numeric size and weight" % key)
        if isinstance(value, dict) and is_number(value.get("weight")):
            check(100 <= value["weight"] <= 900, "layout.typography.%s weight out of range" % key)
    settings = (layout.get("window") or {}).get("settings") or {}
    check(is_number(settings.get("width")) and is_number(settings.get("height")),
          "layout.window.settings needs width and height")
    for plat, keys in REQUIRED_PLATFORM.items():
        p = (layout.get("platform") or {}).get(plat) or {}
        for key in keys:
            check(is_number(p.get(key)), "layout.platform.%s.%s must be a number" % (plat, key))

    if failures:
        for msg in failures:
            print("FAIL:", msg)
        print("%d failure(s)" % len(failures))
        return 1
    print("design/tokens.json OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
