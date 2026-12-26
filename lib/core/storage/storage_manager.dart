import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/app_database.dart';
import '../settings/app_settings.dart';

enum StorageCheckStatus { allowed, limitExceeded, lowDeviceSpace }

class StorageCheckResult {
  const StorageCheckResult({
    required this.status,
    required this.snapshot,
    required this.estimatedBytes,
  });

  final StorageCheckStatus status;
  final StorageSnapshot snapshot;
  final int estimatedBytes;

  bool get isAllowed => status == StorageCheckStatus.allowed;
}

class StorageSnapshot {
  const StorageSnapshot({
    required this.vaultPath,
    required this.usedBytes,
    required this.limitBytes,
    required this.deviceFreeBytes,
    required this.deviceTotalBytes,
    required this.cleanedTempFiles,
  });

  final String vaultPath;
  final int usedBytes;
  final int limitBytes;
  final int deviceFreeBytes;
  final int deviceTotalBytes;
  final int cleanedTempFiles;

  double get usageRatio =>
      limitBytes > 0 ? (usedBytes / limitBytes).clamp(0.0, 1.0) : 1.0;

  bool get isWarning => usageRatio >= AppSettings.warningThreshold;

  bool get hasLowDeviceSpace =>
      deviceFreeBytes < AppSettings.minFreeDeviceBytes;
}

class StorageManager {
  StorageManager({
    required this._settings,
    MethodChannel? storageChannel,
  }) : _channel = storageChannel ?? const MethodChannel('com.pablo.onda/storage');

  final AppSettings _settings;
  final MethodChannel _channel;

  Future<Directory> getBaseSupportDir() => getApplicationSupportDirectory();

  Future<Directory> getVaultDir() async {
    final base = await getBaseSupportDir();
    final vault = Directory(p.join(base.path, 'music_vault'));
    if (!await vault.exists()) {
      await vault.create(recursive: true);
    }
    return vault;
  }

  Future<Directory> getLibraryDir() async {
    final vault = await getVaultDir();
    final dir = Directory(p.join(vault.path, 'library'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getCoversDir() async {
    final library = await getLibraryDir();
    final dir = Directory(p.join(library.path, 'covers'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getPlaylistsDir() async {
    final vault = await getVaultDir();
    final dir = Directory(p.join(vault.path, 'playlists'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> getTempDir() async {
    final vault = await getVaultDir();
    final dir = Directory(p.join(vault.path, 'tmp'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> ensureDirectories() async {
    await getLibraryDir();
    await getCoversDir();
    await getPlaylistsDir();
    await getTempDir();
  }

  Future<int> cleanupTempFiles() async {
    final tmpDir = await getTempDir();
    int removed = 0;
    await for (final entity in tmpDir.list(followLinks: false)) {
      if (entity is File) {
        await entity.delete();
        removed++;
      }
    }
    return removed;
  }

  Future<int> getUsedBytes() async {
    int total = 0;
    final libraryDir = await getLibraryDir();
    if (await libraryDir.exists()) {
      await for (final entity in libraryDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          total += await entity.length();
        }
      }
    }

    final base = await getBaseSupportDir();
    for (final suffix in ['', '-wal', '-shm']) {
      final dbFile = File(p.join(base.path, '${AppDatabase.dbFileName}.sqlite$suffix'));
      if (await dbFile.exists()) {
        total += await dbFile.length();
      }
    }

    return total;
  }

  Future<({int freeBytes, int totalBytes})> getDeviceDiskSpace() async {
    final result = await _channel.invokeMapMethod<String, dynamic>('getDiskSpace');
    if (result == null) {
      throw StateError('No se recibió respuesta del canal nativo StatFs.');
    }
    final free = (result['freeBytes'] as num?)?.toInt() ?? 0;
    final total = (result['totalBytes'] as num?)?.toInt() ?? 0;
    return (freeBytes: free, totalBytes: total);
  }

  Future<StorageSnapshot> getSnapshot({bool cleanupTemp = false}) async {
    await ensureDirectories();
    final cleaned = cleanupTemp ? await cleanupTempFiles() : 0;
    final vaultDir = await getVaultDir();
    final usedBytes = await getUsedBytes();
    final limitGb = await _settings.getStorageLimitGb();
    final deviceSpace = await getDeviceDiskSpace();

    return StorageSnapshot(
      vaultPath: vaultDir.path,
      usedBytes: usedBytes,
      limitBytes: limitGb * AppSettings.bytesPerGb,
      deviceFreeBytes: deviceSpace.freeBytes,
      deviceTotalBytes: deviceSpace.totalBytes,
      cleanedTempFiles: cleaned,
    );
  }

  Future<StorageCheckResult> canDownloadBytes(int estimatedBytes) async {
    final snapshot = await getSnapshot();
    if (snapshot.usedBytes + estimatedBytes > snapshot.limitBytes) {
      return StorageCheckResult(
        status: StorageCheckStatus.limitExceeded,
        snapshot: snapshot,
        estimatedBytes: estimatedBytes,
      );
    }
    if (snapshot.deviceFreeBytes - estimatedBytes <
        AppSettings.minFreeDeviceBytes) {
      return StorageCheckResult(
        status: StorageCheckStatus.lowDeviceSpace,
        snapshot: snapshot,
        estimatedBytes: estimatedBytes,
      );
    }
    return StorageCheckResult(
      status: StorageCheckStatus.allowed,
      snapshot: snapshot,
      estimatedBytes: estimatedBytes,
    );
  }

  Future<int?> getLegacyPocFileSizeBytes() async {
    final base = await getBaseSupportDir();
    final pocDir = Directory(p.join(base.path, 'onda_poc'));
    if (!await pocDir.exists()) return null;
    await for (final entity in pocDir.list(followLinks: false)) {
      if (entity is File && !entity.path.endsWith('.part')) {
        return entity.length();
      }
    }
    return null;
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
