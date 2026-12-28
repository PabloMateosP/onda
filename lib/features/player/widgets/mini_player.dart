import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../now_playing_page.dart';
import '../onda_audio_handler.dart';
import '../player_providers.dart';

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(currentMediaItemProvider).asData?.value;
    if (item == null) {
      return const SizedBox.shrink();
    }

    final state = ref.watch(playbackStateProvider).asData?.value;
    final position =
        ref.watch(positionProvider).asData?.value ?? Duration.zero;
    final duration = ref.watch(durationProvider).asData?.value ??
        item.duration ??
        Duration.zero;
    final isPlaying = state?.playing ?? false;
    final handler = ref.read(audioHandlerProvider);

    final progress = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (details) {
          final vx = details.primaryVelocity ?? 0;
          if (vx < -250) {
            HapticFeedback.selectionClick();
            handler.skipToNext();
          } else if (vx > 250) {
            HapticFeedback.selectionClick();
            handler.skipToPrevious();
          }
        },
        child: Material(
          color: const Color(0xFF282828),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => const NowPlayingPage(),
                ),
              );
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Row(
                    children: [
                      _MiniArtwork(artUri: item.artUri),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    item.artist ?? 'Desconocido',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFB3B3B3),
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                StreamBuilder<SleepTimerState>(
                                  stream: handler.sleepTimerStream,
                                  initialData: handler.sleepTimerState,
                                  builder: (context, snap) {
                                    if (!(snap.data?.isActive ?? false)) {
                                      return const SizedBox.shrink();
                                    }
                                    return const Padding(
                                      padding: EdgeInsets.only(left: 6),
                                      child: Icon(
                                        Icons.bedtime_rounded,
                                        size: 13,
                                        color: Color(0xFF1DB954),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: isPlaying ? 'Pausar' : 'Reproducir',
                        onPressed: () =>
                            isPlaying ? handler.pause() : handler.play(),
                        icon: Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 30,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Siguiente',
                        onPressed: handler.skipToNext,
                        icon: const Icon(Icons.skip_next_rounded, size: 26),
                      ),
                    ],
                  ),
                ),
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 2,
                  backgroundColor: Colors.white12,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    Color(0xFF1DB954),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniArtwork extends StatelessWidget {
  const _MiniArtwork({required this.artUri});

  final Uri? artUri;

  @override
  Widget build(BuildContext context) {
    if (artUri != null && artUri!.scheme == 'file') {
      final file = File.fromUri(artUri!);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.file(file, width: 42, height: 42, fit: BoxFit.cover),
        );
      }
    }
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        gradient: const LinearGradient(
          colors: [Color(0xFF1DB954), Color(0xFF115E31)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Icon(Icons.music_note_rounded, color: Colors.white, size: 22),
    );
  }
}
