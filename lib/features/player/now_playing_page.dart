import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'player_providers.dart';

class NowPlayingPage extends ConsumerStatefulWidget {
  const NowPlayingPage({super.key});

  @override
  ConsumerState<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends ConsumerState<NowPlayingPage> {
  double? _dragValueMs;

  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      showDragHandle: true,
      builder: (_) => const _QueueSheetContent(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = ref.watch(currentMediaItemProvider).asData?.value;
    final state = ref.watch(playbackStateProvider).asData?.value;
    final position =
        ref.watch(positionProvider).asData?.value ?? Duration.zero;
    final duration = ref.watch(durationProvider).asData?.value ??
        item?.duration ??
        Duration.zero;
    final queue = ref.watch(queueProvider).asData?.value ?? const <MediaItem>[];
    final handler = ref.read(audioHandlerProvider);

    if (item == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF121212),
        appBar: AppBar(backgroundColor: Colors.transparent),
        body: const Center(
          child: Text('No hay ninguna canción seleccionada.'),
        ),
      );
    }

    final isPlaying = state?.playing ?? false;
    final shuffleEnabled = state?.shuffleMode == AudioServiceShuffleMode.all;
    final repeatMode = state?.repeatMode ?? AudioServiceRepeatMode.none;

    final maxMs = duration.inMilliseconds.toDouble();
    final sliderMax = maxMs > 0 ? maxMs : 1.0;
    final sliderValue = (_dragValueMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, sliderMax);
    final displayedPosition = Duration(milliseconds: sliderValue.round());

    final codec = (item.extras?['codec'] as String?)?.toUpperCase() ?? '';
    final bitrate = (item.extras?['bitrateKbps'] as num?)?.toInt() ?? 0;
    final qualityLabel = [
      if (codec.isNotEmpty) codec,
      if (bitrate > 0) '$bitrate kbps',
      'Local',
    ].join(' · ');

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Cerrar',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
        ),
        title: const Column(
          children: [
            Text(
              'REPRODUCIENDO DESDE BIBLIOTECA',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.8,
                color: Color(0xFFB3B3B3),
              ),
            ),
            SizedBox(height: 2),
            Text(
              'Onda · Sin conexión',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Ver cola',
            onPressed: () => _showQueueSheet(context),
            icon: const Icon(Icons.queue_music_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Column(
            children: [
              const Spacer(),
              AspectRatio(
                aspectRatio: 1,
                child: _LargeArtwork(artUri: item.artUri),
              ),
              const Spacer(),
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.artist ?? 'Desconocido',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        color: Color(0xFFB3B3B3),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F2B23),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        qualityLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF1DB954),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayColor: Colors.white24,
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                ),
                child: Slider(
                  value: sliderValue,
                  max: sliderMax,
                  onChangeStart: maxMs > 0
                      ? (v) => setState(() => _dragValueMs = v)
                      : null,
                  onChanged: maxMs > 0
                      ? (v) => setState(() => _dragValueMs = v)
                      : null,
                  onChangeEnd: maxMs > 0
                      ? (v) async {
                          await handler.seek(
                            Duration(milliseconds: v.round()),
                          );
                          if (mounted) {
                            setState(() => _dragValueMs = null);
                          }
                        }
                      : null,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatPlayerDuration(displayedPosition),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFB3B3B3),
                      ),
                    ),
                    Text(
                      formatPlayerDuration(duration),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFB3B3B3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: 'Aleatorio',
                    onPressed: handler.toggleShuffle,
                    icon: Icon(
                      Icons.shuffle_rounded,
                      size: 26,
                      color: shuffleEnabled
                          ? const Color(0xFF1DB954)
                          : const Color(0xFFB3B3B3),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Anterior',
                    onPressed: handler.skipToPrevious,
                    icon: const Icon(Icons.skip_previous_rounded, size: 42),
                  ),
                  SizedBox(
                    width: 68,
                    height: 68,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        shape: const CircleBorder(),
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: () =>
                          isPlaying ? handler.pause() : handler.play(),
                      child: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 40,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Siguiente',
                    onPressed: handler.skipToNext,
                    icon: const Icon(Icons.skip_next_rounded, size: 42),
                  ),
                  IconButton(
                    tooltip: 'Repetición',
                    onPressed: handler.cycleRepeatMode,
                    icon: Icon(
                      repeatMode == AudioServiceRepeatMode.one
                          ? Icons.repeat_one_rounded
                          : Icons.repeat_rounded,
                      size: 26,
                      color: repeatMode == AudioServiceRepeatMode.none
                          ? const Color(0xFFB3B3B3)
                          : const Color(0xFF1DB954),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => _showQueueSheet(context),
                icon: const Icon(Icons.queue_music_rounded, size: 18),
                label: Text(
                  'Cola (${queue.length}) · '
                  '${repeatMode == AudioServiceRepeatMode.one ? 'Repetir una' : repeatMode == AudioServiceRepeatMode.all ? 'Repetir todo' : 'Sin repetir'}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _LargeArtwork extends StatelessWidget {
  const _LargeArtwork({required this.artUri});

  final Uri? artUri;

  @override
  Widget build(BuildContext context) {
    if (artUri != null && artUri!.scheme == 'file') {
      final file = File.fromUri(artUri!);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.file(file, fit: BoxFit.cover),
        );
      }
    }
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          colors: [Color(0xFF1DB954), Color(0xFF193622), Color(0xFF181818)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 24,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: const Center(
        child: Icon(Icons.music_note_rounded, size: 96, color: Colors.white70),
      ),
    );
  }
}

class _QueueSheetContent extends ConsumerWidget {
  const _QueueSheetContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(queueProvider).asData?.value ?? const <MediaItem>[];
    final currentIndex =
        ref.watch(playbackStateProvider).asData?.value.queueIndex;
    final handler = ref.read(audioHandlerProvider);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Row(
              children: [
                Text(
                  'Cola de reproducción (${queue.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: queue.length,
              itemBuilder: (context, index) {
                final item = queue[index];
                final active = index == currentIndex;
                return ListTile(
                  leading: Icon(
                    active
                        ? Icons.graphic_eq_rounded
                        : Icons.music_note_rounded,
                    color: active ? const Color(0xFF1DB954) : Colors.white54,
                  ),
                  title: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? const Color(0xFF1DB954) : Colors.white,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                  subtitle: Text(
                    item.artist ?? 'Desconocido',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    handler.skipToQueueItem(index);
                    Navigator.of(context).pop();
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
