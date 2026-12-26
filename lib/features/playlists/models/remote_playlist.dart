import '../../search/models/search_result.dart';

typedef SearchResultList = List<SearchResultItem>;

class RemotePlaylistInfo {
  const RemotePlaylistInfo({
    required this.playlistId,
    required this.sourceUrl,
    required this.title,
    required this.uploader,
    required this.items,
    this.thumbnailUrl,
    this.streamCount = -1,
  });

  final String playlistId;
  final String sourceUrl;
  final String title;
  final String uploader;
  final SearchResultList items;
  final String? thumbnailUrl;
  final int streamCount;
}

class PlaylistSummary {
  const PlaylistSummary({
    required this.id,
    required this.name,
    required this.folderName,
    required this.trackCount,
    required this.pendingCount,
    this.sourceUrl,
    this.sourcePlaylistId,
    this.lastSyncedAt,
  });

  final String id;
  final String name;
  final String folderName;
  final int trackCount;
  final int pendingCount;
  final String? sourceUrl;
  final String? sourcePlaylistId;
  final DateTime? lastSyncedAt;

  bool get isRemote => sourceUrl != null && sourceUrl!.isNotEmpty;
}

class PlaylistSyncResult {
  const PlaylistSyncResult({
    required this.playlistId,
    required this.playlistName,
    required this.autoLinkedLocal,
    required this.newPending,
    required this.markedUnavailable,
    required this.restoredAvailable,
  });

  final String playlistId;
  final String playlistName;
  final int autoLinkedLocal;
  final int newPending;
  final int markedUnavailable;
  final int restoredAvailable;
}
