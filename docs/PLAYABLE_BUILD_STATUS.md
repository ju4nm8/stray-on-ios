# Playable Build Status

**Last verified:** 2026-12-26
**Test range:** 43–70
**Status:** Practically playable on physical iPhone hardware.

The macOS ARM64 build of *Stray* now runs through gameplay on iPhone 17 Pro Max. This is the original cooked game executable running under iOS compatibility shims; it is not a native iOS build. The work below is based on the local port log and physical-device runs. No game binaries, assets, device identifiers, or signing credentials are included here.

## Playable features

- The UE4 Metal SM5 renderer loads and displays complete 3D levels with the cat, fur, foliage, water, lighting, and shadows.
- Touch controls provide movement, camera look, jump, interact, meow, inventory, and other game actions. A physical controller is also supported.
- The HUD has four themes, adjustable look sensitivity and opacity, a fullscreen layout, and an option to hide button labels. These choices persist across launches.
- Audio compatibility shims for CoreAudio and AudioToolbox are part of the current build. Save and configuration data use the app container.
- The final tested temporal-AA configuration avoids the small black blocks seen in earlier runs, and the title screen lighting is restored.

## What changed in tests 43–70

### Runtime and audio

- Fixed a `libSystem` reentrancy deadlock and made the shim forward CommonCrypto SHA-256 calls through the iOS system library.
- Added CoreAudio and AudioToolbox bridges backed by iOS audio services.
- Added a higher-memory entitlement to the local development build to avoid memory-pressure termination during large-level streaming. The entitlement itself is not published.
- Added Metal frame capture hooks for local device diagnostics.

### Rendering and performance

- Corrected the Metal device capability reports that caused UE4 to treat buffer SRVs as ordinary 2D textures. Correct texture-buffer allocation restored skeletal animation, foliage, water, and other world details.
- Disabled MetalFX temporal and spatial scaling for this configuration, which had reduced performance to 6–12 FPS and introduced smearing.
- Matched the CoreGraphics display dimensions to the Metal viewport and moved the default to a 1434×660 full-screen drawable.
- Restored GFur and limited fur shell count to eight. Tuned UE4 scalability settings for the device.
- Changed the temporal-AA history format after tests isolated black 8×8 and 16×16 blocks to the previous temporal history path. Test 70 retained temporal AA with the title-screen lighting restored.

### Controls and presentation

- Added four selectable HUD themes and persisted HUD preferences.
- Added adjustable camera-look sensitivity, HUD opacity, and an option to hide button labels.
- Reworked touch control placement for the fullscreen viewport; the final layout check reported no overlaps or out-of-bounds controls.

## Performance and remaining issues

Performance depends heavily on the scene and visual effects. The dense courtyard measured roughly 16–27 FPS in recent runs; lighter views reached about 50–60 FPS. Earlier tunnel runs reached roughly 38–56 FPS. These are short device-test measurements, not a sustained performance guarantee.

Some rough edges remain: occasional floating `(B)` interaction prompts, scene-specific frame-rate drops, and remaining visual or material differences from the macOS version. The project is practically playable, but it is still an experimental compatibility port with device-specific configuration.

## Source changes in this update

The published shim sources now include the latest AppKit touch HUD and viewport logic, Metal capability hooks, IOKit changes, filesystem and CommonCrypto handling, CoreGraphics viewport synchronization, and CoreAudio/AudioToolbox support. `scripts/compile_shims.sh` builds all seven shim libraries. Building or deploying a complete game app still requires a legally obtained Stray macOS copy and local Apple signing setup.
