import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../../core/db/app_database.dart';
import '../../core/storage/storage_manager.dart';

class LibraryRepository {
  LibraryRepository(this._db, this._storage);

  final AppDatabase _db;
  final StorageManager _storage;

  static const Set<String> _audioExtensions = {
    'opus',
    'webm',
    'm4a',
    'mp4',
    'ogg',
    'aac',
    'mp3',
    'flac',
  };

  Stream<List<Track>> watchCompletedTracks() {
    final query = _db.select(_db.tracks)
      ..where((t) => t.status.equals('completed') & t.localPath.isNotNull())
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    return query.watch();
  }

  Future<int> importLegacyPocTracksIfPresent() async {
    final base = await _storage.getBaseSupportDir();
    final pocDir = Directory(p.join(base.path, 'onda_poc'));
    if (!await pocDir.exists()) return 0;

    final libraryDir = await _storage.getLibraryDir();
    var imported = 0;

    await for (final entity in pocDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final fileName = p.basename(entity.path);
      if (fileName.endsWith('.part')) continue;

      final ext = p.extension(fileName).replaceFirst('.', '').toLowerCase();
      if (!_audioExtensions.contains(ext)) continue;

      final trackId = p.basenameWithoutExtension(fileName).trim();
      if (trackId.isEmpty) continue;

      final existing = await (_db.select(_db.tracks)
            ..where((t) => t.id.equals(trackId)))
          .getSingleOrNull();
      if (existing != null) continue;

      final targetPath = p.join(libraryDir.path, fileName);
      final targetFile = File(targetPath);
      if (!await targetFile.exists()) {
        try {
          await entity.rename(targetPath);
        } on FileSystemException {
          await entity.copy(targetPath);
          await entity.delete();
        }
      }

      final sizeBytes = await targetFile.length();
      final codec = switch (ext) {
        'webm' || 'opus' || 'ogg' => 'opus',
        'm4a' || 'mp4' || 'aac' => 'm4a',
        _ => ext,
      };

      await _db.into(_db.tracks).insert(
            TracksCompanion.insert(
              id: trackId,
              title: trackId,
              artist: 'Onda PoC',
              localPath: Value(targetPath),
              codec: Value(codec),
              fileSizeBytes: Value(sizeBytes),
              status: const Value('completed'),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      imported++;
    }

    return imported;
  }
}
