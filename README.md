```text
   ██████╗ ███╗   ██╗██████╗  █████╗
  ██╔═══██╗████╗  ██║██╔══██╗██╔══██╗
  ██║   ██║██╔██╗ ██║██║  ██║███████║
  ██║   ██║██║╚██╗██║██║  ██║██╔══██║
  ╚██████╔╝██║ ╚████║██████╔╝██║  ██║
   ╚═════╝ ╚═╝  ╚═══╝╚═════╝ ╚═╝  ╚═╝
```

**Reproductor de música offline-first para Android**, desarrollado con **Flutter** y canales nativos en **Kotlin** (`NewPipeExtractor` + `StatFs`).

![Platform](https://img.shields.io/badge/Platform-Android-1DB954?style=flat-square&logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?style=flat-square&logo=flutter&logoColor=white)
![Kotlin](https://img.shields.io/badge/Native-Kotlin-7F52FF?style=flat-square&logo=kotlin&logoColor=white)
![Storage](https://img.shields.io/badge/DB-SQLite%20(Drift)-003B57?style=flat-square&logo=sqlite&logoColor=white)

---

```text
╔══════════════════════════════════════════════════════╗
║  CARACTERÍSTICAS                                     ║
╚══════════════════════════════════════════════════════╝
```

- **Búsqueda integrada sin copiar enlaces:** busca canciones o vídeos directamente desde la app cuando hay conexión, con autocompletado de sugerencias, filtro *Canciones / Vídeos*, fallback automático a vídeos si no hay resultados musicales y soporte para pegar enlaces de YouTube.
- **Selector online dentro de cada playlist:** añade canciones nuevas desde YouTube con sugerencias en vivo y selección múltiple. Detecta automáticamente qué pistas ya están en la biblioteca o en la playlist para no descargarlas dos veces.
- **Playlists locales y sincronización con YouTube:** importa playlists públicas buscando por nombre o pegando la URL (`?list=...`). Ninguna canción se descarga de forma automática: cada pendiente requiere confirmación manual (individual o masiva).
- **Cola de descargas en segundo plano:** descarga por rangos HTTP (chunks de 1 MB) con `Dio`, hasta 3 reintentos con espera incremental, progreso en tiempo real y banner desplegable en *Buscar* para seguir buscando o encolando playlists sin bloquear la interfaz.
- **Selección de códec:** respeta la preferencia de Ajustes entre **Opus (`.webm`)** y **M4A/AAC (`.m4a`)** en todos los flujos (búsqueda, enlace directo y playlists), priorizando streams de al menos 96 kbps.
- **Reproducción 100 % offline y cola editable:** motor basado en `just_audio` y `audio_service` con reproducción en segundo plano, reordenación mediante arrastrar y soltar, *Reproducir a continuación*, *Añadir a la cola*, borrado por pista y vaciado completo.
- **Control real de almacenamiento:** cuota máxima configurable, desglose de uso, consulta real del espacio libre/total del dispositivo con `StatFs`, margen mínimo de seguridad y limpieza de temporales.
- **Detección real de red:** valida acceso efectivo a Internet y desactiva búsqueda y descargas cuando no hay conexión sin afectar nunca a la música descargada.
- **Icono adaptativo de Android:** generado en todas las densidades (`mdpi` a `xxxhdpi`) con fondo oscuro `#121212` y onda `#1DB954`.

---

```text
╔══════════════════════════════════════════════════════╗
║  ARQUITECTURA Y ESTRUCTURA                           ║
╚══════════════════════════════════════════════════════╝
```

| Capa | Tecnología | Uso principal |
|---|---|---|
| **UI y estado** | Flutter + Riverpod | Vistas reactivas y gestión de estado (`Notifier`, `StreamProvider`) |
| **Persistencia** | Drift (SQLite) + `path_provider` | Registro de pistas, descargas y playlists en bóveda privada |
| **Audio** | `just_audio` + `audio_service` | Reproducción local en segundo plano, notificación y cola |
| **Red y descargas** | `Dio` + `connectivity_plus` + `internet_connection_checker_plus` | Descarga por rangos HTTP, reintentos y estado de conexión |
| **Puente extractor** | Kotlin (`com.pablo.onda/extractor`) | `NewPipeExtractor` (búsqueda, sugerencias, playlists y streams) |
| **Puente disco** | Kotlin (`com.pablo.onda/storage`) | `StatFs` nativo sobre `context.filesDir` |

```text
onda/
├── android/app/
│   ├── proguard-rules.pro                          # Reglas R8 para Rhino / NewPipeExtractor
│   └── src/main/kotlin/com/pablo/onda/
│       ├── MainActivity.kt                         # Registro de MethodChannels
│       ├── extractor/NewPipeExtractorChannel.kt    # search, searchPlaylists, getSuggestions, resolveAudioStream, fetchPlaylist
│       └── storage/DiskSpaceChannel.kt             # Consulta nativa StatFs
├── assets/icon/
│   ├── onda_icon.png
│   └── onda_foreground.png
└── lib/
    ├── core/
    │   ├── db/app_database.dart                    # Esquema Drift (tracks, downloads, playlists)
    │   ├── network/connectivity_service.dart       # Monitor real de conectividad
    │   ├── settings/app_settings.dart              # Preferencias (códec, cuota, márgenes)
    │   └── storage/storage_manager.dart            # Bóveda privada y límites de espacio
    └── features/
        ├── library/                                # Biblioteca local y acciones de cola
        ├── player/                                 # OndaAudioHandler, NowPlaying y queue_sheet.dart
        ├── playlists/                              # Gestión local/remota y selectores online
        └── search/                                 # Búsqueda, banner virtualizado y DownloadManager
```

---

```text
╔══════════════════════════════════════════════════════╗
║  ALMACENAMIENTO                                      ║
╚══════════════════════════════════════════════════════╝
```

Onda guarda los archivos mediante `getApplicationSupportDirectory()` dentro del almacenamiento interno privado de la app (`com.pablo.onda`):

```text
/data/user/0/com.pablo.onda/files/
├── music_vault/
│   ├── library/            # Audios (<videoId>.webm / .m4a)
│   │   └── covers/         # Portadas (<videoId>.jpg)
│   ├── playlists/
│   └── tmp/                # Descargas parciales (.part) y temporales
└── *.sqlite                # Base de datos Drift
```

> **Importante:** al tratarse de almacenamiento privado, los archivos no aparecen en el gestor de archivos del móvil sin root y **se eliminan si desinstalas la aplicación**.

---

```text
╔══════════════════════════════════════════════════════╗
║  COMPILACIÓN                                         ║
╚══════════════════════════════════════════════════════╝
```

```bash
git clone [https://github.com/PabloMateosP/onda.git](https://github.com/PabloMateosP/onda.git)
cd onda
flutter pub get
flutter build apk --release
```

El APK generado queda en `build/app/outputs/flutter-apk/app-release.apk`. Para instalarlo directamente en un dispositivo conectado por USB (manteniendo datos existentes):

```bash
flutter install --release
```

### Nota sobre R8 / ProGuard en `--release`

`NewPipeExtractor` utiliza **Rhino** (`org.mozilla.javascript`) para resolver firmas, y esta librería referencia paquetes de Java de escritorio (`java.beans`, `javax.script`, `jdk.dynalink`) ausentes en Android. El proyecto incluye `android/app/proguard-rules.pro` (activado en `android/app/build.gradle.kts` con `isMinifyEnabled = true`) con las reglas `-dontwarn` y `-keep` necesarias para compilar en modo release sin romper la extracción.

---

```text
╔══════════════════════════════════════════════════════╗
║  NOTAS TÉCNICAS RESUELTAS                            ║
╚══════════════════════════════════════════════════════╝
```

- **Overflow masivo al encolar playlists:** `_DownloadsBanner` en `search_page.dart` pasó de renderizar todas las tareas en un `Column` sin acotar a un resumen colapsable con altura máxima (`220 px`) y `ListView.builder`.
- **Desfase visual al reordenar la cola:** `OndaAudioHandler.moveQueueItem` actualiza `queue` antes de llamar a `_player.moveAudioSource(...)` y vuelve a emitir `mediaItem` usando el índice activo final, evitando mostrar el título antiguo mientras suena la pista correcta.
- **Compilación release de NewPipeExtractor:** configuración explícita de `proguard-rules.pro` en `build.gradle.kts` para evitar fallos de `minifyReleaseWithR8` con dependencias de escritorio de Rhino.

---

```text
╔══════════════════════════════════════════════════════╗
║  AVISO                                               ║
╚══════════════════════════════════════════════════════╝
```

Proyecto personal desarrollado con fines educativos. El APK de la versión actual está firmado con la clave `debug` por defecto, por lo que Android solicitará confirmar la instalación desde fuentes desconocidas.
