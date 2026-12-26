import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import 'playlist_repository.dart';
import 'services/playlist_sync_client.dart';

final playlistSyncClientProvider = Provider<PlaylistSyncClient>((ref) {
  return PlaylistSyncClient();
});

final playlistRepositoryProvider = Provider<PlaylistRepository>((ref) {
  return PlaylistRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(storageManagerProvider),
  );
});

final playlistSummariesProvider = StreamProvider<PlaylistSummaryList>((ref) {
  return ref.watch(playlistRepositoryProvider).watchPlaylistSummaries();
});

final playlistByIdProvider =
    StreamProvider.family<Playlist?, String>((ref, playlistId) {
  return ref.watch(playlistRepositoryProvider).watchPlaylist(playlistId);
});

final playlistTracksProvider =
    StreamProvider.family<TrackList, String>((ref, playlistId) {
  return ref.watch(playlistRepositoryProvider).watchPlaylistTracks(playlistId);
});

final playlistPendingItemsProvider =
    StreamProvider.family<RemoteItemList, String>((ref, playlistId) {
  return ref
      .watch(playlistRepositoryProvider)
      .watchPendingRemoteItems(playlistId);
});
