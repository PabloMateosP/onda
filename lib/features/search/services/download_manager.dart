import '../../../core/utils/error_formatter.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/db/app_database.dart';
import '../../../core/di/providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/storage/storage_manager.dart';
import '../models/search_result.dart';
import '../search_providers.dart';

enum DownloadTaskStatus {
  queued,
  resolving,
  downloading,
  retrying,
  completed,
  failed,
}

class DownloadTaskState {
  const DownloadTaskState({
    required this.item,
    required this.status,
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.retryCount = 0,
    this.errorMessage,
  });

  final SearchResultItem item;
  final DownloadTaskStatus status;
  final int receivedBytes;
  final int totalBytes;
  final int retryCount;
  final String? errorMessage;

  double? get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;

  bool get isActive =>
      status == DownloadTaskStatus.queued ||
      status == DownloadTaskStatus.resolving ||
      status == DownloadTaskStatus.downloading ||
      status == DownloadTaskStatus.retrying;

  DownloadTaskState copyWith({
    DownloadTaskStatus? status,
    int? receivedBytes,
    int? totalBytes,
    int? retryCount,
    String? errorMessage,
  }) {
    return DownloadTaskState(
      item: item,
      status: status ?? this.status,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      retryCount: retryCount ?? this.retryCount,
      errorMessage: errorMessage,
    );
  }
}

class _QueuedDownload {
  const _QueuedDownload({
    required this.item,
    this.targetPlaylistId,
  });

  final SearchResultItem item;
  final String? targetPlaylistId;
}

class _StorageAbortException implements Exception {
  const _StorageAbortException(this.message);
  final String message;

  @override
  String toString() => message;
}

typedef DownloadTaskMap = Map<String, DownloadTaskState>;

class DownloadManager extends Notifier<DownloadTaskMap> {
  static const int _chunkSize = 1024 * 1024;
  static const int _maxRetries = 3;
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; rv:128.0) Gecko/20100101 Firefox/128.0';

  final Queue<_QueuedDownload> _pendingQueue = Queue<_QueuedDownload>();
  CancelToken? _activeCancelToken;
  String? _activeVideoId;
  bool _isProcessing = false;
  bool _disposed = false;
  late Dio _dio;

  @override
  DownloadTaskMap build() {
    _disposed = false;
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        followRedirects: true,
        headers: const <String, Object>{
          'User-Agent': _defaultUserAgent,
          'Accept': '*/*',
        },
      ),
    );

    ref.onDispose(() {
      _disposed = true;
      _activeCancelToken?.cancel('disposed');
      _dio.close(force: true);
    });

    return const <String, DownloadTaskState>{};
  }

  Future<bool> enqueue(
    SearchResultItem item, {
    String? targetPlaylistId,
  }) async {
    final existingState = state[item.videoId];
    if (existingState != null && existingState.isActive) {
      return false;
    }

    final db = ref.read(appDatabaseProvider);
    final existingTrack = await (db.select(db.tracks)
          ..where((t) => t.id.equals(item.videoId)))
        .getSingleOrNull();
    if (_disposed) return false;
    if (existingTrack != null &&
        existingTrack.status == 'completed' &&
        existingTrack.localPath != null &&
        File(existingTrack.localPath!).existsSync()) {
      if (targetPlaylistId != null) {
        await _linkTrackToPlaylist(db, targetPlaylistId, item.videoId);
        if (!_disposed) ref.invalidate(foundationDiagnosticsProvider);
      }
      return false;
    }

    final settings = ref.read(appSettingsProvider);
    if (await _isBlockedByWifiOnly(settings)) {
      _setTask(
        item.videoId,
        DownloadTaskState(
          item: item,
          status: DownloadTaskStatus.failed,
          errorMessage: 'Solo Wi-Fi activo. Conéctate a Wi-Fi para descargar.',
        ),
      );
      return false;
    }

    _pendingQueue.add(
      _QueuedDownload(item: item, targetPlaylistId: targetPlaylistId),
    );
    _setTask(
      item.videoId,
      DownloadTaskState(item: item, status: DownloadTaskStatus.queued),
    );
    unawaited(_processQueue());
    return true;
  }


  Future<bool> _isBlockedByWifiOnly(AppSettings settings) async {
    final wifiOnly = await settings.getWifiOnlyDownloads();
    if (!wifiOnly) return false;
    final results = await Connectivity().checkConnectivity();
    return !results.contains(ConnectivityResult.wifi) &&
        !results.contains(ConnectivityResult.ethernet);
  }

  void cancel(String videoId) {
    if (_activeVideoId == videoId) {
      _activeCancelToken?.cancel('user_cancelled');
      return;
    }
    _pendingQueue.removeWhere((task) => task.item.videoId == videoId);
    _removeTask(videoId);
  }

  void dismiss(String videoId) {
    final current = state[videoId];
    if (current != null && !current.isActive) {
      _removeTask(videoId);
    }
  }

  Future<void> _processQueue() async {
    if (_isProcessing || _disposed) return;
    _isProcessing = true;

    try {
      while (_pendingQueue.isNotEmpty && !_disposed) {
        final task = _pendingQueue.removeFirst();
        if (!state.containsKey(task.item.videoId)) continue;

        _activeVideoId = task.item.videoId;
        final cancelToken = CancelToken();
        _activeCancelToken = cancelToken;

        try {
          await _executeDownload(task.item, task.targetPlaylistId, cancelToken);
        } finally {
          if (_activeVideoId == task.item.videoId) {
            _activeVideoId = null;
            _activeCancelToken = null;
          }
        }
      }
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _executeDownload(
    SearchResultItem item,
    String? targetPlaylistId,
    CancelToken cancelToken,
  ) async {
    final db = ref.read(appDatabaseProvider);
    final storage = ref.read(storageManagerProvider);
    final settings = ref.read(appSettingsProvider);
    final queryClient = ref.read(newPipeQueryClientProvider);

    if (await _isBlockedByWifiOnly(settings)) {
      _setTask(
        item.videoId,
        DownloadTaskState(
          item: item,
          status: DownloadTaskStatus.failed,
          errorMessage: 'Solo Wi-Fi activo. Conéctate a Wi-Fi para descargar.',
        ),
      );
      return;
    }

    await storage.ensureDirectories();
    final tmpDir = await storage.getTempDir();
    final libraryDir = await storage.getLibraryDir();
    final coversDir = await storage.getCoversDir();

    final partFile = File(p.join(tmpDir.path, '${item.videoId}.part'));
    final tempCoverFile =
        File(p.join(tmpDir.path, '${item.videoId}.cover.tmp'));

    int? downloadRowId;
    int retries = 0;

    try {
      _setTask(
        item.videoId,
        DownloadTaskState(item: item, status: DownloadTaskStatus.resolving),
      );

      await db.into(db.tracks).insertOnConflictUpdate(
            TracksCompanion.insert(
              id: item.videoId,
              title: item.title,
              artist: item.artist,
              durationMs: Value(item.durationMs),
              status: const Value('downloading'),
            ),
          );

      downloadRowId = await db.into(db.downloads).insert(
            DownloadsCompanion.insert(
              trackId: item.videoId,
              targetPlaylistId: Value(targetPlaylistId),
              state: const Value('downloading'),
            ),
          );

      final preferredCodec = await settings.getPreferredCodec();
      var stream = await queryClient.resolveAudioStream(
        item.url,
        preferredCodec: preferredCodec,
      );
      _throwIfCancelled(cancelToken);

      final effectiveDurationMs =
          stream.durationMs > 0 ? stream.durationMs : item.durationMs;
      final estimatedBytes = stream.bitrateKbps > 0 && effectiveDurationMs > 0
          ? ((stream.bitrateKbps * 1000 / 8) * (effectiveDurationMs / 1000))
              .round()
          : 0;
      if (estimatedBytes > 0) {
        await _assertStorageAllowed(storage, estimatedBytes);
      }

      if (await partFile.exists()) {
        await partFile.delete();
      }

      var downloaded = 0;
      var totalBytes = -1;
      var checkedExactSize = false;
      var lastUiEmitMs = 0;
      var lastDbEmitMs = 0;

      while (true) {
        _throwIfCancelled(cancelToken);

        _setTask(
          item.videoId,
          DownloadTaskState(
            item: item,
            status: DownloadTaskStatus.downloading,
            receivedBytes: downloaded,
            totalBytes: totalBytes,
            retryCount: retries,
          ),
        );

        final rangeEnd = downloaded + _chunkSize - 1;
        Response<ResponseBody>? response;

        try {
          response = await _dio.get<ResponseBody>(
            stream.streamUrl,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              validateStatus: (status) => status != null && status < 500,
              headers: <String, Object>{
                'Range': 'bytes=$downloaded-$rangeEnd',
              },
            ),
          );
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) rethrow;
          retries++;
          if (retries > _maxRetries) {
            throw Exception(_friendlyDioError(e));
          }
          await _waitBackoff(item, downloaded, totalBytes, retries, cancelToken);
          continue;
        }

        final statusCode = response.statusCode ?? 0;

        if (statusCode == 403 || statusCode == 410 || statusCode == 404) {
          await _abortStreamQuietly(response.data);
          retries++;
          if (retries > _maxRetries) {
            throw Exception(
              'YouTube rechazó la descarga (HTTP $statusCode) tras $_maxRetries intentos.',
            );
          }
          _setTask(
            item.videoId,
            DownloadTaskState(
              item: item,
              status: DownloadTaskStatus.retrying,
              receivedBytes: downloaded,
              totalBytes: totalBytes,
              retryCount: retries,
            ),
          );
          await _updateDownloadRow(
            db,
            downloadRowId,
            state: 'downloading',
            bytesDownloaded: downloaded,
            totalBytes: totalBytes,
            retryCount: retries,
          );
          await Future<void>.delayed(Duration(milliseconds: 500 * retries));
          _throwIfCancelled(cancelToken);

          final freshStream = await queryClient.resolveAudioStream(
            item.url,
            preferredCodec: preferredCodec,
          );
          if (freshStream.ext != stream.ext ||
              freshStream.codec != stream.codec) {
            if (await partFile.exists()) await partFile.delete();
            downloaded = 0;
            totalBytes = -1;
            checkedExactSize = false;
          }
          stream = freshStream;
          continue;
        }

        if (statusCode == 416 && downloaded > 0) {
          await _abortStreamQuietly(response.data);
          break;
        }

        if (statusCode == 429 || statusCode >= 500) {
          await _abortStreamQuietly(response.data);
          retries++;
          if (retries > _maxRetries) {
            throw Exception('El servidor devolvió HTTP $statusCode.');
          }
          await _waitBackoff(item, downloaded, totalBytes, retries, cancelToken);
          continue;
        }

        if (statusCode != 206 && statusCode != 200) {
          await _abortStreamQuietly(response.data);
          throw Exception('Respuesta HTTP inesperada ($statusCode).');
        }

        final headerTotal = _parseTotalLength(response.headers, statusCode);
        if (headerTotal > 0) {
          if (totalBytes > 0 && headerTotal != totalBytes) {
            if (await partFile.exists()) await partFile.delete();
            downloaded = 0;
            checkedExactSize = false;
          }
          totalBytes = headerTotal;
        }

        if (!checkedExactSize && totalBytes > 0) {
          try {
            await _assertStorageAllowed(storage, totalBytes);
            checkedExactSize = true;
          } catch (_) {
            await _abortStreamQuietly(response.data);
            rethrow;
          }
        }

        final body = response.data;
        if (body == null) {
          throw Exception('Respuesta vacía descargando el audio.');
        }

        final restartFromZero = statusCode == 200 && downloaded > 0;
        if (restartFromZero) {
          downloaded = 0;
        }

        final mode = (downloaded == 0 || restartFromZero)
            ? FileMode.write
            : FileMode.writeOnlyAppend;
        final raf = await partFile.open(mode: mode);
        var chunkRead = 0;

        try {
          await for (final chunk in body.stream) {
            _throwIfCancelled(cancelToken);
            await raf.writeFrom(chunk);
            downloaded += chunk.length;
            chunkRead += chunk.length;

            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastUiEmitMs >= 150 ||
                (totalBytes > 0 && downloaded >= totalBytes)) {
              lastUiEmitMs = now;
              _setTask(
                item.videoId,
                DownloadTaskState(
                  item: item,
                  status: DownloadTaskStatus.downloading,
                  receivedBytes: downloaded,
                  totalBytes: totalBytes,
                  retryCount: retries,
                ),
              );
            }
            if (now - lastDbEmitMs >= 750) {
              lastDbEmitMs = now;
              unawaited(
                _updateDownloadRow(
                  db,
                  downloadRowId,
                  state: 'downloading',
                  bytesDownloaded: downloaded,
                  totalBytes: totalBytes,
                  retryCount: retries,
                ),
              );
            }
          }
          await raf.flush();
        } finally {
          await raf.close();
        }

        if (statusCode == 200) {
          break;
        }
        if (totalBytes > 0 && downloaded >= totalBytes) {
          break;
        }
        if (chunkRead == 0) {
          if (totalBytes <= 0) break;
          retries++;
          if (retries > _maxRetries) {
            throw Exception('Descarga interrumpida antes de completarse.');
          }
          await _waitBackoff(item, downloaded, totalBytes, retries, cancelToken);
        }
      }

      _throwIfCancelled(cancelToken);

      final actualSize = await partFile.exists() ? await partFile.length() : 0;
      if (actualSize <= 0 || (totalBytes > 0 && actualSize != totalBytes)) {
        throw Exception('El archivo descargado está incompleto.');
      }

      final targetPath = p.join(libraryDir.path, '${item.videoId}.${stream.ext}');
      final targetFile = File(targetPath);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetPath);

      final coverUrl = stream.thumbnailUrl ?? item.thumbnailUrl;
      String? savedCoverPath;
      if (coverUrl != null && coverUrl.isNotEmpty) {
        savedCoverPath = await _downloadCover(
          coverUrl,
          tempCoverFile,
          File(p.join(coversDir.path, '${item.videoId}.jpg')),
          cancelToken,
        );
      }

      final finalTitle = stream.title.isNotEmpty ? stream.title : item.title;
      final finalArtist = stream.artist.isNotEmpty ? stream.artist : item.artist;

      await db.into(db.tracks).insertOnConflictUpdate(
            TracksCompanion.insert(
              id: item.videoId,
              title: finalTitle,
              artist: finalArtist,
              durationMs: Value(effectiveDurationMs),
              localPath: Value(targetPath),
              coverPath: Value(savedCoverPath),
              codec: Value(stream.codec),
              bitrateKbps: Value(stream.bitrateKbps),
              fileSizeBytes: Value(actualSize),
              status: const Value('completed'),
            ),
          );

      if (targetPlaylistId != null) {
        await _linkTrackToPlaylist(db, targetPlaylistId, item.videoId);
      }

      await _updateDownloadRow(
        db,
        downloadRowId,
        state: 'completed',
        bytesDownloaded: actualSize,
        totalBytes: actualSize,
        retryCount: retries,
      );

      if (!_disposed) {
        ref.invalidate(foundationDiagnosticsProvider);
        _setTask(
          item.videoId,
          DownloadTaskState(
            item: item,
            status: DownloadTaskStatus.completed,
            receivedBytes: actualSize,
            totalBytes: actualSize,
            retryCount: retries,
          ),
        );
      }
    } on DioException catch (e) {
      await _cleanupTempFiles(partFile, tempCoverFile);
      if (CancelToken.isCancel(e)) {
        await _cleanupCancelledDb(db, item.videoId);
        _removeTask(item.videoId);
        return;
      }
      await _recordFailure(
        db,
        item,
        downloadRowId,
        _friendlyDioError(e),
        retries,
      );
    } on _StorageAbortException catch (e) {
      await _cleanupTempFiles(partFile, tempCoverFile);
      await _recordFailure(db, item, downloadRowId, e.message, retries);
    } catch (e) {
      await _cleanupTempFiles(partFile, tempCoverFile);
      if (cancelToken.isCancelled) {
        await _cleanupCancelledDb(db, item.videoId);
        _removeTask(item.videoId);
        return;
      }
      await _recordFailure(db, item, downloadRowId, formatUserError(e), retries);
    }
  }

  Future<void> _linkTrackToPlaylist(
    AppDatabase db,
    String playlistId,
    String videoId,
  ) async {
    await db.transaction(() async {
      final existing = await (db.select(db.playlistTracks)
            ..where(
              (pt) =>
                  pt.playlistId.equals(playlistId) & pt.trackId.equals(videoId),
            ))
          .getSingleOrNull();
      if (existing == null) {
        final rows = await (db.select(db.playlistTracks)
              ..where((pt) => pt.playlistId.equals(playlistId)))
            .get();
        var maxPos = -1;
        for (final row in rows) {
          if (row.position > maxPos) maxPos = row.position;
        }
        await db.into(db.playlistTracks).insertOnConflictUpdate(
              PlaylistTracksCompanion.insert(
                playlistId: playlistId,
                trackId: videoId,
                position: Value(maxPos + 1),
              ),
            );
      }

      await (db.update(db.playlistRemoteItems)
            ..where(
              (r) =>
                  r.playlistId.equals(playlistId) & r.videoId.equals(videoId),
            ))
          .write(
        const PlaylistRemoteItemsCompanion(state: Value('downloaded')),
      );
    });
  }

  Future<void> _assertStorageAllowed(
    StorageManager storage,
    int requiredBytes,
  ) async {
    final check = await storage.canDownloadBytes(requiredBytes);
    if (check.status == StorageCheckStatus.limitExceeded) {
      final limitMb = StorageManager.formatBytes(check.snapshot.limitBytes);
      throw _StorageAbortException(
        'Límite de Onda alcanzado ($limitMb). Libera canciones o amplía el límite en Ajustes.',
      );
    }
    if (check.status == StorageCheckStatus.lowDeviceSpace) {
      final margin = StorageManager.formatBytes(AppSettings.minFreeDeviceBytes);
      throw _StorageAbortException(
        'Espacio insuficiente en el Pixel 9a (Onda mantiene $margin libres).',
      );
    }
  }

  Future<String?> _downloadCover(
    String url,
    File tempFile,
    File targetFile,
    CancelToken cancelToken,
  ) async {
    try {
      final res = await _dio.get<List<int>>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      final bytes = res.data;
      if (res.statusCode != 200 || bytes == null || bytes.isEmpty) return null;

      await tempFile.writeAsBytes(bytes, flush: true);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tempFile.rename(targetFile.path);
      return targetFile.path;
    } catch (_) {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      return null;
    }
  }

  Future<void> _waitBackoff(
    SearchResultItem item,
    int downloaded,
    int totalBytes,
    int retries,
    CancelToken cancelToken,
  ) async {
    _setTask(
      item.videoId,
      DownloadTaskState(
        item: item,
        status: DownloadTaskStatus.retrying,
        receivedBytes: downloaded,
        totalBytes: totalBytes,
        retryCount: retries,
      ),
    );
    await Future<void>.delayed(Duration(milliseconds: 600 * retries));
    _throwIfCancelled(cancelToken);
  }

  Future<void> _recordFailure(
    AppDatabase db,
    SearchResultItem item,
    int? downloadRowId,
    String rawMessage,
    int retries,
  ) async {
    final message = formatUserError(rawMessage);
    await (db.update(db.tracks)
          ..where(
            (t) => t.id.equals(item.videoId) & t.status.isNotValue('completed'),
          ))
        .write(const TracksCompanion(status: Value('failed')));

    if (downloadRowId != null) {
      await _updateDownloadRow(
        db,
        downloadRowId,
        state: 'failed',
        errorMessage: message,
        retryCount: retries,
      );
    }

    _setTask(
      item.videoId,
      DownloadTaskState(
        item: item,
        status: DownloadTaskStatus.failed,
        retryCount: retries,
        errorMessage: message,
      ),
    );
  }

  Future<void> _cleanupCancelledDb(AppDatabase db, String videoId) async {
    await (db.delete(db.tracks)
          ..where((t) => t.id.equals(videoId) & t.status.isNotValue('completed')))
        .go();
  }

  Future<void> _updateDownloadRow(
    AppDatabase db,
    int? rowId, {
    required String state,
    int? bytesDownloaded,
    int? totalBytes,
    int? retryCount,
    String? errorMessage,
  }) async {
    if (rowId == null) return;
    await (db.update(db.downloads)..where((d) => d.id.equals(rowId))).write(
      DownloadsCompanion(
        state: Value(state),
        bytesDownloaded: bytesDownloaded != null
            ? Value(bytesDownloaded)
            : const Value.absent(),
        totalBytes:
            totalBytes != null ? Value(totalBytes) : const Value.absent(),
        retryCount:
            retryCount != null ? Value(retryCount) : const Value.absent(),
        errorMessage: Value(errorMessage),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> _cleanupTempFiles(File partFile, File tempCoverFile) async {
    if (await partFile.exists()) {
      await partFile.delete();
    }
    if (await tempCoverFile.exists()) {
      await tempCoverFile.delete();
    }
  }

  Future<void> _abortStreamQuietly(ResponseBody? body) async {
    if (body == null) return;
    try {
      final sub = body.stream.listen((_) {});
      await sub.cancel();
    } catch (_) {}
  }

  int _parseTotalLength(Headers headers, int statusCode) {
    if (statusCode == 206) {
      final range = headers.value('content-range');
      if (range != null && range.contains('/')) {
        final raw = range.split('/').last.trim();
        if (raw != '*') {
          return int.tryParse(raw) ?? -1;
        }
      }
    }
    final len = headers.value('content-length');
    return len != null ? (int.tryParse(len) ?? -1) : -1;
  }

  String _friendlyDioError(DioException e) {
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout =>
        'Tiempo de espera agotado. Comprueba tu conexión.',
      DioExceptionType.connectionError =>
        'Sin conexión a Internet durante la descarga.',
      _ => e.message ?? 'Error de red descargando el audio.',
    };
  }

  void _throwIfCancelled(CancelToken cancelToken) {
    if (cancelToken.isCancelled || _disposed) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: ''),
        reason: 'user_cancelled',
      );
    }
  }

  void _setTask(String videoId, DownloadTaskState task) {
    if (_disposed) return;
    state = <String, DownloadTaskState>{
      ...state,
      videoId: task,
    };
  }

  void _removeTask(String videoId) {
    if (_disposed || !state.containsKey(videoId)) return;
    final next = Map<String, DownloadTaskState>.from(state)..remove(videoId);
    state = next;
  }
}
