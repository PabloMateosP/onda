import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import '../../core/storage/storage_manager.dart';
import '../playlists/playlist_repository.dart';

typedef _JsonMap = Map<String, Object?>;
typedef _AnyMap = Map<dynamic, dynamic>;

class ExportResult {
  const ExportResult({
    required this.exported,
    required this.skipped,
    required this.failed,
    required this.directory,
    this.lastError,
  });

  final int exported;
  final int skipped;
  final int failed;
  final String directory;
  final String? lastError;
}

class AudioImportResult {
  const AudioImportResult({
    required this.imported,
    required this.skipped,
    required this.failed,
    required this.linkedToPlaylists,
    this.lastError,
  });

  final int imported;
  final int skipped;
  final int failed;
  final int linkedToPlaylists;
  final String? lastError;
}

class BackupRestoreResult {
  const BackupRestoreResult({
    required this.playlistsImported,
    required this.playlistsUpdated,
    required this.tracksLinkedLocal,
    required this.pendingAdded,
  });

  final int playlistsImported;
  final int playlistsUpdated;
  final int tracksLinkedLocal;
  final int pendingAdded;
}

class FullBackupResult {
  const FullBackupResult({
    required this.saved,
    required this.filesAdded,
    required this.missingFiles,
    required this.bytesWritten,
  });

  final bool saved;
  final int filesAdded;
  final int missingFiles;
  final int bytesWritten;
}

class FullRestoreResult {
  const FullRestoreResult({
    required this.tracksRestored,
    required this.playlistsImported,
    required this.playlistsUpdated,
    required this.pendingAdded,
    required this.missingAudio,
  });

  final int tracksRestored;
  final int playlistsImported;
  final int playlistsUpdated;
  final int pendingAdded;
  final int missingAudio;
}

final backupExportServiceProvider = Provider<BackupExportService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final storage = ref.watch(storageManagerProvider);
  return BackupExportService(db, storage, PlaylistRepository(db, storage));
});

class BackupExportService {
  BackupExportService(this._db, this._storage, this._playlistRepo);

  static const MethodChannel _channel = MethodChannel('com.pablo.onda/export');

  final AppDatabase _db;
  final StorageManager _storage;
  final PlaylistRepository _playlistRepo;

  Future<ExportResult> exportAllTracks() async {
    final rows = await (_db.select(_db.tracks)
          ..where(
            (t) => t.status.equals('completed') & t.localPath.isNotNull(),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.artist),
            (t) => OrderingTerm.asc(t.title),
          ]))
        .get();

    if (rows.isEmpty) {
      return const ExportResult(
        exported: 0,
        skipped: 0,
        failed: 0,
        directory: 'Music/Onda',
      );
    }

    final payload = rows.map((track) {
      final localPath = track.localPath!;
      var ext = p.extension(localPath).replaceFirst('.', '').toLowerCase();
      if (ext.isEmpty) ext = track.codec.toLowerCase();
      return <String, Object?>{
        'localPath': localPath,
        'title': track.title,
        'artist': track.artist,
        'ext': ext,
      };
    }).toList(growable: false);

    final raw = await _channel.invokeMapMethod<String, Object?>(
      'exportTracks',
      <String, Object?>{'tracks': payload},
    );

    return ExportResult(
      exported: (raw?['exported'] as num?)?.toInt() ?? 0,
      skipped: (raw?['skipped'] as num?)?.toInt() ?? 0,
      failed: (raw?['failed'] as num?)?.toInt() ?? 0,
      directory: (raw?['directory'] as String?) ?? 'Music/Onda',
      lastError: raw?['lastError'] as String?,
    );
  }

  Future<AudioImportResult?> importAudioFiles() async {
    return _importAudioWithMethod('importAudioFiles');
  }

  Future<AudioImportResult?> importAudioFolder() async {
    return _importAudioWithMethod('importAudioFolder');
  }

  Future<AudioImportResult?> _importAudioWithMethod(String methodName) async {
    await _storage.ensureDirectories();
    final libraryDir = await _storage.getLibraryDir();

    final raw = await _channel.invokeMapMethod<String, Object?>(
      methodName,
      <String, Object?>{'libraryDir': libraryDir.path},
    );
    if (raw == null || raw['cancelled'] == true) {
      return null;
    }

    final rawItems = raw['items'] as List<Object?>? ?? const <Object?>[];
    var skipped = (raw['skipped'] as num?)?.toInt() ?? 0;
    final failed = (raw['failed'] as num?)?.toInt() ?? 0;
    final lastError = raw['lastError'] as String?;

    var imported = 0;
    var linkedToPlaylists = 0;
    final touchedPlaylistIds = <String>{};
    final redundantPaths = <String>[];

    await _db.transaction(() async {
      final completedRows = await (_db.select(_db.tracks)
            ..where(
              (t) => t.status.equals('completed') & t.localPath.isNotNull(),
            ))
          .get();

      final completedIds = <String>{};
      final activePaths = <String>{};
      final matcher = _TrackMatcher();
      for (final track in completedRows) {
        final path = track.localPath;
        if (path != null && File(path).existsSync()) {
          completedIds.add(track.id);
          activePaths.add(path);
          matcher.add(track.id, track.artist, track.title);
        }
      }

      final playlists = await _db.select(_db.playlists).get();
      final playlistHasSource = <String, bool>{
        for (final pl in playlists)
          pl.id: pl.sourcePlaylistId != null && pl.sourcePlaylistId!.isNotEmpty,
      };

      final remoteRows = await _db.select(_db.playlistRemoteItems).get();
      final remoteByVideoId = <String, List<PlaylistRemoteItem>>{};
      final remoteMatcher = _TrackMatcher();
      for (final r in remoteRows) {
        if (r.state == 'ignored') continue;
        remoteByVideoId.putIfAbsent(r.videoId, () => []).add(r);
        if (!completedIds.contains(r.videoId)) {
          remoteMatcher.add(r.videoId, r.artist, r.title);
        }
      }

      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        final rawId = (rawItem['id'] as String?)?.trim() ?? '';
        final localPath = (rawItem['localPath'] as String?)?.trim() ?? '';
        final title = (rawItem['title'] as String?)?.trim() ?? '';
        final artist = (rawItem['artist'] as String?)?.trim().isNotEmpty == true
            ? (rawItem['artist'] as String).trim()
            : 'Desconocido';
        final durationMs = (rawItem['durationMs'] as num?)?.toInt() ?? 0;
        final codec = (rawItem['codec'] as String?)?.trim() ?? '';
        final bitrateKbps = (rawItem['bitrateKbps'] as num?)?.toInt() ?? 0;
        final fileSizeBytes = (rawItem['fileSizeBytes'] as num?)?.toInt() ?? 0;
        final alreadyOnDisk = rawItem['alreadyOnDisk'] == true;

        if (rawId.isEmpty ||
            localPath.isEmpty ||
            title.isEmpty ||
            !File(localPath).existsSync()) {
          skipped++;
          continue;
        }

        if (completedIds.contains(rawId) || activePaths.contains(localPath)) {
          skipped++;
          continue;
        }

        final existingMatchId = matcher.find(artist, title);
        if (existingMatchId != null) {
          if (!alreadyOnDisk && !activePaths.contains(localPath)) {
            redundantPaths.add(localPath);
          }
          skipped++;
          continue;
        }

        final matchedRemoteId = remoteMatcher.find(artist, title);
        final effectiveId = (matchedRemoteId != null &&
                !completedIds.contains(matchedRemoteId))
            ? matchedRemoteId
            : rawId;

        await _db.into(_db.tracks).insertOnConflictUpdate(
              TracksCompanion.insert(
                id: effectiveId,
                title: title,
                artist: artist,
                durationMs: Value(durationMs),
                localPath: Value(localPath),
                codec: Value(codec),
                bitrateKbps: Value(bitrateKbps),
                fileSizeBytes: Value(fileSizeBytes),
                status: const Value('completed'),
              ),
            );

        completedIds.add(effectiveId);
        activePaths.add(localPath);
        matcher.add(effectiveId, artist, title);
        imported++;

        if (matchedRemoteId != null) {
          final remoteHits =
              remoteByVideoId[matchedRemoteId] ?? const <PlaylistRemoteItem>[];
          for (final hit in remoteHits) {
            final existingLinks = await (_db.select(_db.playlistTracks)
                  ..where((pt) => pt.playlistId.equals(hit.playlistId)))
                .get();
            final alreadyLinked =
                existingLinks.any((pt) => pt.trackId == effectiveId);
            if (!alreadyLinked) {
              var maxPos = -1;
              for (final pt in existingLinks) {
                if (pt.position > maxPos) maxPos = pt.position;
              }
              await _db.into(_db.playlistTracks).insertOnConflictUpdate(
                    PlaylistTracksCompanion.insert(
                      playlistId: hit.playlistId,
                      trackId: effectiveId,
                      position: Value(maxPos + 1),
                    ),
                  );
              linkedToPlaylists++;
              touchedPlaylistIds.add(hit.playlistId);
            }

            if (playlistHasSource[hit.playlistId] == true) {
              await (_db.update(_db.playlistRemoteItems)
                    ..where(
                      (r) =>
                          r.playlistId.equals(hit.playlistId) &
                          r.videoId.equals(matchedRemoteId),
                    ))
                  .write(
                const PlaylistRemoteItemsCompanion(
                  state: Value('downloaded'),
                ),
              );
            } else {
              await (_db.delete(_db.playlistRemoteItems)
                    ..where(
                      (r) =>
                          r.playlistId.equals(hit.playlistId) &
                          r.videoId.equals(matchedRemoteId),
                    ))
                  .go();
            }
          }
        }
      }
    });

    for (final dupPath in redundantPaths) {
      try {
        final f = File(dupPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }

    for (final plId in touchedPlaylistIds) {
      await _playlistRepo.rebuildManifest(plId);
    }

    return AudioImportResult(
      imported: imported,
      skipped: skipped,
      failed: failed,
      linkedToPlaylists: linkedToPlaylists,
      lastError: lastError,
    );
  }

  Future<FullBackupResult> createFullBackupZip() async {
    final completedTracks = await (_db.select(_db.tracks)
          ..where(
            (t) => t.status.equals('completed') & t.localPath.isNotNull(),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();

    final exportedTracks = <_JsonMap>[];
    final filesPayload = <_JsonMap>[];

    for (final track in completedTracks) {
      final localPath = track.localPath;
      if (localPath == null || localPath.isEmpty) continue;
      final audioFile = File(localPath);
      if (!audioFile.existsSync()) continue;

      final safeId = _safeId(track.id);
      var audioExt = p.extension(localPath).replaceFirst('.', '').toLowerCase();
      if (audioExt.isEmpty) {
        audioExt = track.codec.isNotEmpty ? track.codec.toLowerCase() : 'webm';
      }
      final audioZipPath = 'audio/$safeId.$audioExt';
      filesPayload.add(<String, Object?>{
        'zipPath': audioZipPath,
        'localPath': localPath,
      });

      String? coverZipPath;
      final coverPath = track.coverPath;
      if (coverPath != null && coverPath.isNotEmpty) {
        final coverFile = File(coverPath);
        if (coverFile.existsSync()) {
          var coverExt =
              p.extension(coverPath).replaceFirst('.', '').toLowerCase();
          if (coverExt.isEmpty) coverExt = 'jpg';
          coverZipPath = 'covers/$safeId.$coverExt';
          filesPayload.add(<String, Object?>{
            'zipPath': coverZipPath,
            'localPath': coverPath,
          });
        }
      }

      exportedTracks.add(<String, Object?>{
        'id': track.id,
        'title': track.title,
        'artist': track.artist,
        'durationMs': track.durationMs,
        'codec': track.codec,
        'bitrateKbps': track.bitrateKbps,
        'fileSizeBytes': audioFile.lengthSync(),
        'unavailableOnSource': track.unavailableOnSource,
        'audioZipPath': audioZipPath,
        'coverZipPath': coverZipPath,
      });
    }

    final exportedPlaylists = await _buildExportedPlaylists();
    final now = DateTime.now();
    final dateTag =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final manifestJson = jsonEncode(
      <String, Object?>{
        'app': 'Onda',
        'schemaVersion': 2,
        'exportedAt': now.toUtc().toIso8601String(),
        'tracks': exportedTracks,
        'playlists': exportedPlaylists,
      },
    );

    final raw = await _channel.invokeMapMethod<String, Object?>(
      'createFullBackupZip',
      <String, Object?>{
        'manifestJson': manifestJson,
        'files': filesPayload,
        'fileName': 'onda_copia_completa_$dateTag.zip',
      },
    );

    return FullBackupResult(
      saved: raw?['saved'] == true,
      filesAdded: (raw?['filesAdded'] as num?)?.toInt() ?? 0,
      missingFiles: (raw?['missingFiles'] as num?)?.toInt() ?? 0,
      bytesWritten: (raw?['bytesWritten'] as num?)?.toInt() ?? 0,
    );
  }

  Future<FullRestoreResult?> restoreFullBackupZip() async {
    await _storage.ensureDirectories();
    final libraryDir = await _storage.getLibraryDir();
    final coversDir = await _storage.getCoversDir();

    final raw = await _channel.invokeMapMethod<String, Object?>(
      'restoreFullBackupZip',
      <String, Object?>{
        'libraryDir': libraryDir.path,
        'coversDir': coversDir.path,
      },
    );

    if (raw == null || raw['cancelled'] == true) {
      return null;
    }

    final manifestText = raw['manifestJson'] as String?;
    if (manifestText == null || manifestText.trim().isEmpty) {
      throw const FormatException(
        'La copia ZIP no contiene un manifest.json válido.',
      );
    }

    final decoded = jsonDecode(manifestText);
    if (decoded is! Map) {
      throw const FormatException('Formato de manifest.json no válido.');
    }

    final extractedAudio = _toStringMap(raw['extractedAudio']);
    final extractedCovers = _toStringMap(raw['extractedCovers']);

    var tracksRestored = 0;
    var missingAudio = 0;
    var playlistsImported = 0;
    var playlistsUpdated = 0;
    var pendingAdded = 0;
    final touchedPlaylistIds = <String>[];

    await _db.transaction(() async {
      final rawTracks = decoded['tracks'];
      if (rawTracks is List) {
        for (final rawTrack in rawTracks) {
          if (rawTrack is! Map) continue;
          final id = (rawTrack['id'] as String?)?.trim() ?? '';
          final title = (rawTrack['title'] as String?)?.trim() ?? '';
          final audioZipPath =
              (rawTrack['audioZipPath'] as String?)?.trim() ?? '';
          if (id.isEmpty || title.isEmpty || audioZipPath.isEmpty) continue;

          final localPath = extractedAudio[audioZipPath];
          if (localPath == null || !File(localPath).existsSync()) {
            missingAudio++;
            continue;
          }

          final coverZipPath = (rawTrack['coverZipPath'] as String?)?.trim();
          final coverPath = (coverZipPath != null && coverZipPath.isNotEmpty)
              ? extractedCovers[coverZipPath]
              : null;
          final validCoverPath =
              (coverPath != null && File(coverPath).existsSync())
                  ? coverPath
                  : null;

          final artist = (rawTrack['artist'] as String?)?.trim().isNotEmpty == true
              ? (rawTrack['artist'] as String).trim()
              : 'Desconocido';
          final durationMs = (rawTrack['durationMs'] as num?)?.toInt() ?? 0;
          final codec = (rawTrack['codec'] as String?)?.trim() ?? '';
          final bitrateKbps = (rawTrack['bitrateKbps'] as num?)?.toInt() ?? 0;
          final unavailable = rawTrack['unavailableOnSource'] == true;
          final fileSize = File(localPath).lengthSync();

          await _db.into(_db.tracks).insertOnConflictUpdate(
                TracksCompanion.insert(
                  id: id,
                  title: title,
                  artist: artist,
                  durationMs: Value(durationMs),
                  localPath: Value(localPath),
                  coverPath: Value(validCoverPath),
                  codec: Value(codec),
                  bitrateKbps: Value(bitrateKbps),
                  fileSizeBytes: Value(fileSize),
                  status: const Value('completed'),
                  unavailableOnSource: Value(unavailable),
                ),
              );
          tracksRestored++;
        }
      }

      final completedRows = await (_db.select(_db.tracks)
            ..where(
              (t) => t.status.equals('completed') & t.localPath.isNotNull(),
            ))
          .get();

      final rawPlaylists = decoded['playlists'];
      if (rawPlaylists is List) {
        final plStats = await _restorePlaylistsInsideTx(
          rawPlaylists: rawPlaylists,
          completedRows: completedRows,
          touchedPlaylistIds: touchedPlaylistIds,
        );
        playlistsImported = plStats.$1;
        playlistsUpdated = plStats.$2;
        pendingAdded = plStats.$4;
      }
    });

    for (final plId in touchedPlaylistIds) {
      await _playlistRepo.rebuildManifest(plId);
    }

    return FullRestoreResult(
      tracksRestored: tracksRestored,
      playlistsImported: playlistsImported,
      playlistsUpdated: playlistsUpdated,
      pendingAdded: pendingAdded,
      missingAudio: missingAudio,
    );
  }

  Future<bool> exportPlaylistsBackup() async {
    final exportedPlaylists = await _buildExportedPlaylists();
    final now = DateTime.now();
    final dateTag =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final jsonString = const JsonEncoder.withIndent('  ').convert(
      <String, Object?>{
        'app': 'Onda',
        'schemaVersion': 1,
        'exportedAt': now.toUtc().toIso8601String(),
        'playlists': exportedPlaylists,
      },
    );

    final saved = await _channel.invokeMethod<bool>(
      'saveBackupJson',
      <String, Object?>{
        'content': jsonString,
        'fileName': 'onda_backup_$dateTag.json',
      },
    );
    return saved == true;
  }

  Future<BackupRestoreResult?> importPlaylistsBackup() async {
    final rawText = await _channel.invokeMethod<String>('pickBackupJson');
    if (rawText == null || rawText.trim().isEmpty) return null;

    final decoded = jsonDecode(rawText);
    if (decoded is! Map || decoded['playlists'] is! List) {
      throw const FormatException(
        'El archivo JSON no tiene el formato de copia de Onda.',
      );
    }

    final rawPlaylists = decoded['playlists'] as List<Object?>;
    final touchedPlaylistIds = <String>[];
    var playlistsImported = 0;
    var playlistsUpdated = 0;
    var tracksLinkedLocal = 0;
    var pendingAdded = 0;

    await _db.transaction(() async {
      final completedRows = await (_db.select(_db.tracks)
            ..where(
              (t) => t.status.equals('completed') & t.localPath.isNotNull(),
            ))
          .get();

      final stats = await _restorePlaylistsInsideTx(
        rawPlaylists: rawPlaylists,
        completedRows: completedRows,
        touchedPlaylistIds: touchedPlaylistIds,
      );
      playlistsImported = stats.$1;
      playlistsUpdated = stats.$2;
      tracksLinkedLocal = stats.$3;
      pendingAdded = stats.$4;
    });

    await _storage.ensureDirectories();
    for (final plId in touchedPlaylistIds) {
      await _playlistRepo.rebuildManifest(plId);
    }

    return BackupRestoreResult(
      playlistsImported: playlistsImported,
      playlistsUpdated: playlistsUpdated,
      tracksLinkedLocal: tracksLinkedLocal,
      pendingAdded: pendingAdded,
    );
  }

  Future<List<_JsonMap>> _buildExportedPlaylists() async {
    final playlists = await (_db.select(_db.playlists)
          ..orderBy([(pl) => OrderingTerm.asc(pl.createdAt)]))
        .get();

    final exportedPlaylists = <_JsonMap>[];

    for (final pl in playlists) {
      final joined = await (_db.select(_db.playlistTracks).join([
        innerJoin(
          _db.tracks,
          _db.tracks.id.equalsExp(_db.playlistTracks.trackId),
        ),
      ])
            ..where(_db.playlistTracks.playlistId.equals(pl.id))
            ..orderBy([OrderingTerm.asc(_db.playlistTracks.position)]))
          .get();

      final remoteItems = await (_db.select(_db.playlistRemoteItems)
            ..where((r) => r.playlistId.equals(pl.id))
            ..orderBy([(r) => OrderingTerm.asc(r.discoveredAt)]))
          .get();

      final tracksList = <_JsonMap>[];
      final seenIds = <String>{};

      for (final row in joined) {
        final pt = row.readTable(_db.playlistTracks);
        final track = row.readTable(_db.tracks);
        seenIds.add(track.id);
        tracksList.add(<String, Object?>{
          'videoId': track.id,
          'url': 'https://www.youtube.com/watch?v=${track.id}',
          'title': track.title,
          'artist': track.artist,
          'durationMs': track.durationMs,
          'position': pt.position,
          'state': 'local',
        });
      }

      var nextPos = tracksList.length;
      for (final r in remoteItems) {
        if (seenIds.contains(r.videoId)) continue;
        tracksList.add(<String, Object?>{
          'videoId': r.videoId,
          'url': 'https://www.youtube.com/watch?v=${r.videoId}',
          'title': r.title,
          'artist': r.artist,
          'durationMs': r.durationMs,
          'position': nextPos++,
          'state': r.state,
        });
      }

      exportedPlaylists.add(<String, Object?>{
        'id': pl.id,
        'name': pl.name,
        'folderName': pl.folderName,
        'sourceUrl': pl.sourceUrl,
        'sourcePlaylistId': pl.sourcePlaylistId,
        'tracks': tracksList,
      });
    }

    return exportedPlaylists;
  }

  Future<(int, int, int, int)> _restorePlaylistsInsideTx({
    required List<Object?> rawPlaylists,
    required List<Track> completedRows,
    required List<String> touchedPlaylistIds,
  }) async {
    final completedIds = <String>{};
    final matcher = _TrackMatcher();
    for (final track in completedRows) {
      final path = track.localPath;
      if (path != null && File(path).existsSync()) {
        completedIds.add(track.id);
        matcher.add(track.id, track.artist, track.title);
      }
    }

    var playlistsImported = 0;
    var playlistsUpdated = 0;
    var tracksLinkedLocal = 0;
    var pendingAdded = 0;
    final baseTime = DateTime.now();

    for (final rawPl in rawPlaylists) {
      if (rawPl is! Map) continue;
      final name = (rawPl['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;

      final incomingId = (rawPl['id'] as String?)?.trim() ?? '';
      final sourceUrl = (rawPl['sourceUrl'] as String?)?.trim();
      final sourcePlaylistId = (rawPl['sourcePlaylistId'] as String?)?.trim();

      Playlist? existing;
      if (incomingId.isNotEmpty) {
        existing = await (_db.select(_db.playlists)
              ..where((pl) => pl.id.equals(incomingId)))
            .getSingleOrNull();
      }
      if (existing == null &&
          sourcePlaylistId != null &&
          sourcePlaylistId.isNotEmpty) {
        existing = await (_db.select(_db.playlists)
              ..where((pl) => pl.sourcePlaylistId.equals(sourcePlaylistId)))
            .getSingleOrNull();
      }

      late final String playlistId;
      final effectiveSourcePlaylistId =
          (sourcePlaylistId != null && sourcePlaylistId.isNotEmpty)
              ? sourcePlaylistId
              : existing?.sourcePlaylistId;

      if (existing == null) {
        playlistId = incomingId.isNotEmpty
            ? incomingId
            : 'local_${DateTime.now().millisecondsSinceEpoch}_${playlistsImported + 1}';
        final folderName = _sanitizeFolderName(name, playlistId);
        await _db.into(_db.playlists).insert(
              PlaylistsCompanion.insert(
                id: playlistId,
                name: name,
                folderName: folderName,
                sourceUrl: Value(
                  (sourceUrl != null && sourceUrl.isNotEmpty)
                      ? sourceUrl
                      : null,
                ),
                sourcePlaylistId: Value(effectiveSourcePlaylistId),
              ),
            );
        playlistsImported++;
      } else {
        playlistId = existing.id;
        await (_db.update(_db.playlists)
              ..where((pl) => pl.id.equals(playlistId)))
            .write(
          PlaylistsCompanion(
            name: Value(name),
            sourceUrl: Value(
              (sourceUrl != null && sourceUrl.isNotEmpty)
                  ? sourceUrl
                  : existing.sourceUrl,
            ),
            sourcePlaylistId: Value(effectiveSourcePlaylistId),
          ),
        );
        playlistsUpdated++;
      }

      touchedPlaylistIds.add(playlistId);

      final existingLinks = await (_db.select(_db.playlistTracks)
            ..where((pt) => pt.playlistId.equals(playlistId)))
          .get();
      final linkedIds = <String>{for (final pt in existingLinks) pt.trackId};
      var nextPos = -1;
      for (final pt in existingLinks) {
        if (pt.position > nextPos) nextPos = pt.position;
      }

      final existingRemote = await (_db.select(_db.playlistRemoteItems)
            ..where((r) => r.playlistId.equals(playlistId)))
          .get();
      final remoteIds = <String>{for (final r in existingRemote) r.videoId};

      final rawTracks = rawPl['tracks'];
      if (rawTracks is! List) continue;

      final sortableTracks = <_AnyMap>[
        for (final t in rawTracks)
          if (t is Map) t,
      ];
      sortableTracks.sort((a, b) {
        final pa = (a['position'] as num?)?.toInt() ?? 0;
        final pb = (b['position'] as num?)?.toInt() ?? 0;
        return pa.compareTo(pb);
      });

      final seenInPlaylist = <String>{};
      final hasRemoteSource =
          effectiveSourcePlaylistId != null && effectiveSourcePlaylistId.isNotEmpty;

      for (var i = 0; i < sortableTracks.length; i++) {
        final rawTrack = sortableTracks[i];
        final videoId = (rawTrack['videoId'] as String?)?.trim() ?? '';
        final title = (rawTrack['title'] as String?)?.trim() ?? '';
        if (videoId.isEmpty || title.isEmpty) continue;
        if (!seenInPlaylist.add(videoId)) continue;

        final artist = (rawTrack['artist'] as String?)?.trim() ?? '';
        final durationMs = (rawTrack['durationMs'] as num?)?.toInt() ?? 0;
        final state =
            (rawTrack['state'] as String?)?.trim() ?? 'pending_confirmation';

        final resolvedTrackId = completedIds.contains(videoId)
            ? videoId
            : matcher.find(artist, title);

        if (resolvedTrackId != null) {
          if (!linkedIds.contains(resolvedTrackId)) {
            nextPos++;
            await _db.into(_db.playlistTracks).insertOnConflictUpdate(
                  PlaylistTracksCompanion.insert(
                    playlistId: playlistId,
                    trackId: resolvedTrackId,
                    position: Value(nextPos),
                  ),
                );
            linkedIds.add(resolvedTrackId);
            tracksLinkedLocal++;
          }
          if (hasRemoteSource) {
            await _db.into(_db.playlistRemoteItems).insertOnConflictUpdate(
                  PlaylistRemoteItemsCompanion.insert(
                    playlistId: playlistId,
                    videoId: videoId,
                    title: title,
                    artist: Value(artist),
                    durationMs: Value(durationMs),
                    state: const Value('downloaded'),
                    discoveredAt: Value(baseTime.add(Duration(milliseconds: i))),
                  ),
                );
          } else if (remoteIds.contains(videoId)) {
            await (_db.delete(_db.playlistRemoteItems)
                  ..where(
                    (r) =>
                        r.playlistId.equals(playlistId) &
                        r.videoId.equals(videoId),
                  ))
                .go();
          }
        } else if (state == 'ignored') {
          await _db.into(_db.playlistRemoteItems).insertOnConflictUpdate(
                PlaylistRemoteItemsCompanion.insert(
                  playlistId: playlistId,
                  videoId: videoId,
                  title: title,
                  artist: Value(artist),
                  durationMs: Value(durationMs),
                  state: const Value('ignored'),
                  discoveredAt: Value(baseTime.add(Duration(milliseconds: i))),
                ),
              );
          remoteIds.add(videoId);
        } else {
          if (!remoteIds.contains(videoId)) {
            pendingAdded++;
          }
          await _db.into(_db.playlistRemoteItems).insertOnConflictUpdate(
                PlaylistRemoteItemsCompanion.insert(
                  playlistId: playlistId,
                  videoId: videoId,
                  title: title,
                  artist: Value(artist),
                  durationMs: Value(durationMs),
                  state: const Value('pending_confirmation'),
                  discoveredAt: Value(baseTime.add(Duration(milliseconds: i))),
                ),
              );
          remoteIds.add(videoId);
        }
      }
    }

    return (
      playlistsImported,
      playlistsUpdated,
      tracksLinkedLocal,
      pendingAdded,
    );
  }

  static Map<String, String> _toStringMap(Object? raw) {
    final result = <String, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final k = entry.key?.toString();
        final v = entry.value?.toString();
        if (k != null && v != null) {
          result[k] = v;
        }
      }
    }
    return result;
  }

  static String _safeId(String id) {
    final cleaned = id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.isEmpty ? 'track' : cleaned;
  }

  static String _sanitizeFolderName(String name, String id) {
    final cleaned = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final prefix = cleaned.isEmpty ? 'playlist' : cleaned;
    final trimmed = prefix.length > 32 ? prefix.substring(0, 32) : prefix;
    final suffix = id.length > 8 ? id.substring(id.length - 8) : id;
    return '${trimmed}_$suffix';
  }
}

class _TrackMatcher {
  final Map<String, String?> _byArtistTitle = {};
  final Map<String, String?> _byCombined = {};
  final Map<String, String?> _byUniqueTitle = {};

  static final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static String _norm(String value) {
    return value.toLowerCase().replaceAll(_nonWord, ' ').trim();
  }

  static String _normCombined(String artist, String title) {
    final a = _norm(artist);
    final t = _norm(title);
    if (a.isEmpty || a == 'desconocido') return t;
    return '$a $t'.trim();
  }

  static void _putUnique(Map<String, String?> map, String key, String id) {
    if (key.isEmpty) return;
    if (!map.containsKey(key)) {
      map[key] = id;
    } else if (map[key] != id) {
      map[key] = null;
    }
  }

  void add(String id, String artist, String title) {
    final a = _norm(artist);
    final t = _norm(title);
    if (t.isEmpty) return;
    if (a.isNotEmpty && a != 'desconocido') {
      _putUnique(_byArtistTitle, '$a|$t', id);
    }
    _putUnique(_byCombined, _normCombined(artist, title), id);
    if (t.length >= 3) {
      _putUnique(_byUniqueTitle, t, id);
    }
  }

  String? find(String artist, String title) {
    final a = _norm(artist);
    final t = _norm(title);
    if (t.isEmpty) return null;
    if (a.isNotEmpty && a != 'desconocido') {
      final exact = _byArtistTitle['$a|$t'];
      if (exact != null) return exact;
    }
    final combined = _byCombined[_normCombined(artist, title)];
    if (combined != null) return combined;
    if (t.length >= 3) {
      return _byUniqueTitle[t];
    }
    return null;
  }
}
