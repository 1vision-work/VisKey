# VisKey brand assets

Everything here and every raster icon in the repo is generated from `design/icons/*.svg` by
[`scripts/gen-brand-assets.sh`](../../scripts/gen-brand-assets.sh). Do not edit the outputs by hand: change the
source SVG, run the script, commit both. `scripts/gen-brand-assets.sh --check` fails when a committed output is stale.

| Output | Source | Used by |
| :--- | :--- | :--- |
| `design/icons/appicon-macos.svg`, `appicon-macos-small.svg` | `appicon-1024.svg`, `appicon-small.svg` with the body as a superellipse (n = 5, issue #5) | macOS icon, `VKDrawAppIcon` (same curve) |
| `macos/Resources/AppIcon.icns` | 16 px `appicon-hinted-16`, 32 px `appicon-macos-small`, 64–1024 px `appicon-macos` | `CFBundleIconFile` / `CFBundleIconName` |
| `macos/Resources/menubar-{vi,en,off}.png` + `@2x` | `menubar-*.svg`, 18 pt template images | menu bar status item (`VKStatusIconImage`) |
| `windows/res/VisKey.ico` (16 20 24 32 40 48 64 256) | 16–20 px hinted, 24–40 px `appicon-small`, 48+ `appicon-1024` | exe, windows, installer |
| `windows/res/tray-{vi,en,off}-{light,dark}.ico` | `menubar-*.svg` recoloured `#16181C` / `#FFFFFF` | notification area, per taskbar theme |
| `linux/ibus/icons/hicolor/NxN/apps/org.viskey.Settings.png` | as Windows | `.deb`, `install_linux.sh` |
| `design/brand/lockup-*.svg` | `symbol*.svg` + wordmark | README, docs, website |

## Lockups

`lockup-horizontal` (symbol 64 + gap 14 + wordmark 52 px) and `lockup-vertical` (symbol 84, wordmark 44 px,
"BY 1VISION"), each in light, `-dark` and `-mono`. Wordmark: Be Vietnam Pro SemiBold, letter-spacing −0.035 em,
kerned with HarfBuzz and converted to outlines, so the SVGs need no font. The vertical lockup's gaps (12 / 16 px)
and the "BY 1VISION" line (12 px, tracking 0.24 em, text-secondary) are not in the brand spec yet and were chosen
to match the canvas by eye.

Be Vietnam Pro is © The Be Vietnam Pro Project Authors, SIL Open Font License 1.1. The script downloads it from
google/fonts at a pinned commit and checks its SHA-256; it is not committed and the apps do not ship it (their UI
uses the system font, as `design/tokens.json` → `layout.typography.font-family` specifies).
