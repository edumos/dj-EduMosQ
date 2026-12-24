# Cabina

App de DJ para iOS y iPadOS. "Cabina" es un nombre provisional.

## Requisitos

- Mac con Xcode 16 o posterior
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Puesta en marcha

```sh
xcodegen generate      # crea Cabina.xcodeproj a partir de project.yml
open Cabina.xcodeproj
```

Antes de instalar en un dispositivo, cambia `bundleIdPrefix` en `project.yml` y
elige tu equipo de firma en Xcode.

## Pruebas

```sh
Scripts/test-core.sh                        # núcleo C++; también funciona en Linux
swift test --package-path Packages/DJKit    # requiere macOS
```

Lo que falta para publicar, y qué probar en un dispositivo, está en
[docs/LANZAMIENTO.md](docs/LANZAMIENTO.md).

## Estructura

| Ruta | Contenido |
|---|---|
| `App/` | App SwiftUI |
| `Packages/DJKit/Sources/DJCore` | Núcleo de audio en tiempo real (C++ con API en C) |
| `CoreTests/` | Pruebas del núcleo en C++, independientes de la plataforma |
| `Packages/DJKit/Sources/AudioEngine` | Sesión de audio y grafo de AVAudioEngine |
| `Packages/DJKit/Sources/Analysis` | Tipos del análisis: tempo, tonalidad (Camelot) y waveform |
| `Packages/DJKit/Sources/Controllers` | Controladores MIDI: mensajes, mapeos (Hercules Inpulse 300) y conexión CoreMIDI |
| `Packages/DJKit/Sources/MusicLibrary` | Biblioteca: pistas, playlists, búsqueda, sugerencias y su guardado en disco |

## Regla del hilo de audio

`dj_engine_render` se ejecuta en el hilo de audio en tiempo real. Ahí dentro no
se bloquea, no se reserva memoria y no se llama a Swift ni a Objective-C. Los
parámetros cruzan entre hilos solo mediante `std::atomic`.
