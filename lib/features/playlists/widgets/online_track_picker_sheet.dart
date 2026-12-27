import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/connectivity_service.dart';
import '../../../core/network/network_providers.dart';
import '../../player/player_providers.dart';
import '../../search/models/search_result.dart';
import '../../search/search_providers.dart';
import '../playlists_providers.dart';

Future<String?> showOnlineTrackPickerSheet(
  BuildContext context, {
  required String playlistId,
  required String playlistName,
}) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF181818),
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _OnlineTrackPickerSheet(
      playlistId: playlistId,
      playlistName: playlistName,
    ),
  );
}

class _OnlineTrackPickerSheet extends ConsumerStatefulWidget {
  const _OnlineTrackPickerSheet({
    required this.playlistId,
    required this.playlistName,
  });

  final String playlistId;
  final String playlistName;

  @override
  ConsumerState<_OnlineTrackPickerSheet> createState() =>
      _OnlineTrackPickerSheetState();
}

class _OnlineTrackPickerSheetState
    extends ConsumerState<_OnlineTrackPickerSheet> {
  final TextEditingController _controller = TextEditingController();
  Timer? _suggestTimer;

  bool _musicOnly = true;
  bool _loading = false;
  bool _enqueuing = false;
  String? _error;
  String _lastQuery = '';
  int _suggestSeq = 0;

  List<String> _suggestions = const [];
  List<SearchResultItem> _results = const [];
  final Map<String, SearchResultItem> _selected = <String, SearchResultItem>{};

  @override
  void dispose() {
    _suggestTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String raw) {
    setState(() {});
    _suggestTimer?.cancel();
    final trimmed = raw.trim();
    if (trimmed.length < 2) {
      setState(() => _suggestions = const []);
      return;
    }

    final net = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (net == NetworkStatus.offline) {
      setState(() => _suggestions = const []);
      return;
    }

    final seq = ++_suggestSeq;
    _suggestTimer = Timer(const Duration(milliseconds: 280), () async {
      final list = await ref
          .read(newPipeQueryClientProvider)
          .getSuggestions(trimmed, limit: 6);
      if (!mounted || seq != _suggestSeq) return;
      setState(() => _suggestions = list);
    });
  }

  Future<void> _runSearch([String? forcedQuery]) async {
    final query = (forcedQuery ?? _controller.text).trim();
    if (query.isEmpty) return;

    if (forcedQuery != null) {
      _controller.text = forcedQuery;
      _controller.selection =
          TextSelection.collapsed(offset: forcedQuery.length);
    }

    final net = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (net == NetworkStatus.offline) {
      setState(() {
        _error = 'Sin conexión. Activa Wi-Fi o datos para buscar canciones.';
        _suggestions = const [];
      });
      return;
    }

    FocusScope.of(context).unfocus();
    _suggestTimer?.cancel();
    _suggestSeq++;

    setState(() {
      _loading = true;
      _error = null;
      _suggestions = const [];
      _lastQuery = query;
    });

    try {
      final items = await ref.read(newPipeQueryClientProvider).search(
            query,
            musicOnly: _musicOnly,
            limit: 20,
          );
      if (!mounted) return;
      setState(() {
        _results = items;
        if (items.isEmpty) {
          _error = 'No se encontraron resultados para "$query".';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Error al buscar: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _enqueueSingle(SearchResultItem item) async {
    final net = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (net == NetworkStatus.offline) {
      setState(() {
        _error = 'Sin conexión. Activa Wi-Fi o datos para descargar.';
      });
      return;
    }

    final localIds = (ref.read(completedTracksProvider).asData?.value ?? const [])
        .map((t) => t.id)
        .toSet();
    final wasLocal = localIds.contains(item.videoId);

    final queued = await ref
        .read(downloadManagerProvider.notifier)
        .enqueue(item, targetPlaylistId: widget.playlistId);

    if (!mounted) return;
    setState(() {
      _selected.remove(item.videoId);
      if (!queued && wasLocal) {
        _error = null;
      }
    });
  }

  Future<void> _enqueueSelected() async {
    if (_selected.isEmpty || _enqueuing) return;

    final net = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (net == NetworkStatus.offline) {
      setState(() {
        _error = 'Sin conexión. Activa Wi-Fi o datos para descargar.';
      });
      return;
    }

    setState(() => _enqueuing = true);
    final items = _selected.values.toList();
    final localIds = (ref.read(completedTracksProvider).asData?.value ?? const [])
        .map((t) => t.id)
        .toSet();
    final manager = ref.read(downloadManagerProvider.notifier);

    var queuedCount = 0;
    var linkedLocalCount = 0;
    for (final item in items) {
      final wasLocal = localIds.contains(item.videoId);
      final queued =
          await manager.enqueue(item, targetPlaylistId: widget.playlistId);
      if (queued) {
        queuedCount++;
      } else if (wasLocal) {
        linkedLocalCount++;
      }
    }

    if (!mounted) return;
    final parts = <String>[
      if (queuedCount > 0) '$queuedCount en cola de descarga',
      if (linkedLocalCount > 0) '$linkedLocalCount ya locales añadidas',
    ];
    Navigator.of(context).pop(
      parts.isEmpty
          ? 'No hubo canciones nuevas que añadir.'
          : parts.join(' · '),
    );
  }

  void _clearSearch() {
    _suggestTimer?.cancel();
    _suggestSeq++;
    _controller.clear();
    setState(() {
      _suggestions = const [];
      _results = const [];
      _error = null;
      _lastQuery = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final netStatus = ref.watch(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    final isOffline = netStatus == NetworkStatus.offline;
    final downloads = ref.watch(downloadManagerProvider);
    final localIds = (ref.watch(completedTracksProvider).asData?.value ?? const [])
        .map((t) => t.id)
        .toSet();
    final playlistIds =
        (ref.watch(playlistTracksProvider(widget.playlistId)).asData?.value ??
                const [])
            .map((t) => t.id)
            .toSet();

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.85)
        .clamp(380.0, 780.0);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: viewInsetsBottom),
        child: SizedBox(
          height: sheetHeight,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Buscar en YouTube',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Para "${widget.playlistName}"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFFB3B3B3),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (isOffline)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A1E1E),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.wifi_off_rounded,
                        size: 18,
                        color: Colors.amberAccent,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Sin conexión. Conéctate a Wi-Fi o datos para buscar y descargar.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _controller,
                  autofocus: !isOffline,
                  enabled: !isOffline,
                  textInputAction: TextInputAction.search,
                  onChanged: _onQueryChanged,
                  onSubmitted: (_) => _runSearch(),
                  decoration: InputDecoration(
                    hintText: 'Nombre de canción o artista...',
                    filled: true,
                    fillColor: const Color(0xFF242424),
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_controller.text.isNotEmpty)
                          IconButton(
                            tooltip: 'Limpiar',
                            onPressed: _clearSearch,
                            icon: const Icon(Icons.clear_rounded, size: 18),
                          ),
                        IconButton(
                          tooltip: 'Buscar',
                          onPressed:
                              isOffline || _loading ? null : () => _runSearch(),
                          icon: const Icon(Icons.arrow_forward_rounded),
                        ),
                      ],
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Canciones'),
                      selected: _musicOnly,
                      onSelected: (value) {
                        if (!value || _musicOnly) return;
                        setState(() => _musicOnly = true);
                        if (_lastQuery.isNotEmpty && !isOffline) {
                          _runSearch(_lastQuery);
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Vídeos'),
                      selected: !_musicOnly,
                      onSelected: (value) {
                        if (!value || !_musicOnly) return;
                        setState(() => _musicOnly = false);
                        if (_lastQuery.isNotEmpty && !isOffline) {
                          _runSearch(_lastQuery);
                        }
                      },
                    ),
                  ],
                ),
              ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              if (_suggestions.isNotEmpty && !_loading)
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _suggestions.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final suggestion = _suggestions[idx];
                      return ActionChip(
                        label: Text(
                          suggestion,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () => _runSearch(suggestion),
                      );
                    },
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: Colors.amberAccent,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              Expanded(
                child: _results.isEmpty && !_loading
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            isOffline
                                ? 'Cuando recuperes la conexión podrás elegir canciones directamente aquí.'
                                : 'Escribe un artista o canción sin necesidad de copiar ningún enlace.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFFB3B3B3)),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                        itemCount: _results.length,
                        itemBuilder: (context, idx) {
                          final item = _results[idx];
                          final inPlaylist = playlistIds.contains(item.videoId);
                          final isLocal = localIds.contains(item.videoId);
                          final task = downloads[item.videoId];
                          final isActive = task?.isActive ?? false;
                          final canSelect = !inPlaylist && !isActive;
                          final isChecked = _selected.containsKey(item.videoId);

                          final subtitleParts = <String>[
                            item.artist,
                            if (item.durationMs > 0)
                              formatPlayerDuration(
                                Duration(milliseconds: item.durationMs),
                              ),
                            if (inPlaylist)
                              'En la playlist'
                            else if (isLocal)
                              'En tu biblioteca',
                          ];

                          return ListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            leading: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Checkbox(
                                  value: inPlaylist || isChecked,
                                  onChanged: canSelect
                                      ? (checked) {
                                          setState(() {
                                            if (checked == true) {
                                              _selected[item.videoId] = item;
                                            } else {
                                              _selected.remove(item.videoId);
                                            }
                                          });
                                        }
                                      : null,
                                ),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: item.thumbnailUrl != null
                                      ? Image.network(
                                          item.thumbnailUrl!,
                                          width: 44,
                                          height: 44,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) =>
                                              _fallbackThumb(),
                                        )
                                      : _fallbackThumb(),
                                ),
                              ],
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              subtitleParts.join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: inPlaylist
                                    ? const Color(0xFF1DB954)
                                    : const Color(0xFFB3B3B3),
                              ),
                            ),
                            trailing: inPlaylist
                                ? const Icon(
                                    Icons.check_circle_rounded,
                                    color: Color(0xFF1DB954),
                                  )
                                : isActive
                                    ? SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(
                                          value: task?.progress,
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : IconButton(
                                        tooltip: isLocal
                                            ? 'Añadir a la playlist'
                                            : 'Descargar y añadir',
                                        onPressed: isOffline
                                            ? null
                                            : () => _enqueueSingle(item),
                                        icon: Icon(
                                          isLocal
                                              ? Icons.playlist_add_rounded
                                              : Icons.download_rounded,
                                        ),
                                      ),
                            onTap: canSelect
                                ? () {
                                    setState(() {
                                      if (isChecked) {
                                        _selected.remove(item.videoId);
                                      } else {
                                        _selected[item.videoId] = item;
                                      }
                                    });
                                  }
                                : null,
                          );
                        },
                      ),
              ),
              if (_selected.isNotEmpty)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: const BoxDecoration(
                    color: Color(0xFF202020),
                    border: Border(
                      top: BorderSide(color: Color(0xFF2F2F2F)),
                    ),
                  ),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed:
                            _enqueuing ? null : () => setState(_selected.clear),
                        child: const Text('Limpiar'),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _enqueuing ? null : _enqueueSelected,
                          icon: const Icon(Icons.download_rounded),
                          label: Text(
                            _enqueuing
                                ? 'Añadiendo...'
                                : 'Añadir / descargar (${_selected.length})',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackThumb() {
    return Container(
      width: 44,
      height: 44,
      color: const Color(0xFF282828),
      child: const Icon(Icons.music_note_rounded, size: 20),
    );
  }
}
