import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di/providers.dart';
import '../../core/network/connectivity_service.dart';
import '../../core/network/network_providers.dart';
import '../../core/widgets/text_input_dialog.dart';
import 'models/remote_playlist.dart';
import 'playlist_detail_page.dart';
import 'playlists_providers.dart';

class PlaylistsPage extends ConsumerStatefulWidget {
  const PlaylistsPage({super.key});

  @override
  ConsumerState<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends ConsumerState<PlaylistsPage> {
  bool _importing = false;

  Future<void> _createLocalPlaylist() async {
    final name = await showOndaTextInputDialog(
      context,
      title: 'Nueva playlist local',
      confirmLabel: 'Crear',
      hintText: 'Ej. Gimnasio, Coche, Favoritas...',
      textCapitalization: TextCapitalization.sentences,
    );

    if (name == null || name.isEmpty || !mounted) return;
    final id = await ref.read(playlistRepositoryProvider).createLocalPlaylist(name);
    ref.invalidate(foundationDiagnosticsProvider);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaylistDetailPage(playlistId: id),
      ),
    );
  }

  Future<void> _importFromYouTube() async {
    final netStatus = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (netStatus == NetworkStatus.offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sin conexión. Activa Wi-Fi o datos para importar playlists.'),
        ),
      );
      return;
    }

    final url = await showOndaTextInputDialog(
      context,
      title: 'Importar playlist de YouTube',
      confirmLabel: 'Importar',
      hintText: 'https://www.youtube.com/playlist?list=...',
      helperText:
          'Las canciones no se descargan solas: tú confirmas cuáles bajar.',
      keyboardType: TextInputType.url,
    );

    if (url == null || url.isEmpty || !mounted) return;

    setState(() => _importing = true);
    try {
      final remote = await ref.read(playlistSyncClientProvider).fetchPlaylist(url);
      final result = await ref
          .read(playlistRepositoryProvider)
          .importOrSyncRemotePlaylist(remote);
      ref.invalidate(foundationDiagnosticsProvider);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${result.playlistName}: ${result.autoLinkedLocal} ya locales · '
            '${result.newPending} pendientes de confirmar',
          ),
        ),
      );

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlaylistDetailPage(playlistId: result.playlistId),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo importar: $e'),
          backgroundColor: const Color(0xFF7A2323),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _importing = false);
      }
    }
  }

  Future<void> _rename(PlaylistSummary item) async {
    final name = await showOndaTextInputDialog(
      context,
      title: 'Renombrar playlist',
      confirmLabel: 'Guardar',
      initialValue: item.name,
      textCapitalization: TextCapitalization.sentences,
    );

    if (name == null || name.isEmpty) return;
    await ref.read(playlistRepositoryProvider).renamePlaylist(item.id, name);
  }

  Future<void> _confirmDelete(PlaylistSummary item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Eliminar playlist'),
        content: Text(
          '¿Eliminar "${item.name}"? Las canciones descargadas seguirán intactas en tu Biblioteca.',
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
    if (ok != true) return;
    await ref.read(playlistRepositoryProvider).deletePlaylist(item.id);
    ref.invalidate(foundationDiagnosticsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final summariesAsync = ref.watch(playlistSummariesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Playlists',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: const Color(0xFF121212),
        actions: [
          IconButton(
            tooltip: 'Importar de YouTube',
            onPressed: _importing ? null : _importFromYouTube,
            icon: const Icon(Icons.cloud_download_outlined),
          ),
          IconButton(
            tooltip: 'Nueva playlist local',
            onPressed: _importing ? null : _createLocalPlaylist,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_importing) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: switch (summariesAsync) {
              AsyncData(value: final items) => items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.queue_music_rounded,
                              size: 48,
                              color: Color(0xFFB3B3B3),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Aún no tienes playlists.',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Crea una playlist local con tus canciones o importa una lista pública de YouTube para sincronizarla.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFFB3B3B3),
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: _createLocalPlaylist,
                                  icon: const Icon(Icons.add_rounded),
                                  label: const Text('Crear local'),
                                ),
                                OutlinedButton.icon(
                                  onPressed:
                                      _importing ? null : _importFromYouTube,
                                  icon: const Icon(Icons.link_rounded),
                                  label: const Text('Importar YouTube'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final subtitleParts = <String>[
                          '${item.trackCount} ${item.trackCount == 1 ? 'canción' : 'canciones'}',
                          if (item.isRemote) 'YouTube' else 'Local',
                          if (item.pendingCount > 0)
                            '${item.pendingCount} pendientes',
                        ];

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          leading: Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              gradient: LinearGradient(
                                colors: item.isRemote
                                    ? const [
                                        Color(0xFF2B6CB0),
                                        Color(0xFF1A365D),
                                      ]
                                    : const [
                                        Color(0xFF1DB954),
                                        Color(0xFF115E31),
                                      ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: Icon(
                              item.isRemote
                                  ? Icons.sync_rounded
                                  : Icons.queue_music_rounded,
                              color: Colors.white,
                            ),
                          ),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            subtitleParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: item.pendingCount > 0
                                  ? Colors.amberAccent
                                  : const Color(0xFFB3B3B3),
                            ),
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) {
                              if (action == 'rename') _rename(item);
                              if (action == 'delete') _confirmDelete(item);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'rename',
                                child: Text('Renombrar'),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Eliminar'),
                              ),
                            ],
                          ),
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    PlaylistDetailPage(playlistId: item.id),
                              ),
                            );
                          },
                        );
                      },
                    ),
              AsyncError(:final error) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: SelectableText(
                      'Error leyendo playlists:\n$error',
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }
}
