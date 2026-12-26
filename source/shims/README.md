# iOS compatibility shim sources

These are source files for the compatibility libraries built by `scripts/compile_shims.sh`.
They bridge selected macOS APIs used by the unmodified Stray executable to iOS frameworks.

| Library | Sources | Main role |
|---|---|---|
| `libShim_AppKit.dylib` | `AppKit.m`, `AppKit_Flat.m`, `AppKit_RuntimeHooks.m`, `AppKit_Stats.m` | UIKit window and touch HUD, viewport management, Metal device hooks, and diagnostics |
| `libShim_IOKit.dylib` | `IOKit.m` | GPU and IOKit compatibility |
| `libShim_libSystem.dylib` | `libSystem.m` | Filesystem redirects, case handling, and CommonCrypto forwarding |
| `libShim_CoreGraphics.dylib` | `CoreGraphics.m` | Display dimensions synchronized with the Metal viewport |
| `libShim_Metal.dylib` | `Metal.m` | Metal device enumeration compatibility |
| `libShim_CoreAudio.dylib` | `CoreAudio.m` | CoreAudio device and I/O bridge |
| `libShim_AudioToolbox.dylib` | `AudioToolbox.m` | AudioToolbox component and unit compatibility |

Build the libraries on macOS with Xcode command-line tools and an iOS SDK:

```bash
./scripts/compile_shims.sh build/shims
```

The build produces compatibility libraries only. Preparing and signing a complete game app requires a legally obtained Stray macOS copy and local Apple signing configuration. Do not commit game binaries, extracted assets, signing credentials, or device identifiers.
