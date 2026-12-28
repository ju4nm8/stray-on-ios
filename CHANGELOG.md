# Changelog

## v1.0.3 — 2026-12-28
- **True one-click macOS conversion:** Bundled the MIT `macos-on-ios-public` converter inside `scripts/converter/` and `StrayIOSPatcher.app` so you can drop your raw Steam / Mac App Store `Stray.app` directly into the window — no Terminal or manual `git clone` step needed.
- **Automatic `.mobileprovision` & ICU handling:** `install_stray_ios.sh` and the patcher UI now accept `.mobileprovision` profiles directly (auto-extracting entitlements) and unpack `icudt64l` localization tables into the app bundle when Python 3.10+ is present.
- **Polished bilingual UI (`ES` / `EN`):** Fixed row/picker column alignment, added a custom amber checkbox, numbered step badges, an inline Bundle ID field for raw macOS apps, and live stage status feedback.

## v1.0.2 — 2026-12-28
- Replaced AppleScript dialogs with a native dark-mode SwiftUI `StrayIOSPatcher.app` and custom app icon.
- Added custom header banner (`assets/banner.png`), cleaned up READMEs, documented the sewer pipe fall cutscene under **Known Bugs** (untested), and split research logs into [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research).

## v1.0.1 — 2026-12-28
- Full shim symbol parity (`libShim_AppKit`: 123/123, `libShim_CoreGraphics`: 37/37), exact 3 `test93` binary patches (`0x7959ac`, `0x795ae4`, `0x2fd68c0`), and iOS 26/27 SDK compatibility.

## v1.0.0 — 2026-12-28
- Playable iPhone 17 Pro Max build (`test93`): 1912×880 Metal4FX upscaling, optional MetalFX Frame Gen 2X (56–64 FPS), `GFur=8`, audio, saves, persistent settings, and 4-theme touch HUD.
