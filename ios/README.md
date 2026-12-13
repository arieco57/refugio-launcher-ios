# Refugio para iOS

Estado (2026-12-09): launcher escrito, **sin compilar todavía** (hace falta macOS).

## Cómo funciona
Un solo .ipa. iOS no deja descargar código, así que el código de cada juego es un framework dentro de la app
(`Sources/Games.swift`) y lo que se instala por juego son sus archivos, en Documents. El juego corre en el mismo
proceso del launcher; al salir del juego la app se cierra.

## Juegos
Stick Fight, The Forest y Raft: cada uno es un framework con `refugio_run`; sus archivos se bajan de Steam y se
convierten en el teléfono.

## Compilar (en Linux, sin Mac)

    ./linux/build_ipa.sh              # todo: deja la app en ~/.cache/ios-build/refugio/ios/build/Refugio.ipa
    ./linux/build_ipa.sh app          # solo el launcher (reusa los juegos ya compilados)

Antes: Swift para Linux en `~/.local/ios-toolchain/swift`, el SDK sacado una vez con
`xtool sdk install Xcode_27.1.xip --slim`, y los paquetes de fuentes de los juegos (`<juego>/ios/prepare.sh`).
`linux/shims/` reemplaza a las herramientas de Apple que usan los scripts. La carpeta de trabajo tiene código de
los juegos: no publicarla.
