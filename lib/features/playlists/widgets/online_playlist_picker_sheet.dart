import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/connectivity_service.dart';
import '../../../core/network/network_providers.dart';
import '../../search/search_providers.dart';
import '../models/playlist_search_item.dart';

Future<String?> showOnlinePlaylistPickerSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF181818),
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _OnlinePlaylistPickerSheet(),
  );
}

class _OnlinePlaylistPickerSheet extends ConsumerStatefulWidget {
  const _OnlinePlaylistPickerSheet();

  @override
  ConsumerState<_OnlinePlaylistPickerSheet> createState() =>
      _OnlinePlaylistPickerSheetState();
}

class _OnlinePlaylistPickerSheetState
    extends ConsumerState<_OnlinePlaylistPickerSheet> {
  final TextEditingController _controller = TextEditingController();
  bool _loading = false;
  String? _error;
  List<PlaylistSearchItem> _results = const [];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static bool _isPlaylistUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return false;
    final host = uri.host.toLowerCase();
    final isYt = host == 'youtu.be' ||
        host.endsWith('youtube.com') ||
        host.endsWith('youtube-nocookie.com');
    return isYt &&
        (uri.queryParameters.containsKey('list') ||
            uri.path.contains('/playlist'));
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    final net = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (net == NetworkStatus.offline) {
      setState(() {
        _error = 'Sin conexión. Activa Wi-Fi o datos para buscar playlists.';
      });
      return;
    }

    if (_isPlaylistUrl(text)) {
      Navigator.of(context).pop(text);
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final items = await ref
          .read(newPipeQueryClientProvider)
          .searchPlaylists(text, limit: 15);
      if (!mounted) return;
      setState(() {
        _results = items;
        if (items.isEmpty) {
          _error = 'No se encontraron playlists para "$text".';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Error buscando playlists: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final netStatus = ref.watch(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    final isOffline = netStatus == NetworkStatus.offline;
    final isUrl = _isPlaylistUrl(_controller.text);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.78)
        .clamp(360.0, 720.0);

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
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Importar playlist de YouTube',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Busca por nombre o pega una URL. No descarga nada sin confirmar.',
                            style: TextStyle(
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
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _controller,
                  autofocus: !isOffline,
                  enabled: !isOffline,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    hintText: 'Nombre de playlist o enlace ?list=...',
                    filled: true,
                    fillColor: const Color(0xFF242424),
                    prefixIcon: Icon(
                      isUrl ? Icons.link_rounded : Icons.search_rounded,
                    ),
                    suffixIcon: _controller.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Limpiar',
                            onPressed: () {
                              _controller.clear();
                              setState(() {
                                _results = const [];
                                _error = null;
                              });
                            },
                            icon: const Icon(Icons.clear_rounded, size: 18),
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
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: isOffline || _loading || _controller.text.trim().isEmpty
                        ? null
                        : _submit,
                    icon: Icon(
                      isUrl
                          ? Icons.cloud_download_outlined
                          : Icons.search_rounded,
                    ),
                    label: Text(isUrl ? 'Importar enlace' : 'Buscar playlists'),
                  ),
                ),
              ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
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
                                ? 'Sin conexión. Activa Wi-Fi o datos para buscar playlists.'
                                : 'Ejemplo: "Top España", "Entrenar gym" o pega directamente el enlace de la lista.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFFB3B3B3)),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                        itemCount: _results.length,
                        itemBuilder: (_, idx) {
                          final item = _results[idx];
                          final subtitle = [
                            item.uploader,
                            if (item.streamCount > 0)
                              '${item.streamCount} canciones',
                          ].join(' · ');

                          return ListTile(
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: item.thumbnailUrl != null
                                  ? Image.network(
                                      item.thumbnailUrl!,
                                      width: 50,
                                      height: 50,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) =>
                                          _fallbackThumb(),
                                    )
                                  : _fallbackThumb(),
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFFB3B3B3),
                              ),
                            ),
                            trailing:
                                const Icon(Icons.chevron_right_rounded),
                            onTap: () => Navigator.of(context).pop(item.url),
                          );
                        },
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
      width: 50,
      height: 50,
      color: const Color(0xFF282828),
      child: const Icon(Icons.queue_music_rounded),
    );
  }
}
