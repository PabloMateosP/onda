import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import '../../core/storage/storage_manager.dart';
import '../playlists/playlist_repository.dart';
import '../playlists/playlists_providers.dart';

class StorageBreakdown {
  const StorageBreakdown({
    required this.audioBytes,
    required this.coversBytes,
    required this.playlistsBytes,
    required this.tempBytes,
    required this.tempFileCount,
    required this.dbBytes,
    required this.orphanCount,
    required this.orphanBytes,
  });

  final int audioBytes;
  final int coversBytes;
  final int playlistsBytes;
  final int tempBytes;
  final int tempFileCount;
  final int dbBytes;
  final int orphanCount;
  final int orphanBytes;
}

class CleanupResult {
  const CleanupResult({required this.removedFiles, required this.freedBytes});

  final int removedFiles;
  final int freedBytes;
}

final maintenanceServiceProvider = Provider<MaintenanceService>((ref) {
  return MaintenanceService(
    ref.watch(appDatabaseProvider),
    ref.watch(storageManagerProvider),
    ref.watch(playlistRepositoryProvider),
  );
});

final storageBreakdownProvider = FutureProvider<StorageBreakdown>((ref) {
  return ref.watch(maintenanceServiceProvider).getBreakdown();
});

class MaintenanceService {
  MaintenanceService(this._db, this._storage, this._playlistRepo);

  final AppDatabase _db;
  final StorageManager _storage;
  final PlaylistRepository _playlistRepo;

  Future<StorageBreakdown> getBreakdown() async {
    final libraryDir = await _storage.getLibraryDir();
    final coversDir = await _storage.getCoversDir();
    final playlistsDir = await _storage.getPlaylistsDir();
    final tmpDir = await _storage.getTempDir();

    final coversPrefix = p.normalize(coversDir.path);
    var audioBytes = 0;
    var coversBytes = 0;

    if (await libraryDir.exists()) {
      await for (final entity in libraryDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final size = await entity.length();
        final norm = p.normalize(entity.path);
        if (p.isWithin(coversPrefix, norm)) {
          coversBytes += size;
        } else {
          audioBytes += size;
        }
      }
    }

    final playlistsStats = await _dirStats(playlistsDir, recursive: true);
    final tempStats = await _dirStats(tmpDir, recursive: false);
    final dbBytes = await _getDatabaseBytes();
    final orphans = await findOrphanFiles();
    var orphanBytes = 0;
    for (final file in orphans) {
      orphanBytes += await file.length();
    }

    return StorageBreakdown(
      audioBytes: audioBytes,
      coversBytes: coversBytes,
      playlistsBytes: playlistsStats.bytes,
      tempBytes: tempStats.bytes,
      tempFileCount: tempStats.count,
      dbBytes: dbBytes,
      orphanCount: orphans.length,
      orphanBytes: orphanBytes,
    );
  }

  Future<List<File>> findOrphanFiles() async {
    final libraryDir = await _storage.getLibraryDir();
    if (!await libraryDir.exists()) return const [];

    final tracks = await _db.select(_db.tracks).get();
    final referenced = <String>{};
    for (final t in tracks) {
      if (t.localPath != null && t.localPath!.isNotEmpty) {
        referenced.add(p.normalize(t.localPath!));
      }
      if (t.coverPath != null && t.coverPath!.isNotEmpty) {
        referenced.add(p.normalize(t.coverPath!));
      }
    }

    final orphans = <File>[];
    await for (final entity in libraryDir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      if (!referenced.contains(p.normalize(entity.path))) {
        orphans.add(entity);
      }
    }
    return orphans;
  }

  Future<CleanupResult> deleteOrphanFiles() async {
    final orphans = await findOrphanFiles();
    var removed = 0;
    var freed = 0;
    for (final file in orphans) {
      try {
        final size = await file.length();
        await file.delete();
        removed++;
        freed += size;
      } catch (_) {}
    }
    return CleanupResult(removedFiles: removed, freedBytes: freed);
  }

  Future<CleanupResult> cleanTempFiles() async {
    final tmpDir = await _storage.getTempDir();
    if (!await tmpDir.exists()) {
      return const CleanupResult(removedFiles: 0, freedBytes: 0);
    }

    var removed = 0;
    var freed = 0;
    await for (final entity in tmpDir.list(followLinks: false)) {
      if (entity is! File) continue;
      try {
        final size = await entity.length();
        await entity.delete();
        removed++;
        freed += size;
      } catch (_) {}
    }
    return CleanupResult(removedFiles: removed, freedBytes: freed);
  }

  Future<({int deletedTracks, int freedBytes})> deleteAllDownloads() async {
    final trackCount = (await _db.select(_db.tracks).get()).length;
    final playlists = await _db.select(_db.playlists).get();

    await _db.transaction(() async {
      await _db.delete(_db.playlistTracks).go();
      await _db.delete(_db.downloads).go();
      await (_db.update(_db.playlistRemoteItems)
            ..where((r) => r.state.equals('downloaded')))
          .write(
        const PlaylistRemoteItemsCompanion(
          state: Value('pending_confirmation'),
        ),
      );
      await _db.delete(_db.tracks).go();
    });

    var freed = 0;
    final libraryDir = await _storage.getLibraryDir();
    if (await libraryDir.exists()) {
      await for (final entity in libraryDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        try {
          final size = await entity.length();
          await entity.delete();
          freed += size;
        } catch (_) {}
      }
    }

    final tmpCleanup = await cleanTempFiles();
    freed += tmpCleanup.freedBytes;

    for (final pl in playlists) {
      await _playlistRepo.rebuildManifest(pl.id);
    }

    return (deletedTracks: trackCount, freedBytes: freed);
  }

  Future<int> _getDatabaseBytes() async {
    final base = await _storage.getBaseSupportDir();
    var total = 0;
    for (final suffix in const ['', '-wal', '-shm']) {
      final f = File(
        p.join(base.path, '${AppDatabase.dbFileName}.sqlite$suffix'),
      );
      if (await f.exists()) {
        total += await f.length();
      }
    }
    return total;
  }

  Future<({int count, int bytes})> _dirStats(
    Directory dir, {
    required bool recursive,
  }) async {
    if (!await dir.exists()) return (count: 0, bytes: 0);
    var count = 0;
    var bytes = 0;
    await for (final entity in dir.list(
      recursive: recursive,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      count++;
      bytes += await entity.length();
    }
    return (count: count, bytes: bytes);
  }
}
