import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

typedef TableCounts = Map<String, int>;

class Tracks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get artist => text()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get localPath => text().nullable()();
  TextColumn get coverPath => text().nullable()();
  TextColumn get codec => text().withDefault(const Constant(''))();
  IntColumn get bitrateKbps => integer().withDefault(const Constant(0))();
  IntColumn get fileSizeBytes => integer().withDefault(const Constant(0))();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  BoolColumn get unavailableOnSource =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Playlists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get folderName => text()();
  TextColumn get sourceUrl => text().nullable()();
  TextColumn get sourcePlaylistId => text().nullable()();
  DateTimeColumn get lastSyncedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class PlaylistTracks extends Table {
  TextColumn get playlistId =>
      text().references(Playlists, #id, onDelete: KeyAction.cascade)();
  TextColumn get trackId =>
      text().references(Tracks, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {playlistId, trackId};
}

class Downloads extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get trackId =>
      text().references(Tracks, #id, onDelete: KeyAction.cascade)();
  TextColumn get targetPlaylistId =>
      text().nullable().references(Playlists, #id, onDelete: KeyAction.setNull)();
  IntColumn get bytesDownloaded => integer().withDefault(const Constant(0))();
  IntColumn get totalBytes => integer().withDefault(const Constant(-1))();
  TextColumn get state => text().withDefault(const Constant('queued'))();
  TextColumn get errorMessage => text().nullable()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class PlaylistRemoteItems extends Table {
  TextColumn get playlistId =>
      text().references(Playlists, #id, onDelete: KeyAction.cascade)();
  TextColumn get videoId => text()();
  TextColumn get title => text()();
  TextColumn get artist => text().withDefault(const Constant(''))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get state =>
      text().withDefault(const Constant('pending_confirmation'))();
  DateTimeColumn get discoveredAt =>
      dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {playlistId, videoId};
}

@DriftDatabase(
  tables: [
    Tracks,
    Playlists,
    PlaylistTracks,
    Downloads,
    PlaylistRemoteItems,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  static const String dbFileName = 'onda';

  @override
  int get schemaVersion => 1;

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: dbFileName,
      native: DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
        shareAcrossIsolates: true,
        setup: (db) {
          db.execute('PRAGMA journal_mode = WAL;');
          db.execute('PRAGMA foreign_keys = ON;');
          db.execute('PRAGMA busy_timeout = 5000;');
        },
      ),
    );
  }

  Future<String> getJournalMode() async {
    final row = await customSelect('PRAGMA journal_mode;').getSingle();
    return row.data.values.first.toString();
  }

  Future<TableCounts> getTableCounts() async {
    Future<int> countOf(String table) async {
      final row = await customSelect(
        'SELECT COUNT(*) AS c FROM $table;',
      ).getSingle();
      return row.read<int>('c');
    }

    return <String, int>{
      'tracks': await countOf('tracks'),
      'playlists': await countOf('playlists'),
      'playlist_tracks': await countOf('playlist_tracks'),
      'downloads': await countOf('downloads'),
      'playlist_remote_items': await countOf('playlist_remote_items'),
    };
  }
}
