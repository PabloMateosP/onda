import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import '../../core/storage/storage_manager.dart';
import '../../core/widgets/text_input_dialog.dart';
import '../player/player_providers.dart';
import '../playlists/playlists_providers.dart';
import '../search/search_providers.dart';
import 'track_deletion_service.dart';

class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  Future<void> _playFromList(
    BuildContext context,
    WidgetRef ref,
    List<Track> tracks,
    int index,
  ) async {
    try {
      final items = tracks.map(trackToMediaItem).toList();
      await ref.read(audioHandlerProvider).playQueue(items, initialIndex: index);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo reproducir: $e')),
      );
    }
  }

  Future<void> _playTestQueue(
    BuildContext context,
    WidgetRef ref,
    Track sampleTrack,
  ) async {
    try {
      final items = [
        trackToMediaItem(
          sampleTrack,
          idOverride: '${sampleTrack.id}_1',
          titleOverride: '${sampleTrack.title} [1/3]',
        ),
        trackToMediaItem(
          sampleTrack,
          idOverride: '${sampleTrack.id}_2',
          titleOverride: '${sampleTrack.title} [2/3]',
        ),
        trackToMediaItem(
          sampleTrack,
          idOverride: '${sampleTrack.id}_3',
          titleOverride: '${sampleTrack.title} [3/3]',
        ),
      ];
      await ref.read(audioHandlerProvider).playQueue(items, initialIndex: 0);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al iniciar cola de prueba: $e')),
      );
    }
  }

  Future<void> _confirmAndDeleteTrack(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) async {
    final sizeLabel = track.fileSizeBytes > 0
        ? ' (${StorageManager.formatBytes(track.fileSizeBytes)})'
        : '';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Eliminar canción'),
        content: Text(
          '¿Eliminar "${track.title}" del móvil$sizeLabel?\n\n'
          'Se quitará también de tus playlists locales. Si pertenece a una '
          'playlist de YouTube, volverá a aparecer como pendiente allí.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    try {
      await ref.read(audioHandlerProvider).removeTrackFromQueue(track.id);
      ref.read(downloadManagerProvider.notifier).cancel(track.id);

      final freed = await ref.read(trackDeletionServiceProvider).deleteTrack(track);
      ref.invalidate(foundationDiagnosticsProvider);

      if (!context.mounted) return;
      final freedText =
          freed > 0 ? ' · ${StorageManager.formatBytes(freed)} liberados' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Eliminada "${track.title}"$freedText')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo eliminar: $e'),
          backgroundColor: const Color(0xFF7A2323),
        ),
      );
    }
  }

  Future<void> _showAddToPlaylistSheet(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) async {
    final playlists = ref.read(playlistSummariesProvider).asData?.value ?? const [];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_rounded, color: Color(0xFF1DB954)),
              title: const Text('Crear nueva playlist con esta canción'),
              onTap: () async {
                Navigator.of(ctx).pop();
                await _createPlaylistAndAdd(context, ref, track);
              },
            ),
            if (playlists.isNotEmpty) const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: playlists.length,
                itemBuilder: (_, index) {
                  final pl = playlists[index];
                  return ListTile(
                    leading: const Icon(Icons.queue_music_rounded),
                    title: Text(pl.name),
                    subtitle: Text('${pl.trackCount} canciones'),
                    onTap: () async {
                      final added = await ref
                          .read(playlistRepositoryProvider)
                          .addTrackToPlaylist(pl.id, track.id);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            added
                                ? 'Añadida a "${pl.name}"'
                                : 'Ya estaba en "${pl.name}"',
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createPlaylistAndAdd(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) async {
    final name = await showOndaTextInputDialog(
      context,
      title: 'Nueva playlist',
      confirmLabel: 'Crear',
      hintText: 'Nombre de la playlist',
      textCapitalization: TextCapitalization.sentences,
    );

    if (name == null || name.isEmpty) return;
    final repo = ref.read(playlistRepositoryProvider);
    final id = await repo.createLocalPlaylist(name);
    await repo.addTrackToPlaylist(id, track.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Creada "$name" con "${track.title}"')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bootstrap = ref.watch(libraryBootstrapProvider);
    final tracksAsync = ref.watch(completedTracksProvider);
    final currentTrackId = ref
        .watch(currentMediaItemProvider)
        .asData
        ?.value
        ?.extras?['trackId'] as String?;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Tu biblioteca',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: const Color(0xFF121212),
      ),
      body: switch (tracksAsync) {
        AsyncData(value: final tracks) => tracks.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    bootstrap.isLoading
                        ? 'Comprobando audios locales...'
                        : 'Aún no hay canciones descargadas.\nVe a Buscar para añadir música sin conexión.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFFB3B3B3)),
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  if (tracks.length == 1) ...[
                    Card(
                      color: const Color(0xFF1B241E),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Prueba de cola sin conexión',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Usa tu canción local en una cola temporal de 3 pistas. Desaparecerá en cuanto descargues una segunda canción.',
                              style: TextStyle(
                                color: Color(0xFFB3B3B3),
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed: () =>
                                  _playTestQueue(context, ref, tracks.first),
                              icon: const Icon(Icons.playlist_play_rounded),
                              label: const Text('Cargar cola de prueba (x3)'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '${tracks.length} ${tracks.length == 1 ? 'canción local' : 'canciones locales'}',
                      style: const TextStyle(
                        color: Color(0xFFB3B3B3),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (var i = 0; i < tracks.length; i++)
                    _TrackTile(
                      track: tracks[i],
                      isActive: currentTrackId == tracks[i].id,
                      onTap: () => _playFromList(context, ref, tracks, i),
                      onAddToPlaylist: () =>
                          _showAddToPlaylistSheet(context, ref, tracks[i]),
                      onPlayNext: () async {
                        await ref.read(audioHandlerProvider).addTrackToQueue(
                              trackToMediaItem(tracks[i]),
                              playNext: true,
                            );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'A continuación: "${tracks[i].title}"',
                            ),
                          ),
                        );
                      },
                      onAddToQueue: () async {
                        await ref.read(audioHandlerProvider).addTrackToQueue(
                              trackToMediaItem(tracks[i]),
                            );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Añadida a la cola: "${tracks[i].title}"',
                            ),
                          ),
                        );
                      },
                      onDelete: () =>
                          _confirmAndDeleteTrack(context, ref, tracks[i]),
                    ),
                ],
              ),
        AsyncError(:final error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: SelectableText(
                'Error leyendo la biblioteca:\n$error',
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.track,
    required this.isActive,
    required this.onTap,
    required this.onAddToPlaylist,
    required this.onPlayNext,
    required this.onAddToQueue,
    required this.onDelete,
  });

  final Track track;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onPlayNext;
  final VoidCallback onAddToQueue;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final details = [
      track.artist,
      if (track.durationMs > 0)
        formatPlayerDuration(Duration(milliseconds: track.durationMs)),
      if (track.fileSizeBytes > 0)
        StorageManager.formatBytes(track.fileSizeBytes),
      if (track.unavailableOnSource) 'No disp. en YouTube',
    ].join(' · ');

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: _TrackArtwork(
        coverPath: track.coverPath,
        isActive: isActive,
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: isActive ? const Color(0xFF1DB954) : Colors.white,
        ),
      ),
      subtitle: Text(
        details,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: track.unavailableOnSource
              ? Colors.orangeAccent
              : const Color(0xFFB3B3B3),
          fontSize: 12,
        ),
      ),
      trailing: PopupMenuButton<String>(
        tooltip: 'Opciones',
        onSelected: (action) {
          if (action == 'play_next') onPlayNext();
          if (action == 'queue') onAddToQueue();
          if (action == 'playlist') onAddToPlaylist();
          if (action == 'delete') onDelete();
        },
        itemBuilder: (_) => const [
          PopupMenuItem<String>(
            value: 'play_next',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.queue_play_next_rounded, size: 20),
                SizedBox(width: 10),
                Text('Reproducir a continuación'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'queue',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_to_queue_rounded, size: 20),
                SizedBox(width: 10),
                Text('Añadir a la cola'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'playlist',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.playlist_add_rounded, size: 20),
                SizedBox(width: 10),
                Text('Añadir a playlist'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'delete',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: Colors.redAccent,
                ),
                SizedBox(width: 10),
                Text(
                  'Eliminar del móvil',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ],
            ),
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _TrackArtwork extends StatelessWidget {
  const _TrackArtwork({required this.coverPath, required this.isActive});

  final String? coverPath;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    if (coverPath != null && coverPath!.isNotEmpty) {
      final file = File(coverPath!);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Image.file(file, width: 48, height: 48, fit: BoxFit.cover),
              if (isActive)
                Container(
                  width: 48,
                  height: 48,
                  color: Colors.black45,
                  child: const Icon(
                    Icons.graphic_eq_rounded,
                    color: Color(0xFF1DB954),
                  ),
                ),
            ],
          ),
        );
      }
    }

    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: const LinearGradient(
          colors: [Color(0xFF1DB954), Color(0xFF115E31)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Icon(
        isActive ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
        color: Colors.white,
      ),
    );
  }
}
