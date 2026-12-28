import '../../core/utils/error_formatter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/connectivity_service.dart';
import '../../core/network/network_providers.dart';
import '../../core/storage/storage_manager.dart';
import '../player/player_providers.dart';
import 'models/search_result.dart';
import 'search_providers.dart';
import 'services/download_manager.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.onGoToLibrary});

  final VoidCallback? onGoToLibrary;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _inputController = TextEditingController();

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final status = ref.read(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    if (status == NetworkStatus.offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sin conexión. Activa Wi-Fi o datos para buscar.'),
        ),
      );
      return;
    }
    await ref
        .read(searchControllerProvider.notifier)
        .submitSearch(_inputController.text);
  }

  Future<void> _playCompleted(String videoId) async {
    final tracks = ref.read(completedTracksProvider).asData?.value ?? const [];
    final index = tracks.indexWhere((t) => t.id == videoId);
    if (index == -1) return;
    final items = tracks.map(trackToMediaItem).toList();
    await ref.read(audioHandlerProvider).playQueue(items, initialIndex: index);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      downloadManagerProvider,
      (prev, next) {
        if (!mounted) return;
        final isTopRoute = ModalRoute.of(context)?.isCurrent ?? true;
        if (!isTopRoute) return;

        final messenger = ScaffoldMessenger.of(context);
        final failedMessages = <String>[];
        String? lastCompletedTitle;

        for (final entry in next.entries) {
          final before = prev?[entry.key]?.status;
          final after = entry.value.status;
          if (before == after) continue;

          if (after == DownloadTaskStatus.completed) {
            lastCompletedTitle = entry.value.item.title;
          } else if (after == DownloadTaskStatus.failed) {
            failedMessages.add(
              formatUserError(
                entry.value.errorMessage ?? 'Error al descargar la canción.',
                maxLength: 90,
              ),
            );
          }
        }

        if (failedMessages.isNotEmpty) {
          final message = failedMessages.length == 1
              ? failedMessages.first
              : '${failedMessages.length} descargas fallaron. Revisa tu conexión.';

          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
              backgroundColor: const Color(0xFF262626),
              content: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Colors.redAccent,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          );
        } else if (lastCompletedTitle != null) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
              content: Text(
                'Descargada: $lastCompletedTitle',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        }
      },
    );

    final networkStatus = ref.watch(networkStatusProvider).asData?.value ??
        NetworkStatus.checking;
    final isOffline = networkStatus == NetworkStatus.offline;
    final searchState = ref.watch(searchControllerProvider);
    final downloads = ref.watch(downloadManagerProvider);
    final completedIds = ref.watch(completedTrackIdsProvider);

    final visibleDownloads = downloads.values
        .where((d) => d.status != DownloadTaskStatus.completed)
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Buscar',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: const Color(0xFF121212),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _ConnectionBadge(status: networkStatus),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _inputController,
              enabled: !isOffline,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: isOffline
                    ? 'Sin conexión a Internet'
                    : 'Buscar canción, artista o pegar enlace...',
                filled: true,
                fillColor: const Color(0xFF202020),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_inputController.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Limpiar',
                        onPressed: () {
                          _inputController.clear();
                          ref.read(searchControllerProvider.notifier).clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                    IconButton(
                      tooltip: 'Buscar',
                      onPressed: isOffline ? null : _submit,
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                  ],
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (!isOffline)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('Canciones'),
                    selected: searchState.musicOnly,
                    onSelected: (_) => ref
                        .read(searchControllerProvider.notifier)
                        .setMusicOnly(true),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Vídeos'),
                    selected: !searchState.musicOnly,
                    onSelected: (_) => ref
                        .read(searchControllerProvider.notifier)
                        .setMusicOnly(false),
                  ),
                ],
              ),
            ),
          if (visibleDownloads.isNotEmpty)
            _DownloadsBanner(
              tasks: visibleDownloads,
              onCancel: (id) =>
                  ref.read(downloadManagerProvider.notifier).cancel(id),
              onRetry: (item) =>
                  ref.read(downloadManagerProvider.notifier).enqueue(item),
              onDismiss: (id) =>
                  ref.read(downloadManagerProvider.notifier).dismiss(id),
            ),
          Expanded(
            child: _buildBody(
              isOffline: isOffline,
              networkStatus: networkStatus,
              searchState: searchState,
              downloads: downloads,
              completedIds: completedIds,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody({
    required bool isOffline,
    required NetworkStatus networkStatus,
    required SearchUiState searchState,
    required Map<String, DownloadTaskState> downloads,
    required Set<String> completedIds,
  }) {
    if (isOffline) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            color: const Color(0xFF1E1E1E),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.wifi_off_rounded,
                    size: 48,
                    color: Color(0xFFB3B3B3),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Estás sin conexión',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Puedes seguir escuchando tu música descargada en Biblioteca. Cuando vuelva la red se habilitarán búsqueda y descargas automáticamente.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFFB3B3B3), fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: widget.onGoToLibrary,
                        icon: const Icon(Icons.library_music_rounded),
                        label: const Text('Ir a Biblioteca'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            ref.read(connectivityServiceProvider).checkNow(),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Reintentar red'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (searchState.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (searchState.errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Colors.redAccent,
                size: 40,
              ),
              const SizedBox(height: 8),
              Text(
                searchState.errorMessage!,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFB3B3B3)),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Reintentar búsqueda'),
              ),
            ],
          ),
        ),
      );
    }

    if (!searchState.hasSearched) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            networkStatus == NetworkStatus.checking
                ? 'Comprobando conexión...'
                : 'Busca una canción o pega un enlace de YouTube para guardarla sin conexión.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFFB3B3B3)),
          ),
        ),
      );
    }

    if (searchState.results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'No se encontraron resultados.',
                style: TextStyle(color: Color(0xFFB3B3B3)),
              ),
              if (searchState.musicOnly) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => ref
                      .read(searchControllerProvider.notifier)
                      .setMusicOnly(false),
                  child: const Text('Probar en Vídeos'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      itemCount: searchState.results.length,
      itemBuilder: (context, index) {
        final item = searchState.results[index];
        final isCompleted = completedIds.contains(item.videoId);
        final task = downloads[item.videoId];

        return _SearchResultTile(
          item: item,
          isCompleted: isCompleted,
          task: task,
          onDownload: () =>
              ref.read(downloadManagerProvider.notifier).enqueue(item),
          onCancel: () =>
              ref.read(downloadManagerProvider.notifier).cancel(item.videoId),
          onPlay: () => _playCompleted(item.videoId),
        );
      },
    );
  }
}

class _ConnectionBadge extends StatelessWidget {
  const _ConnectionBadge({required this.status});

  final NetworkStatus status;

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (status) {
      NetworkStatus.online => (const Color(0xFF1DB954), 'Online'),
      NetworkStatus.offline => (Colors.orangeAccent, 'Offline'),
      NetworkStatus.checking => (Colors.white54, 'Comprobando'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _DownloadsBanner extends StatefulWidget {
  const _DownloadsBanner({
    required this.tasks,
    required this.onCancel,
    required this.onRetry,
    required this.onDismiss,
  });

  final List<DownloadTaskState> tasks;
  final void Function(String videoId) onCancel;
  final void Function(SearchResultItem item) onRetry;
  final void Function(String videoId) onDismiss;

  @override
  State<_DownloadsBanner> createState() => _DownloadsBannerState();
}

class _DownloadsBannerState extends State<_DownloadsBanner> {
  bool _expanded = false;

  static int _priority(DownloadTaskStatus status) => switch (status) {
        DownloadTaskStatus.downloading => 0,
        DownloadTaskStatus.resolving => 1,
        DownloadTaskStatus.retrying => 2,
        DownloadTaskStatus.failed => 3,
        DownloadTaskStatus.queued => 4,
        DownloadTaskStatus.completed => 5,
      };

  static String _statusLabel(DownloadTaskState task) {
    return switch (task.status) {
      DownloadTaskStatus.queued => 'En cola...',
      DownloadTaskStatus.resolving => 'Resolviendo audio...',
      DownloadTaskStatus.retrying => 'Reintentando (${task.retryCount}/3)...',
      DownloadTaskStatus.downloading => task.totalBytes > 0
          ? '${StorageManager.formatBytes(task.receivedBytes)} / ${StorageManager.formatBytes(task.totalBytes)}'
          : 'Descargando ${StorageManager.formatBytes(task.receivedBytes)}',
      DownloadTaskStatus.failed => task.errorMessage ?? 'Error de descarga',
      DownloadTaskStatus.completed => 'Completada',
    };
  }

  Widget _buildTaskRow(DownloadTaskState task) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  task.item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _statusLabel(task),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: task.status == DownloadTaskStatus.failed
                        ? Colors.redAccent
                        : const Color(0xFFB3B3B3),
                  ),
                ),
                if (task.isActive) ...[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: task.progress,
                    minHeight: 3,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (task.isActive)
            IconButton(
              tooltip: 'Cancelar',
              onPressed: () => widget.onCancel(task.item.videoId),
              icon: const Icon(Icons.close_rounded, size: 20),
            )
          else ...[
            IconButton(
              tooltip: 'Reintentar',
              onPressed: () => widget.onRetry(task.item),
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
            IconButton(
              tooltip: 'Ocultar',
              onPressed: () => widget.onDismiss(task.item.videoId),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sorted = List<DownloadTaskState>.of(widget.tasks)
      ..sort((a, b) => _priority(a.status).compareTo(_priority(b.status)));

    var activeCount = 0;
    var queuedCount = 0;
    var failedCount = 0;
    DownloadTaskState? topActive;

    for (final t in sorted) {
      switch (t.status) {
        case DownloadTaskStatus.downloading:
        case DownloadTaskStatus.resolving:
        case DownloadTaskStatus.retrying:
          activeCount++;
          topActive ??= t;
        case DownloadTaskStatus.queued:
          queuedCount++;
        case DownloadTaskStatus.failed:
          failedCount++;
        case DownloadTaskStatus.completed:
          break;
      }
    }

    final summaryParts = <String>[
      if (activeCount > 0)
        '$activeCount ${activeCount == 1 ? 'activa' : 'activas'}',
      if (queuedCount > 0) '$queuedCount en cola',
      if (failedCount > 0)
        '$failedCount ${failedCount == 1 ? 'error' : 'errores'}',
    ];
    final summary = summaryParts.isEmpty
        ? '${sorted.length} descargas'
        : summaryParts.join(' · ');

    final single = sorted.length == 1;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: const Color(0xFF1A221D),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (single)
                _buildTaskRow(sorted.first)
              else ...[
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          activeCount > 0
                              ? Icons.downloading_rounded
                              : failedCount > 0
                                  ? Icons.error_outline_rounded
                                  : Icons.schedule_rounded,
                          size: 18,
                          color: activeCount > 0
                              ? const Color(0xFF1DB954)
                              : failedCount > 0
                                  ? Colors.redAccent
                                  : const Color(0xFFB3B3B3),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          _expanded ? 'Ocultar' : 'Ver',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1DB954),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          _expanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: const Color(0xFF1DB954),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!_expanded && topActive != null) _buildTaskRow(topActive),
                if (_expanded) ...[
                  const Divider(height: 8, color: Color(0xFF2B352E)),
                  if (sorted.length <= 3)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final task in sorted) _buildTaskRow(task),
                          ],
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      height: 220,
                      child: ListView.builder(
                        itemCount: sorted.length,
                        itemBuilder: (_, index) => _buildTaskRow(sorted[index]),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    required this.item,
    required this.isCompleted,
    required this.task,
    required this.onDownload,
    required this.onCancel,
    required this.onPlay,
  });

  final SearchResultItem item;
  final bool isCompleted;
  final DownloadTaskState? task;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final details = [
      item.artist,
      if (item.durationMs > 0)
        formatPlayerDuration(Duration(milliseconds: item.durationMs)),
      if (isCompleted) 'En biblioteca',
    ].join(' · ');

    final isActive = task?.isActive ?? false;

    Widget trailing;
    if (isCompleted) {
      trailing = const Icon(
        Icons.check_circle_rounded,
        color: Color(0xFF1DB954),
      );
    } else if (isActive) {
      trailing = SizedBox(
        width: 40,
        height: 40,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircularProgressIndicator(
              value: task?.progress,
              strokeWidth: 2.5,
            ),
            IconButton(
              padding: EdgeInsets.zero,
              tooltip: 'Cancelar',
              onPressed: onCancel,
              icon: const Icon(Icons.close_rounded, size: 16),
            ),
          ],
        ),
      );
    } else if (task?.status == DownloadTaskStatus.failed) {
      trailing = IconButton(
        tooltip: 'Reintentar descarga',
        onPressed: onDownload,
        icon: const Icon(Icons.refresh_rounded, color: Colors.redAccent),
      );
    } else {
      trailing = IconButton(
        tooltip: 'Descargar para offline',
        onPressed: onDownload,
        icon: const Icon(Icons.download_rounded),
      );
    }

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      leading: _RemoteThumb(url: item.thumbnailUrl),
      title: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: isCompleted ? const Color(0xFF1DB954) : Colors.white,
        ),
      ),
      subtitle: Text(
        details,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFFB3B3B3), fontSize: 12),
      ),
      trailing: trailing,
      onTap: () {
        if (isCompleted) {
          onPlay();
        } else if (!isActive) {
          onDownload();
        }
      },
    );
  }
}

class _RemoteThumb extends StatelessWidget {
  const _RemoteThumb({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    if (url != null && url!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          url!,
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(),
        ),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: const Color(0xFF282828),
      ),
      child: const Icon(Icons.music_note_rounded, color: Colors.white70),
    );
  }
}
