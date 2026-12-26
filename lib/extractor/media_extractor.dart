typedef ExtractorProgressCallback = void Function(int received, int total);
typedef ExtractorLogCallback = void Function(String message);

class DownloadedAudio {
  const DownloadedAudio({
    required this.title,
    required this.artist,
    required this.durationMs,
    required this.localPath,
    required this.codec,
    required this.bitrateKbps,
    required this.fileSizeBytes,
    required this.ext,
    required this.engine,
  });

  final String title;
  final String artist;
  final int durationMs;
  final String localPath;
  final String codec;
  final int bitrateKbps;
  final int fileSizeBytes;
  final String ext;
  final String engine;
}

abstract interface class MediaExtractor {
  String get engineName;

  Future<DownloadedAudio> downloadBestAudio({
    required String rawUrlOrId,
    required String destDirPath,
    required ExtractorProgressCallback onProgress,
    required ExtractorLogCallback onLog,
  });

  Future<void> cancel();
}

String extractYouTubeVideoId(String rawInput) {
  final trimmed = rawInput.trim();
  if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(trimmed)) {
    return trimmed;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri != null) {
    if (uri.host.contains('youtu.be') && uri.pathSegments.isNotEmpty) {
      return uri.pathSegments.first;
    }
    final vParam = uri.queryParameters['v'];
    if (vParam != null && vParam.isNotEmpty) {
      return vParam;
    }
    final shortsIdx = uri.pathSegments.indexOf('shorts');
    if (shortsIdx != -1 && shortsIdx + 1 < uri.pathSegments.length) {
      return uri.pathSegments[shortsIdx + 1];
    }
  }
  return trimmed;
}
