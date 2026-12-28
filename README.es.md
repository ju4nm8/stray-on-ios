# Stray en iOS

[![Descargar](https://img.shields.io/github/v/release/ju4nm8/stray-on-ios?label=descargar&color=ff8800)](https://github.com/ju4nm8/stray-on-ios/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/ju4nm8/stray-on-ios/ios-build.yml?branch=main&label=shims)](https://github.com/ju4nm8/stray-on-ios/actions/workflows/ios-build.yml)

Corre la versión de macOS ARM64 de *Stray* en un iPhone usando una capa de shims y un parcheador pequeño para Mac.

No incluye el juego — necesitas tener *Stray* para macOS.

[English](README.md) · [Última Release](https://github.com/ju4nm8/stray-on-ios/releases/latest) · [Changelog](CHANGELOG.md) · [Investigación y Logs](https://github.com/ju4nm8/stray-ios-research)

---

## Qué funciona

Probado en un iPhone 17 Pro Max (A19 Pro):

- **1912×880** en pantalla completa con **Metal4FX** nativo de Apple (1282×590 internos).
- **MetalFX Frame Gen 2X** opcional en iOS 27+ (**56–64 FPS** en juego; ~36–45+ FPS nativos en zonas pesadas, 60 FPS en menús y túneles).
- Audio completo, partidas guardadas, pelo del gato (`GFur` limitado a 8 capas), vegetación, iluminación, agua y sombras.
- Los ajustes gráficos dentro del juego se guardan bien.
- Controles táctiles con 4 temas, sensibilidad y opacidad ajustables, etiquetas opcionales y auto-ocultado cuando conectas un mando físico.

## Cómo instalarlo

Necesitas un Mac con Xcode (SDK de iOS), un certificado Apple Development y un iPhone con iOS 17+ (recomendado A19 Pro para Metal4FX y Frame Gen). Si tienes un perfil con `increased-memory-limit`, úsalo en el paso 3 para evitar cierres por memoria en capítulos grandes (`configs/entitlements.template.plist`).

1. **Convierte tu `Stray.app` de macOS** con [`macos-on-ios-public`](https://github.com/zorrobyte/macos-on-ios-public):
   ```bash
   git clone https://github.com/zorrobyte/macos-on-ios-public.git
   python3 macos-on-ios-public/scripts/convert_app.py "/ruta/a/Stray.app" ./Stray-iOS.app com.ejemplo.strayios
   ```
2. **Descarga [`Stray-on-iOS-Patcher-v1.0.1.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)** y descomprímelo.
3. **Abre `StrayIOSPatcher.app`** (funciona desde cualquier carpeta). Te pide tu `Stray-iOS.app` convertido y te deja elegir el certificado, un `entitlements.plist` opcional y tu iPhone conectado desde listas desplegables.
   - Si prefieres la terminal:
     ```bash
     ./scripts/install_stray_ios.sh \
       --app ./Stray-iOS.app \
       --patch-binary \
       --sign "Apple Development: Tu Nombre (TEAMID)" \
       --entitlements /ruta/a/entitlements.plist \
       --deploy --device "<UDID>"
     ```
4. **Ábrelo en el iPhone.** Toca **`⚙`** arriba a la derecha para cambiar el tema del HUD, sensibilidad, etiquetas, Metal HUD o activar/desactivar Frame Gen (`OFF` / `2X`).

## Known Bugs

- **Cinemática de la caída del tubo a la alcantarilla (sin probar):** Al final de la zona exterior, cuando el gato cruza el tubo, la pantalla se distorsiona y cae a la alcantarilla (`Bink_InsideTheWall_Falling_ZONE.bk2`) antes de la siguiente cinemática que devuelve el control. En ese punto puede salir un cuadro negro o verse distorsionada/saltarse. La nota de arreglo queda aquí, **pero todavía no está probada ni confirmada en dispositivo**.
- **Frame Gen 2X en iOS 27.4 beta:** En `test93` corrió bien, aunque MetalFX Frame Interpolator todavía puede dar algún fallo de GPU en transiciones de carga en betas de iOS. Si se cierra al cargar, déjalo en `OFF` desde `⚙`.
- **Sin Frame Gen 3X ni Ray Tracing:** La API `MTLFXFrameInterpolator` de Apple solo soporta `2X`, y el ejecutable de macOS (UE4.27) trae stubs vacíos en `RHIRayTrace*`.
- **El HUD de Metal no se oculta:** Si al poner `METAL HUD: OFF` en `⚙` sigue saliendo, apágalo en **Ajustes → Desarrollador → Mostrar HUD de gráficos** en iOS.

## Qué hay en este repo

```
source/shims/   Shims de compatibilidad en Obj-C (AppKit, Metal4FX, Frame Gen, Audio, IOKit, CoreGraphics, libSystem)
scripts/        install_stray_ios.sh, compile_shims.sh, apply_binary_patches.py, convert_app.py, extract_icu.py
configs/        Plantillas de Engine.ini, GameUserSettings.ini, Info.plist y entitlements
```

Si quieres ver los logs, los crashes y cómo llegamos a hacerlo funcionar, todo el proceso está guardado en [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research). Basado en [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) de Ross Fisher (MIT).
