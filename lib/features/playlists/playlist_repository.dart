import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../../core/db/app_database.dart';
import '../../core/storage/storage_manager.dart';
import '../search/models/search_result.dart';
import 'models/remote_playlist.dart';

typedef TrackList = List<Track>;
typedef RemoteItemList = List<PlaylistRemoteItem>;
typedef PlaylistSummaryList = List<PlaylistSummary>;

class PlaylistRepository {
  PlaylistRepository(this._db, this._storage);

  final AppDatabase _db;
  final StorageManager _storage;
  static int _idCounter = 0;

  Stream<PlaylistSummaryList> watchPlaylistSummaries() {
    final countsQuery = _db.customSelect(
      '''
      SELECT
        p.id AS id,
        (SELECT COUNT(*) FROM playlist_tracks pt
           INNER JOIN tracks t ON t.id = pt.track_id
           WHERE pt.playlist_id = p.id
             AND t.status = 'completed'
             AND t.local_path IS NOT NULL) AS track_count,
        (SELECT COUNT(*) FROM playlist_remote_items r
           WHERE r.playlist_id = p.id
             AND r.state = 'pending_confirmation') AS pending_count
      FROM playlists p
      ''',
      readsFrom: {
        _db.playlists,
        _db.playlistTracks,
        _db.playlistRemoteItems,
        _db.tracks,
      },
    );

    return countsQuery.watch().asyncMap((rows) async {
      final trackCounts = <String, int>{};
      final pendingCounts = <String, int>{};
      for (final row in rows) {
        final id = row.read<String>('id');
        trackCounts[id] = row.read<int>('track_count');
        pendingCounts[id] = row.read<int>('pending_count');
      }

      final playlists = await (_db.select(_db.playlists)
            ..orderBy([(pl) => OrderingTerm.desc(pl.createdAt)]))
          .get();

      return playlists
          .map(
            (pl) => PlaylistSummary(
              id: pl.id,
              name: pl.name,
              folderName: pl.folderName,
              trackCount: trackCounts[pl.id] ?? 0,
              pendingCount: pendingCounts[pl.id] ?? 0,
              sourceUrl: pl.sourceUrl,
              sourcePlaylistId: pl.sourcePlaylistId,
              lastSyncedAt: pl.lastSyncedAt,
            ),
          )
          .toList(growable: false);
    });
  }

  Stream<Playlist?> watchPlaylist(String playlistId) {
    final query = _db.select(_db.playlists)
      ..where((pl) => pl.id.equals(playlistId));
    return query.watchSingleOrNull();
  }

  Stream<TrackList> watchPlaylistTracks(String playlistId) {
    final query = _db.select(_db.playlistTracks).join([
      innerJoin(
        _db.tracks,
        _db.tracks.id.equalsExp(_db.playlistTracks.trackId),
      ),
    ])
      ..where(
        _db.playlistTracks.playlistId.equals(playlistId) &
            _db.tracks.status.equals('completed') &
            _db.tracks.localPath.isNotNull(),
      )
      ..orderBy([OrderingTerm.asc(_db.playlistTracks.position)]);

    return query.watch().map(
          (rows) => rows.map((row) => row.readTable(_db.tracks)).toList(),
        );
  }

  Stream<RemoteItemList> watchPendingRemoteItems(String playlistId) {
    final query = _db.select(_db.playlistRemoteItems)
      ..where(
        (r) =>
            r.playlistId.equals(playlistId) &
            r.state.equals('pending_confirmation'),
      )
      ..orderBy([(r) => OrderingTerm.asc(r.discoveredAt)]);
    return query.watch();
  }

  Future<String> createLocalPlaylist(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) {
      throw ArgumentError('El nombre de la playlist no puede estar vacío.');
    }

    final id = _nextLocalId();
    final folderName = _sanitizeFolderName(name, id);

    await _db.into(_db.playlists).insert(
          PlaylistsCompanion.insert(
            id: id,
            name: name,
            folderName: folderName,
          ),
        );
    await rebuildManifest(id);
    return id;
  }

  Future<void> renamePlaylist(String playlistId, String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) return;
    await (_db.update(_db.playlists)..where((pl) => pl.id.equals(playlistId)))
        .write(PlaylistsCompanion(name: Value(name)));
    await rebuildManifest(playlistId);
  }

  Future<void> deletePlaylist(String playlistId) async {
    final existing = await (_db.select(_db.playlists)
          ..where((pl) => pl.id.equals(playlistId)))
        .getSingleOrNull();
    if (existing == null) return;

    await (_db.delete(_db.playlists)..where((pl) => pl.id.equals(playlistId)))
        .go();

    try {
      final playlistsDir = await _storage.getPlaylistsDir();
      final folder = Directory(p.join(playlistsDir.path, existing.folderName));
      if (await folder.exists()) {
        await folder.delete(recursive: true);
      }
    } catch (_) {}
  }

  Future<bool> addTrackToPlaylist(String playlistId, String trackId) async {
    var added = false;
    await _db.transaction(() async {
      final existing = await (_db.select(_db.playlistTracks)
            ..where(
              (pt) =>
                  pt.playlistId.equals(playlistId) & pt.trackId.equals(trackId),
            ))
          .getSingleOrNull();
      if (existing != null) return;

      final rows = await (_db.select(_db.playlistTracks)
            ..where((pt) => pt.playlistId.equals(playlistId)))
          .get();
      var maxPos = -1;
      for (final row in rows) {
        if (row.position > maxPos) maxPos = row.position;
      }

      await _db.into(_db.playlistTracks).insert(
            PlaylistTracksCompanion.insert(
              playlistId: playlistId,
              trackId: trackId,
              position: Value(maxPos + 1),
            ),
          );
      added = true;
    });

    if (added) {
      await rebuildManifest(playlistId);
    }
    return added;
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId,
  ) async {
    await _db.transaction(() async {
      await (_db.delete(_db.playlistTracks)
            ..where(
              (pt) =>
                  pt.playlistId.equals(playlistId) & pt.trackId.equals(trackId),
            ))
          .go();

      final remaining = await (_db.select(_db.playlistTracks)
            ..where((pt) => pt.playlistId.equals(playlistId))
            ..orderBy([(pt) => OrderingTerm.asc(pt.position)]))
          .get();

      await _db.batch((batch) {
        for (var i = 0; i < remaining.length; i++) {
          final item = remaining[i];
          if (item.position == i) continue;
          batch.update(
            _db.playlistTracks,
            PlaylistTracksCompanion(position: Value(i)),
            where: (pt) =>
                pt.playlistId.equals(playlistId) &
                pt.trackId.equals(item.trackId),
          );
        }
      });
    });

    await rebuildManifest(playlistId);
  }

  Future<void> reorderTracks(String playlistId, TrackList reordered) async {
    await _db.batch((batch) {
      for (var i = 0; i < reordered.length; i++) {
        final trackId = reordered[i].id;
        batch.update(
          _db.playlistTracks,
          PlaylistTracksCompanion(position: Value(i)),
          where: (pt) =>
              pt.playlistId.equals(playlistId) & pt.trackId.equals(trackId),
        );
      }
    });

    await rebuildManifest(playlistId);
  }

  Future<PlaylistSyncResult> importOrSyncRemotePlaylist(
    RemotePlaylistInfo remote, {
    String? existingPlaylistId,
  }) async {
    Playlist? target;
    if (existingPlaylistId != null) {
      target = await (_db.select(_db.playlists)
            ..where((pl) => pl.id.equals(existingPlaylistId)))
          .getSingleOrNull();
    }
    target ??= await (_db.select(_db.playlists)
          ..where((pl) => pl.sourcePlaylistId.equals(remote.playlistId)))
        .getSingleOrNull();

    final now = DateTime.now();
    late final String playlistId;
    late final String playlistName;

    if (target == null) {
      playlistId = 'yt_${remote.playlistId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';
      playlistName = remote.title;
      final folderName = _sanitizeFolderName(playlistName, playlistId);

      await _db.into(_db.playlists).insertOnConflictUpdate(
            PlaylistsCompanion.insert(
              id: playlistId,
              name: playlistName,
              folderName: folderName,
              sourceUrl: Value(remote.sourceUrl),
              sourcePlaylistId: Value(remote.playlistId),
              lastSyncedAt: Value(now),
            ),
          );
    } else {
      playlistId = target.id;
      playlistName = target.name;
      await (_db.update(_db.playlists)..where((pl) => pl.id.equals(playlistId)))
          .write(
        PlaylistsCompanion(
          sourceUrl: Value(remote.sourceUrl),
          sourcePlaylistId: Value(remote.playlistId),
          lastSyncedAt: Value(now),
        ),
      );
    }

    var autoLinked = 0;
    var newPending = 0;
    var markedUnavailable = 0;
    var restoredAvailable = 0;

    await _db.transaction(() async {
      final completedRows = await (_db.select(_db.tracks)
            ..where(
              (t) => t.status.equals('completed') & t.localPath.isNotNull(),
            ))
          .get();
      final completedIds = <String>{for (final t in completedRows) t.id};
      final unavailableIds = <String>{
        for (final t in completedRows)
          if (t.unavailableOnSource) t.id,
      };

      final existingLinks = await (_db.select(_db.playlistTracks)
            ..where((pt) => pt.playlistId.equals(playlistId)))
          .get();
      final linkedIds = <String>{for (final pt in existingLinks) pt.trackId};
      var nextPos = -1;
      for (final pt in existingLinks) {
        if (pt.position > nextPos) nextPos = pt.position;
      }

      final existingRemoteRows = await (_db.select(_db.playlistRemoteItems)
            ..where((r) => r.playlistId.equals(playlistId)))
          .get();
      final remoteStateByVideo = <String, String>{
        for (final r in existingRemoteRows) r.videoId: r.state,
      };

      final presentRemoteIds = <String>{};

      for (final item in remote.items) {
        final videoId = item.videoId;
        if (!presentRemoteIds.add(videoId)) continue;

        final prevState = remoteStateByVideo[videoId];

        if (completedIds.contains(videoId)) {
          if (unavailableIds.contains(videoId)) {
            await (_db.update(_db.tracks)..where((t) => t.id.equals(videoId)))
                .write(const TracksCompanion(unavailableOnSource: Value(false)));
            restoredAvailable++;
          }

          if (!linkedIds.contains(videoId)) {
            nextPos++;
            await _db.into(_db.playlistTracks).insertOnConflictUpdate(
                  PlaylistTracksCompanion.insert(
                    playlistId: playlistId,
                    trackId: videoId,
                    position: Value(nextPos),
                  ),
                );
            linkedIds.add(videoId);
            autoLinked++;
          }

          await _db.into(_db.playlistRemoteItems).insertOnConflictUpdate(
                PlaylistRemoteItemsCompanion.insert(
                  playlistId: playlistId,
                  videoId: videoId,
                  title: item.title,
                  artist: Value(item.artist),
                  durationMs: Value(item.durationMs),
                  state: const Value('downloaded'),
                ),
              );
          continue;
        }

        if (prevState == 'ignored') {
          continue;
        }

        if (prevState == null) {
          newPending++;
        }

        await _db.into(_db.playlistRemoteItems).insertOnConflictUpdate(
              PlaylistRemoteItemsCompanion.insert(
                playlistId: playlistId,
                videoId: videoId,
                title: item.title,
                artist: Value(item.artist),
                durationMs: Value(item.durationMs),
                state: const Value('pending_confirmation'),
              ),
            );
      }

      // Pistas previamente sincronizadas que ya no aparecen en YouTube
      for (final linkedId in linkedIds) {
        if (!remoteStateByVideo.containsKey(linkedId)) continue;
        if (presentRemoteIds.contains(linkedId)) continue;
        if (unavailableIds.contains(linkedId)) continue;

        await (_db.update(_db.tracks)..where((t) => t.id.equals(linkedId)))
            .write(const TracksCompanion(unavailableOnSource: Value(true)));
        markedUnavailable++;
      }

      // Pendientes que desaparecieron antes de descargarse se retiran
      for (final r in existingRemoteRows) {
        if (r.state == 'pending_confirmation' &&
            !presentRemoteIds.contains(r.videoId)) {
          await (_db.delete(_db.playlistRemoteItems)
                ..where(
                  (row) =>
                      row.playlistId.equals(playlistId) &
                      row.videoId.equals(r.videoId),
                ))
              .go();
        }
      }
    });

    await rebuildManifest(playlistId);

    return PlaylistSyncResult(
      playlistId: playlistId,
      playlistName: playlistName,
      autoLinkedLocal: autoLinked,
      newPending: newPending,
      markedUnavailable: markedUnavailable,
      restoredAvailable: restoredAvailable,
    );
  }

  Future<void> ignoreRemoteItem(String playlistId, String videoId) async {
    await (_db.update(_db.playlistRemoteItems)
          ..where(
            (r) =>
                r.playlistId.equals(playlistId) & r.videoId.equals(videoId),
          ))
        .write(const PlaylistRemoteItemsCompanion(state: Value('ignored')));
  }

  Future<void> rebuildManifest(String playlistId) async {
    try {
      final pl = await (_db.select(_db.playlists)
            ..where((row) => row.id.equals(playlistId)))
          .getSingleOrNull();
      if (pl == null) return;

      final tracks = await (_db.select(_db.playlistTracks).join([
        innerJoin(
          _db.tracks,
          _db.tracks.id.equalsExp(_db.playlistTracks.trackId),
        ),
      ])
            ..where(
              _db.playlistTracks.playlistId.equals(playlistId) &
                  _db.tracks.status.equals('completed') &
                  _db.tracks.localPath.isNotNull(),
            )
            ..orderBy([OrderingTerm.asc(_db.playlistTracks.position)]))
          .get();

      final playlistsDir = await _storage.getPlaylistsDir();
      final folder = Directory(p.join(playlistsDir.path, pl.folderName));
      if (!await folder.exists()) {
        await folder.create(recursive: true);
      }

      final buffer = StringBuffer()
        ..writeln('#EXTM3U')
        ..writeln('#PLAYLIST:${pl.name}');

      for (final row in tracks) {
        final track = row.readTable(_db.tracks);
        final localPath = track.localPath;
        if (localPath == null || localPath.isEmpty) continue;
        final secs = track.durationMs > 0 ? (track.durationMs / 1000).round() : -1;
        final relPath = p.relative(localPath, from: folder.path);
        buffer
          ..writeln('#EXTINF:$secs,${track.artist} - ${track.title}')
          ..writeln(relPath);
      }

      final tmpFile = File(p.join(folder.path, 'playlist.m3u8.tmp'));
      final targetFile = File(p.join(folder.path, 'playlist.m3u8'));
      await tmpFile.writeAsString(buffer.toString(), flush: true);
      await tmpFile.rename(targetFile.path);
    } catch (_) {}
  }

  static SearchResultItem remoteItemToSearchResult(PlaylistRemoteItem item) {
    return SearchResultItem(
      videoId: item.videoId,
      url: 'https://www.youtube.com/watch?v=${item.videoId}',
      title: item.title,
      artist: item.artist.isNotEmpty ? item.artist : 'Desconocido',
      durationMs: item.durationMs,
      thumbnailUrl: 'https://i.ytimg.com/vi/${item.videoId}/hqdefault.jpg',
      isMusic: true,
    );
  }

  static String _nextLocalId() {
    _idCounter++;
    return 'local_${DateTime.now().millisecondsSinceEpoch}_$_idCounter';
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
