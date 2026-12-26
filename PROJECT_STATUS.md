# Stray on iOS — Project Status

**Updated:** 2026-12-26
**Status:** Practically playable on physical iPhone hardware.

The original macOS ARM64 game executable now reaches and runs the 3D game on iPhone 17 Pro Max using a compatibility layer and targeted configuration and binary patches. The playable build includes the cat with fur, foliage, water and lighting, audio, saves, a fullscreen viewport, touch controls, and a configurable HUD.

This is a research port, not a native iOS recompile. Performance and visual quality vary by scene. The dense courtyard runs around 16–27 FPS; lighter scenes have measured above 50 FPS. A few rendering and interaction artifacts remain, including occasional floating interaction prompts and scene-specific performance drops.

## Verified progress

- Unreal Engine 4.27.2's cooked macOS ARM64 executable runs under iOS with the Metal SM5 RHI.
- Device capability hooks make UE4 create the correct Metal texture-buffer resources. This restored animated characters, fur, foliage, water, shadows, and other scene details.
- MetalFX is disabled for this path. The game uses a fullscreen 1434×660 viewport and tuned scalability settings.
- Temporal AA no longer produces the tested black blocks after changing its history format and scene color format.
- The touch HUD supports four themes, adjustable camera sensitivity and opacity, and optional button labels. Settings persist between launches.
- CoreAudio and AudioToolbox compatibility shims are included in the current build sources.
- Tests 56–69 reported zero failures in the monitored Metal resource and shader counters.

See [the latest device build report](docs/PLAYABLE_BUILD_STATUS.md) for the test progression and remaining rough edges.

## Publishing scope

This repository contains research notes and compatibility source only. It does not contain Stray's app bundle, executable, PAK files, extracted game assets, signing credentials, or personal device identifiers. See [PUBLISHING-SCOPE.md](PUBLISHING-SCOPE.md).
