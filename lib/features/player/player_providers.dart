import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import '../library/library_repository.dart';
import 'onda_audio_handler.dart';

final audioHandlerProvider = Provider<OndaAudioHandler>((ref) {
  throw UnimplementedError('audioHandlerProvider debe inicializarse en main().');
});

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LibraryRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(storageManagerProvider),
  );
});

final libraryBootstrapProvider = FutureProvider<int>((ref) async {
  final repo = ref.watch(libraryRepositoryProvider);
  final imported = await repo.importLegacyPocTracksIfPresent();
  if (imported > 0) {
    ref.invalidate(foundationDiagnosticsProvider);
  }
  return imported;
});

final completedTracksProvider = StreamProvider<List<Track>>((ref) {
  return ref.watch(libraryRepositoryProvider).watchCompletedTracks();
});

final currentMediaItemProvider = StreamProvider<MediaItem?>((ref) {
  return ref.watch(audioHandlerProvider).mediaItem;
});

final playbackStateProvider = StreamProvider<PlaybackState>((ref) {
  return ref.watch(audioHandlerProvider).playbackState;
});

final queueProvider = StreamProvider<List<MediaItem>>((ref) {
  return ref.watch(audioHandlerProvider).queue;
});

final positionProvider = StreamProvider<Duration>((ref) {
  return ref.watch(audioHandlerProvider).positionStream;
});

final durationProvider = StreamProvider<Duration?>((ref) {
  return ref.watch(audioHandlerProvider).durationStream;
});

MediaItem trackToMediaItem(Track track, {String? idOverride, String? titleOverride}) {
  return MediaItem(
    id: idOverride ?? track.id,
    title: titleOverride ?? track.title,
    artist: track.artist,
    duration: track.durationMs > 0
        ? Duration(milliseconds: track.durationMs)
        : null,
    artUri: track.coverPath != null ? Uri.file(track.coverPath!) : null,
    extras: <String, dynamic>{
      'localPath': track.localPath,
      'codec': track.codec,
      'bitrateKbps': track.bitrateKbps,
      'fileSizeBytes': track.fileSizeBytes,
      'trackId': track.id,
    },
  );
}

String formatPlayerDuration(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$minutes:$seconds';
  }
  return '$minutes:$seconds';
}
