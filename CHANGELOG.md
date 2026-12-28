# Changelog

## v1.0.2 — 2026-12-28
- Split out all research notes, logs, and old diagnostic scripts into [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research).
- Rewrote `README.md` and `README.es.md` so the repo focuses directly on downloading and playing.
- Added a **Known Bugs** section noting the specific cutscene bug (fix not yet tested on device).

## v1.0.1 — 2026-12-28
- Added generated Obj-C stubs (`source/shims/generated/Shim_{AppKit,CoreGraphics,libSystem}.m`) for full symbol parity (`libShim_AppKit`: 123/123, `libShim_CoreGraphics`: 37/37).
- Trimmed `scripts/apply_binary_patches.py` to the 3 patches actually used in `test93` (`0x7959ac`, `0x795ae4`, `0x2fd68c0`) with exact original-byte checks.
- Made `StrayIOSPatcher.app` standalone (payload embedded in `Contents/Resources/payload/`) with certificate and connected-iPhone dropdowns (`devicectl --json-output`).
- Fixed iOS 26/27 SDK compatibility (`respondsToSelector:` + `objc_msgSend` for `requiresPrevColorTexture` / `contentWidth` / `contentHeight`).
- Updated `ios-build.yml` to `macos-latest` and synced `configs/` templates to `test93`.

## v1.0.0 — 2026-12-28
- Playable iPhone 17 Pro Max build (`test93`): 1912×880 Metal4FX upscaling, optional MetalFX Frame Gen 2X (56–64 FPS), `GFur=8`, audio, saves, persistent settings, and 4-theme touch HUD.
