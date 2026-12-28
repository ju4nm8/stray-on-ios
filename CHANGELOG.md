# Changelog

## v1.0.2 — 2026-12-28
- Built a native dark-mode SwiftUI **`StrayIOSPatcher.app`** (custom icon, drag-and-drop card, raw macOS app detection, cert/iPhone dropdowns, optional entitlements, and live log drawer) replacing the basic AppleScript dialogs.
- Added an original header banner (`assets/banner.png`) and rewrote `README.md` / `README.es.md` so they read naturally and stay focused on installing and playing.
- Documented the pipe-fall sewer cutscene bug (`Bink_InsideTheWall_Falling_ZONE.bk2`) under **Known Bugs** (untested on device).
- Moved all research logs, crash notes, and diagnostic scripts into [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research).

## v1.0.1 — 2026-12-28
- Added generated Obj-C stubs (`source/shims/generated/Shim_{AppKit,CoreGraphics,libSystem}.m`) for full symbol parity (`libShim_AppKit`: 123/123, `libShim_CoreGraphics`: 37/37).
- Trimmed `scripts/apply_binary_patches.py` to the 3 patches actually used in `test93` (`0x7959ac`, `0x795ae4`, `0x2fd68c0`) with exact original-byte checks.
- Fixed iOS 26/27 SDK compatibility (`respondsToSelector:` + `objc_msgSend` for `requiresPrevColorTexture` / `contentWidth` / `contentHeight`).
- Switched `ios-build.yml` to `macos-latest` and synced `configs/` templates to `test93`.

## v1.0.0 — 2026-12-28
- First playable iPhone 17 Pro Max build (`test93`): 1912×880 Metal4FX upscaling, optional MetalFX Frame Gen 2X (56–64 FPS), `GFur=8`, audio, saves, persistent settings, and 4-theme touch HUD.
