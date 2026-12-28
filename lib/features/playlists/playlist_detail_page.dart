import '../../core/utils/error_formatter.dart';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';
import '../../core/di/providers.dart';
import '../../core/network/connectivity_service.dart';
import '../../core/network/network_providers.dart';
import '../../core/storage/storage_manager.dart';
import '../player/player_providers.dart';
import '../search/search_providers.dart';
import 'playlist_repository.dart';
import 'playlists_providers.dart';
import 'widgets/online_track_picker_sheet.dart';

class PlaylistDetailPage extends ConsumerStatefulWidget {
  const PlaylistDetailPage({super.key, required this.playlistId});

  final String playlistId;

  @override
  ConsumerState<PlaylistDetailPage> createState() => _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends ConsumerState<PlaylistDetailPage> {
  bool _syncing = false;

  Future<void> _playTracks(
    TrackList tracks, {
    int initialIndex = 0,
    bool shuffle = false,
  }) async {
    if (tracks.isEmpty) return;
    try {
      final handler = ref.read(audioHandlerProvider);
      await handler.setShuffleMode(
        shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
      );
      final items = tracks.map(trackToMediaItem).toList();
      await handler.playQueue(items, initialIndex: initialIndex);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo reproducir: $e')),
      );
    }
  }

  Future<void> _syncRemote(Playlist playlist) async {
    final sourceUrl = playlist.sourceUrl;
    if (sourceUrl == null || sourceUrl.isEmpty) return;

    final netStatus = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (netStatus == NetworkStatus.offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sin conexión. Activa Wi-Fi o datos para sincronizar.'),
        ),
      );
      return;
    }

    setState(() => _syncing = true);
    try {
      final remote =
          await ref.read(playlistSyncClientProvider).fetchPlaylist(sourceUrl);
      final result = await ref
          .read(playlistRepositoryProvider)
          .importOrSyncRemotePlaylist(
            remote,
            existingPlaylistId: playlist.id,
          );
      ref.invalidate(foundationDiagnosticsProvider);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sincronizada: +${result.newPending} nuevas · '
            '${result.autoLinkedLocal} enlazadas · '
            '${result.markedUnavailable} no disp. en origen',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al sincronizar: ${formatUserError(e, maxLength: 90)}', maxLines: 2, overflow: TextOverflow.ellipsis),
          backgroundColor: const Color(0xFF7A2323),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  Future<void> _downloadPending(PlaylistRemoteItem item) async {
    final netStatus = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (netStatus == NetworkStatus.offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sin conexión. Activa Wi-Fi o datos para descargar.'),
        ),
      );
      return;
    }

    final req = PlaylistRepository.remoteItemToSearchResult(item);
    await ref
        .read(downloadManagerProvider.notifier)
        .enqueue(req, targetPlaylistId: widget.playlistId);
  }

  Future<void> _downloadAllPending(RemoteItemList pending) async {
    final netStatus = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (netStatus == NetworkStatus.offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sin conexión. Activa Wi-Fi o datos para descargar.'),
        ),
      );
      return;
    }

    final manager = ref.read(downloadManagerProvider.notifier);
    var queued = 0;
    for (final item in pending) {
      final ok = await manager.enqueue(
        PlaylistRepository.remoteItemToSearchResult(item),
        targetPlaylistId: widget.playlistId,
      );
      if (ok) queued++;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$queued canciones añadidas a la cola de descarga.')),
    );
  }

  Future<void> _openOnlinePicker(Playlist playlist) async {
    final summary = await showOnlineTrackPickerSheet(
      context,
      playlistId: playlist.id,
      playlistName: playlist.name,
    );
    if (!mounted || summary == null || summary.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(summary)),
    );
  }

  Future<void> _showAddLocalSheet(TrackList currentTracks) async {
    final allTracks = ref.read(completedTracksProvider).asData?.value ?? const [];
    final existingIds = currentTracks.map((t) => t.id).toSet();
    final available =
        allTracks.where((t) => !existingIds.contains(t.id)).toList();

    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Todas tus canciones locales ya están en esta playlist.'),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: available.length,
          itemBuilder: (_, index) {
            final track = available[index];
            return ListTile(
              leading: const Icon(Icons.music_note_rounded),
              title: Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.add_circle_outline_rounded),
              onTap: () async {
                await ref
                    .read(playlistRepositoryProvider)
                    .addTrackToPlaylist(widget.playlistId, track.id);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
            );
          },
        ),
      ),
    );
  }

  String _formatSyncDate(DateTime? dt) {
    if (dt == null) return 'Sin sincronizar';
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final hour = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return 'Sincronizada $day/$month $hour:$min';
  }

  @override
  Widget build(BuildContext context) {
    final playlistAsync = ref.watch(playlistByIdProvider(widget.playlistId));
    final tracksAsync = ref.watch(playlistTracksProvider(widget.playlistId));
    final pendingAsync =
        ref.watch(playlistPendingItemsProvider(widget.playlistId));
    final downloads = ref.watch(downloadManagerProvider);
    final currentTrackId = ref
        .watch(currentMediaItemProvider)
        .asData
        ?.value
        ?.extras?['trackId'] as String?;

    final playlist = playlistAsync.asData?.value;
    final tracks = tracksAsync.asData?.value ?? const <Track>[];
    final pending =
        pendingAsync.asData?.value ?? const <PlaylistRemoteItem>[];

    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(backgroundColor: const Color(0xFF121212)),
        body: Center(
          child: playlistAsync.isLoading
              ? const CircularProgressIndicator()
              : const Text('Playlist no encontrada.'),
        ),
      );
    }

    final isRemote =
        playlist.sourceUrl != null && playlist.sourceUrl!.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          playlist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        backgroundColor: const Color(0xFF121212),
        actions: [
          IconButton(
            tooltip: 'Buscar y añadir desde YouTube',
            onPressed: () => _openOnlinePicker(playlist),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: 'Añadir canciones locales',
            onPressed: () => _showAddLocalSheet(tracks),
            icon: const Icon(Icons.playlist_add_rounded),
          ),
          if (isRemote)
            IconButton(
              tooltip: 'Sincronizar con YouTube',
              onPressed: _syncing ? null : () => _syncRemote(playlist),
              icon: const Icon(Icons.sync_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_syncing) const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    '${tracks.length} ${tracks.length == 1 ? 'canción' : 'canciones'}',
                    if (isRemote) _formatSyncDate(playlist.lastSyncedAt) else 'Playlist local',
                  ].join(' · '),
                  style: const TextStyle(
                    color: Color(0xFFB3B3B3),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: tracks.isEmpty
                            ? null
                            : () => _playTracks(tracks, shuffle: false),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Reproducir'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: tracks.isEmpty
                            ? null
                            : () => _playTracks(tracks, shuffle: true),
                        icon: const Icon(Icons.shuffle_rounded),
                        label: const Text('Aleatorio'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (pending.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Material(
                color: const Color(0xFF211E14),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  shape: const Border(),
                  collapsedShape: const Border(),
                initiallyExpanded: tracks.isEmpty,
                title: Text(
                  'Pendientes de YouTube (${pending.length})',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.amberAccent,
                  ),
                ),
                subtitle: const Text(
                  'Confirma cuáles quieres descargar para offline.',
                  style: TextStyle(fontSize: 11, color: Color(0xFFB3B3B3)),
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: () => _downloadAllPending(pending),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Descargar todas'),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: pending.length,
                      itemBuilder: (context, idx) {
                        final item = pending[idx];
                        final task = downloads[item.videoId];
                        final isActive = task?.isActive ?? false;

                        return ListTile(
                          dense: true,
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            isActive
                                ? (task!.totalBytes > 0
                                    ? '${StorageManager.formatBytes(task.receivedBytes)} / ${StorageManager.formatBytes(task.totalBytes)}'
                                    : 'Descargando...')
                                : [
                                    item.artist,
                                    if (item.durationMs > 0)
                                      formatPlayerDuration(
                                        Duration(milliseconds: item.durationMs),
                                      ),
                                  ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isActive)
                                SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    value: task?.progress,
                                    strokeWidth: 2,
                                  ),
                                )
                              else
                                IconButton(
                                  tooltip: 'Descargar',
                                  onPressed: () => _downloadPending(item),
                                  icon: const Icon(Icons.download_rounded),
                                ),
                              IconButton(
                                tooltip: 'Ignorar',
                                onPressed: isActive
                                    ? () => ref
                                        .read(downloadManagerProvider.notifier)
                                        .cancel(item.videoId)
                                    : () => ref
                                        .read(playlistRepositoryProvider)
                                        .ignoreRemoteItem(
                                          widget.playlistId,
                                          item.videoId,
                                        ),
                                icon: Icon(
                                  isActive
                                      ? Icons.close_rounded
                                      : Icons.visibility_off_outlined,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              ),
            ),
          Expanded(
            child: tracks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            pending.isNotEmpty
                                ? 'Descarga alguna canción pendiente o busca nuevas para añadir.'
                                : 'Esta playlist aún no tiene canciones.\nBusca online o añade música de tu Biblioteca.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFFB3B3B3)),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () => _openOnlinePicker(playlist),
                            icon: const Icon(Icons.search_rounded),
                            label: const Text('Buscar canciones online'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                    itemCount: tracks.length,
                    onReorderItem: (oldIndex, newIndex) async {
                      final reordered = List<Track>.from(tracks);
                      final moved = reordered.removeAt(oldIndex);
                      reordered.insert(newIndex, moved);
                      await ref
                          .read(playlistRepositoryProvider)
                          .reorderTracks(widget.playlistId, reordered);
                    },
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      final isActive = currentTrackId == track.id;
                      final coverFile =
                          track.coverPath != null && track.coverPath!.isNotEmpty
                              ? File(track.coverPath!)
                              : null;

                      return ListTile(
                        key: ValueKey(track.id),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: const Padding(
                                padding: EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  color: Colors.white38,
                                ),
                              ),
                            ),
                            if (coverFile != null && coverFile.existsSync())
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.file(
                                  coverFile,
                                  width: 44,
                                  height: 44,
                                  fit: BoxFit.cover,
                                ),
                              )
                            else
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  color: const Color(0xFF282828),
                                ),
                                child: const Icon(
                                  Icons.music_note_rounded,
                                  size: 20,
                                ),
                              ),
                          ],
                        ),
                        title: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isActive
                                ? const Color(0xFF1DB954)
                                : Colors.white,
                          ),
                        ),
                        subtitle: Text(
                          track.unavailableOnSource
                              ? '${track.artist} · No disponible en YouTube'
                              : track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: track.unavailableOnSource
                                ? Colors.orangeAccent
                                : const Color(0xFFB3B3B3),
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: 'Quitar de la playlist',
                          onPressed: () => ref
                              .read(playlistRepositoryProvider)
                              .removeTrackFromPlaylist(
                                widget.playlistId,
                                track.id,
                              ),
                          icon: const Icon(
                            Icons.remove_circle_outline_rounded,
                            size: 20,
                            color: Colors.white54,
                          ),
                        ),
                        onTap: () => _playTracks(tracks, initialIndex: index),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
