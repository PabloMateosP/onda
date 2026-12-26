import 'package:flutter/services.dart';

import 'media_extractor.dart';

class NewPipeMediaExtractor implements MediaExtractor {
  NewPipeMediaExtractor() : _channel = const MethodChannel('com.pablo.onda/extractor');

  final MethodChannel _channel;

  @override
  String get engineName => 'NewPipeExtractor (Kotlin)';

  @override
  Future<DownloadedAudio> downloadBestAudio({
    required String rawUrlOrId,
    required String destDirPath,
    required ExtractorProgressCallback onProgress,
    required ExtractorLogCallback onLog,
  }) async {
    final videoId = extractYouTubeVideoId(rawUrlOrId);
    if (!RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(videoId)) {
      throw ArgumentError('No se pudo extraer un videoId válido de: $rawUrlOrId');
    }

    final normalizedUrl = 'https://www.youtube.com/watch?v=$videoId';

    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onProgress':
          final args = call.arguments;
          if (args is Map) {
            final received = args['received'];
            final total = args['total'];
            if (received is num && total is num) {
              onProgress(received.toInt(), total.toInt());
            }
          }
        case 'onLog':
          final args = call.arguments;
          if (args is Map && args['message'] is String) {
            onLog(args['message'] as String);
          }
      }
    });

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'downloadBestAudio',
        <String, dynamic>{
          'url': normalizedUrl,
          'destDir': destDirPath,
          'videoId': videoId,
        },
      );

      if (result == null) {
        throw StateError('NewPipeExtractor devolvió una respuesta vacía.');
      }

      return DownloadedAudio(
        title: result['title'] as String? ?? videoId,
        artist: result['artist'] as String? ?? 'Desconocido',
        durationMs: (result['durationMs'] as num?)?.toInt() ?? 0,
        localPath: result['localPath'] as String,
        codec: result['codec'] as String? ?? 'desconocido',
        bitrateKbps: (result['bitrateKbps'] as num?)?.toInt() ?? 0,
        fileSizeBytes: (result['fileSizeBytes'] as num?)?.toInt() ?? 0,
        ext: result['ext'] as String? ?? 'webm',
        engine: result['engine'] as String? ?? 'NewPipeExtractor',
      );
    } on PlatformException catch (e) {
      throw StateError('${e.code}: ${e.message ?? 'error nativo desconocido'}');
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  @override
  Future<void> cancel() async {
    await _channel.invokeMethod<bool>('cancelDownload');
  }
}
