# Onda

Reproductor de música offline para Android hecho con **Flutter** y **NewPipeExtractor** (Kotlin).

## Características
- Búsqueda de canciones/vídeos y pegado directo de enlaces de YouTube.
- Descargas concurrentes con progreso en tiempo real y soporte para **Opus (WebM)** y **M4A (AAC)**.
- Playlists locales e importación/sincronización de playlists de YouTube con confirmación manual.
- Cola de reproducción editable (reordenar arrastrando, añadir a la cola, reproducir a continuación y quitar).
- Gestión de almacenamiento con cuota configurable (`StatFs`), desglose de uso y limpieza de temporales/huérfanos.
- Borrado individual y masivo de descargas.

## Compilación
```bash
flutter pub get
flutter build apk --releas
