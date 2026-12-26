import 'dart:io';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'media_extractor.dart';

class YoutubeExplodeMediaExtractor implements MediaExtractor {
  bool _cancelled = false;

  @override
  String get engineName => 'youtube_explode_dart (Dart)';

  @override
  Future<DownloadedAudio> downloadBestAudio({
    required String rawUrlOrId,
    required String destDirPath,
    required ExtractorProgressCallback onProgress,
    required ExtractorLogCallback onLog,
  }) async {
    _cancelled = false;
    final yt = YoutubeExplode();
    File? partFile;
    IOSink? sink;

    try {
      final candidate = extractYouTubeVideoId(rawUrlOrId);
      final videoId = VideoId(candidate);
      onLog('Video ID resuelto: ${videoId.value}');

      final video = await yt.videos.get(videoId);
      onLog('Metadatos: "${video.title}" — ${video.author} (${video.duration})');

      final dir = Directory(destDirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      await for (final entity in dir.list()) {
        if (entity is File) {
          await entity.delete();
        }
      }

      final attempts = <({String label, List<YoutubeApiClient>? clients})>[
        (label: 'default', clients: null),
        (
          label: 'safari + androidVr',
          clients: [YoutubeApiClient.safari, YoutubeApiClient.androidVr],
        ),
      ];

      Object? lastError;
      for (final attempt in attempts) {
        if (_cancelled) {
          throw StateError('CANCELLED: Descarga cancelada.');
        }

        try {
          onLog('Probando manifest con cliente: ${attempt.label}...');
          final manifest = attempt.clients == null
              ? await yt.videos.streams.getManifest(videoId)
              : await yt.videos.streams.getManifest(
                  videoId,
                  ytClients: attempt.clients!,
                );

          final audioStreams = manifest.audioOnly;
          if (audioStreams.isEmpty) {
            throw StateError('Manifest sin streams de solo audio.');
          }

          final streamInfo = audioStreams.withHighestBitrate();
          final rawContainer = streamInfo.container.toString().toLowerCase();
          final ext = rawContainer.contains('webm')
              ? 'webm'
              : (rawContainer.contains('opus') ? 'opus' : 'm4a');
          final expectedBytes = streamInfo.size.totalBytes;
          final bitrateKbps = streamInfo.bitrate.kiloBitsPerSecond.round();

          onLog(
            'Stream elegido: codec=${streamInfo.audioCodec}, '
            'bitrate=$bitrateKbps kbps, formato=.$ext, '
            'size=$expectedBytes bytes',
          );

          partFile = File('${dir.path}/${videoId.value}.part');
          final targetFile = File('${dir.path}/${videoId.value}.$ext');
          sink = partFile.openWrite();

          final byteStream = yt.videos.streams.get(streamInfo);
          int received = 0;
          int lastEmitMs = 0;

          await for (final chunk in byteStream) {
            if (_cancelled) {
              throw StateError('CANCELLED: Descarga cancelada.');
            }
            sink.add(chunk);
            received += chunk.length;

            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (nowMs - lastEmitMs >= 150 ||
                (expectedBytes > 0 && received >= expectedBytes)) {
              lastEmitMs = nowMs;
              onProgress(received, expectedBytes > 0 ? expectedBytes : -1);
            }
          }

          await sink.flush();
          await sink.close();
          sink = null;

          if (received == 0) {
            throw StateError('El stream devolvió 0 bytes.');
          }

          final renamed = await partFile.rename(targetFile.path);
          partFile = null;
          onProgress(received, expectedBytes > 0 ? expectedBytes : received);

          return DownloadedAudio(
            title: video.title,
            artist: video.author,
            durationMs: video.duration?.inMilliseconds ?? 0,
            localPath: renamed.path,
            codec: streamInfo.audioCodec,
            bitrateKbps: bitrateKbps,
            fileSizeBytes: received,
            ext: ext,
            engine: 'youtube_explode_dart (${attempt.label})',
          );
        } catch (e) {
          lastError = e;
          onLog('FALLO con cliente "${attempt.label}": $e');
          if (sink != null) {
            try {
              await sink.close();
            } catch (_) {}
            sink = null;
          }
          if (partFile != null && await partFile.exists()) {
            await partFile.delete();
            partFile = null;
          }
          if (_cancelled) rethrow;
        }
      }

      throw lastError ?? StateError('Todos los intentos fallaron.');
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (partFile != null && await partFile.exists()) {
        await partFile.delete();
      }
      yt.close();
    }
  }

  @override
  Future<void> cancel() async {
    _cancelled = true;
  }
}
