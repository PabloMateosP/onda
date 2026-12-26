import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import '../../core/storage/storage_manager.dart';
import '../playlists/playlist_repository.dart';
import '../playlists/playlists_providers.dart';

final trackDeletionServiceProvider = Provider<TrackDeletionService>((ref) {
  return TrackDeletionService(
    ref.watch(appDatabaseProvider),
    ref.watch(storageManagerProvider),
    ref.watch(playlistRepositoryProvider),
  );
});

class TrackDeletionService {
  TrackDeletionService(this._db, this._storage, this._playlistRepo);

  final AppDatabase _db;
  final StorageManager _storage;
  final PlaylistRepository _playlistRepo;

  Future<int> deleteTrack(Track track) async {
    final affectedPlaylistIds = await _db.transaction(() async {
      final links = await (_db.select(_db.playlistTracks)
            ..where((pt) => pt.trackId.equals(track.id)))
          .get();
      final playlistIds = <String>{
        for (final link in links) link.playlistId,
      }.toList(growable: false);

      await (_db.delete(_db.playlistTracks)
            ..where((pt) => pt.trackId.equals(track.id)))
          .go();

      for (final playlistId in playlistIds) {
        final remaining = await (_db.select(_db.playlistTracks)
              ..where((pt) => pt.playlistId.equals(playlistId))
              ..orderBy([(pt) => OrderingTerm.asc(pt.position)]))
            .get();

        await _db.batch((batch) {
          for (var i = 0; i < remaining.length; i++) {
            final row = remaining[i];
            if (row.position == i) continue;
            batch.update(
              _db.playlistTracks,
              PlaylistTracksCompanion(position: Value(i)),
              where: (pt) =>
                  pt.playlistId.equals(playlistId) &
                  pt.trackId.equals(row.trackId),
            );
          }
        });
      }

      await (_db.delete(_db.downloads)
            ..where((d) => d.trackId.equals(track.id)))
          .go();

      await (_db.update(_db.playlistRemoteItems)
            ..where(
              (r) =>
                  r.videoId.equals(track.id) &
                  r.state.equals('downloaded'),
            ))
          .write(
        const PlaylistRemoteItemsCompanion(
          state: Value('pending_confirmation'),
        ),
      );

      await (_db.delete(_db.tracks)..where((t) => t.id.equals(track.id))).go();

      return playlistIds;
    });

    var freedBytes = 0;
    freedBytes += await _safeDeletePath(track.localPath);
    freedBytes += await _safeDeletePath(track.coverPath);

    try {
      final tmpDir = await _storage.getTempDir();
      freedBytes += await _safeDeletePath(
        p.join(tmpDir.path, '${track.id}.part'),
      );
      freedBytes += await _safeDeletePath(
        p.join(tmpDir.path, '${track.id}.cover.tmp'),
      );
    } catch (_) {}

    for (final playlistId in affectedPlaylistIds) {
      await _playlistRepo.rebuildManifest(playlistId);
    }

    return freedBytes;
  }

  Future<int> _safeDeletePath(String? path) async {
    if (path == null || path.isEmpty) return 0;
    try {
      final file = File(path);
      if (!await file.exists()) return 0;
      final size = await file.length();
      await file.delete();
      return size;
    } catch (_) {
      return 0;
    }
  }
}
