import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../extractor/media_extractor.dart';
import '../../extractor/newpipe_extractor.dart';
import '../db/app_database.dart';
import '../settings/app_settings.dart';
import '../storage/storage_manager.dart';

class FoundationDiagnostics {
  const FoundationDiagnostics({
    required this.journalMode,
    required this.tableCounts,
    required this.storageLimitGb,
    required this.preferredCodec,
    required this.storageSnapshot,
    required this.legacyPocFileSizeBytes,
    this.wifiOnlyDownloads = false,
  });

  final String journalMode;
  final Map<String, int> tableCounts;
  final int storageLimitGb;
  final String preferredCodec;
  final StorageSnapshot storageSnapshot;
  final int? legacyPocFileSizeBytes;
  final bool wifiOnlyDownloads;
}

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final appSettingsProvider = Provider<AppSettings>((ref) {
  return AppSettings();
});

final storageManagerProvider = Provider<StorageManager>((ref) {
  return StorageManager(settings: ref.watch(appSettingsProvider));
});

final mediaExtractorProvider = Provider<MediaExtractor>((ref) {
  return NewPipeMediaExtractor();
});

final foundationDiagnosticsProvider =
    FutureProvider<FoundationDiagnostics>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  final settings = ref.watch(appSettingsProvider);
  final storage = ref.watch(storageManagerProvider);

  final snapshot = await storage.getSnapshot(cleanupTemp: true);
  final journalMode = await db.getJournalMode();
  final counts = await db.getTableCounts();
  final limitGb = await settings.getStorageLimitGb();
  final codec = await settings.getPreferredCodec();
  final wifiOnly = await settings.getWifiOnlyDownloads();
  final pocSize = await storage.getLegacyPocFileSizeBytes();

  return FoundationDiagnostics(
    journalMode: journalMode,
    tableCounts: counts,
    storageLimitGb: limitGb,
    preferredCodec: codec,
    storageSnapshot: snapshot,
    legacyPocFileSizeBytes: pocSize,
    wifiOnlyDownloads: wifiOnly,
  );
});
