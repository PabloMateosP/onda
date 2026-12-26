import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../player_providers.dart';

Future<void> showOndaQueueSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF181818),
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _OndaQueueSheet(),
  );
}

class _OndaQueueSheet extends ConsumerWidget {
  const _OndaQueueSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(queueProvider).asData?.value ?? const [];
    final currentId = ref.watch(currentMediaItemProvider).asData?.value?.id;
    final handler = ref.read(audioHandlerProvider);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cola (${queue.length})',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (queue.isNotEmpty)
                    TextButton.icon(
                      onPressed: () async {
                        await handler.clearQueue();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      icon: const Icon(Icons.clear_all_rounded, size: 18),
                      label: const Text('Vaciar'),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: queue.isEmpty
                  ? const Center(
                      child: Text(
                        'La cola está vacía.',
                        style: TextStyle(color: Color(0xFFB3B3B3)),
                      ),
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: queue.length,
                      onReorderItem: (oldIndex, newIndex) {
                        handler.moveQueueItem(oldIndex, newIndex);
                      },
                      itemBuilder: (context, index) {
                        final item = queue[index];
                        final isCurrent = item.id == currentId;

                        return ListTile(
                          key: ValueKey('${item.id}_$index'),
                          leading: ReorderableDragStartListener(
                            index: index,
                            child: const Padding(
                              padding: EdgeInsets.all(6),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                color: Color(0xFF9E9E9E),
                              ),
                            ),
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isCurrent
                                  ? const Color(0xFF1DB954)
                                  : Colors.white,
                            ),
                          ),
                          subtitle: Text(
                            item.artist ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFB3B3B3),
                              fontSize: 12,
                            ),
                          ),
                          trailing: IconButton(
                            tooltip: 'Quitar de la cola',
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: Color(0xFFB3B3B3),
                            ),
                            onPressed: () => handler.removeQueueItemAt(index),
                          ),
                          onTap: () => handler.skipToQueueItem(index),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
