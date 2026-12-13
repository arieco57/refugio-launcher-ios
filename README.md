# Refugio para iOS

Launcher para iPhone con juegos de Steam que corren de forma nativa, sin emulador:

- **Stick Fight: The Game** (1.0)
- **The Forest** (0.1, alfa: todavía sin juego en línea)
- **Raft** (0.1, alfa)

Hace falta tener cada juego en tu cuenta de Steam. El launcher inicia sesión en Steam, descarga los archivos del juego y los convierte en el teléfono. No incluye assets de los juegos (modelos, texturas, sonidos ni niveles).

## Instalar
1. Bajá `Refugio.ipa` de [Releases](../../releases).
2. Instalalo con iLoader, AltStore o Sideloadly (el .ipa va sin firmar, tu herramienta lo firma con tu Apple ID).
3. Abrí Refugio, iniciá sesión en Steam e instalá el juego.

Requiere iOS 16 o más nuevo. Espacio libre: The Forest unos 4 GB, Raft unos 5 GB.

## Estado
Proyecto personal, beta. Ver las notas de cada versión.

## Compilar
El código de cada juego va como framework dentro de la app y no está en este repositorio. Acá está el launcher (`web/` la interfaz, `ios/` la parte nativa en Swift).
