<p align="center">
  <img src="assets/banner.png" alt="stray on iOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/ju4nm8/stray-on-ios/releases/latest"><strong>Descargar v1.0.2</strong></a>
  &nbsp;·&nbsp;
  <a href="README.md">English</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Changelog</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ju4nm8/stray-ios-research">Investigación y Logs</a>
</p>

Una capa de shims y un parcheador nativo para Mac que permiten correr la versión macOS ARM64 de *Stray* en un iPhone. Necesitas tener *Stray* en macOS — aquí no se incluye nada del juego.

Probado en un iPhone 17 Pro Max (A19 Pro, iOS 27.4). Corre a **56–64 FPS** en **1912×880** pantalla completa usando **Metal4FX** nativo de Apple (1282×590 internos) y **MetalFX Frame Gen 2X** opcional. El audio, los guardados, el pelaje (`GFur` limitado a 8 capas), la vegetación, la iluminación, el agua y los ajustes gráficos funcionan, y el HUD táctil trae 4 temas (se oculta solo al conectar un mando).

## Instalación

Necesitas un Mac con Xcode (SDK de iOS), un certificado Apple Development y un iPhone con iOS 17+ (recomendado A19 Pro para Metal4FX y Frame Gen). Un perfil con `increased-memory-limit` evita cierres por memoria en capítulos grandes — mira [`configs/entitlements.template.plist`](configs/entitlements.template.plist).

1. **Convierte `Stray.app` a bundle de iOS** con [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public):
   ```bash
   git clone https://github.com/zorrobyte/macos-on-ios-public.git
   python3 macos-on-ios-public/scripts/convert_app.py "/ruta/a/Stray.app" ./Stray-iOS.app com.ejemplo.strayios
   ```
2. **Descarga [`Stray-on-iOS-Patcher-v1.0.2.zip`](https://github.com/ju4nm8/stray-on-ios/releases/latest)** y abre **`StrayIOSPatcher.app`** (trae todo dentro, así que puedes dejarla en cualquier carpeta).
3. **Arrastra `Stray-iOS.app`**, elige tu certificado, tu archivo de entitlements si tienes uno y tu iPhone conectado, y pulsa **Patch, Sign & Install**.
   *(Si prefieres la terminal: `scripts/install_stray_ios.sh --help`.)*

En el iPhone, toca el engranaje (`⚙`) arriba a la derecha para cambiar el tema del HUD, sensibilidad, etiquetas, Metal HUD o activar/desactivar Frame Gen (`OFF` / `2X`).

## Known Bugs

- **Cinemática de la caída del tubo a la alcantarilla (sin probar):** Al final de la zona exterior, cuando el gato cruza el tubo, la pantalla se distorsiona y cae a la alcantarilla (`Bink_InsideTheWall_Falling_ZONE.bk2`) antes de la cinemática siguiente que devuelve el control. En ese punto puede salir un cuadro negro o verse distorsionada/saltarse. La nota de arreglo está documentada aquí, **pero no ha sido probada ni confirmada en dispositivo todavía**.
- **Frame Gen 2X en iOS 27.4 beta:** En `test93` funcionó bien, aunque MetalFX Frame Interpolator todavía puede tirar algún fallo de GPU al cambiar de escena en algunas betas. Si te pasa, déjalo en `OFF` desde `⚙`.
- **Sin Frame Gen 3X ni Ray Tracing:** `MTLFXFrameInterpolator` solo soporta `2X`, y la build macOS de UE4.27 trae stubs vacíos en `RHIRayTrace*`.
- **El Metal HUD no se quita:** Si con `METAL HUD: OFF` en `⚙` sigue saliendo, apaga **Ajustes → Desarrollador → Mostrar HUD de gráficos** en iOS.

## Estructura

- `source/shims/` — Shims en Obj-C (`AppKit`, `Metal4FX`, `Frame Gen`, `CoreAudio`, `AudioToolbox`, `IOKit`, `CoreGraphics`, `libSystem`)
- `patcher/` — Código fuente y script de compilación de la app nativa en SwiftUI (`StrayIOSPatcher.app`)
- `scripts/` — Parcheador por terminal, compilador de shims y utilidades
- `configs/` — Plantillas de `Engine.ini`, `GameUserSettings.ini`, `Info.plist` y entitlements

Si te interesa cómo se resolvieron los crashes y el detalle técnico, todo está en [ju4nm8/stray-ios-research](https://github.com/ju4nm8/stray-ios-research). Basado en [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) de Ross Fisher (MIT).
