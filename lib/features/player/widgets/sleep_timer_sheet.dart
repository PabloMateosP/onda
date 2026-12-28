import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../onda_audio_handler.dart';
import '../player_providers.dart';

Future<void> showSleepTimerSheet(
  BuildContext context,
  OndaAudioHandler handler,
) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF181818),
    showDragHandle: true,
    builder: (_) => _SleepTimerSheet(handler: handler),
  );
}

class SleepTimerButton extends ConsumerStatefulWidget {
  const SleepTimerButton({super.key});

  @override
  ConsumerState<SleepTimerButton> createState() => _SleepTimerButtonState();
}

class _SleepTimerButtonState extends ConsumerState<SleepTimerButton> {
  StreamSubscription<SleepTimerState>? _sub;
  Timer? _ticker;
  SleepTimerState _state = const SleepTimerState.off();

  @override
  void initState() {
    super.initState();
    final handler = ref.read(audioHandlerProvider);
    _state = handler.sleepTimerState;
    _syncTicker();
    _sub = handler.sleepTimerStream.listen((next) {
      if (!mounted) return;
      setState(() => _state = next);
      _syncTicker();
    });
  }

  void _syncTicker() {
    _ticker?.cancel();
    if (_state.mode == SleepTimerMode.countdown) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  String _formatRemaining(DateTime deadline) {
    final diff = deadline.difference(DateTime.now());
    if (diff <= Duration.zero) return '0:00';
    final totalSecs = diff.inSeconds;
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final handler = ref.read(audioHandlerProvider);
    final active = _state.isActive;
    final label = switch (_state.mode) {
      SleepTimerMode.countdown =>
        _state.deadline != null ? _formatRemaining(_state.deadline!) : '',
      SleepTimerMode.endOfTrack => 'Fin',
      SleepTimerMode.off => '',
    };

    if (!active) {
      return IconButton(
        tooltip: 'Temporizador de apagado',
        onPressed: () => showSleepTimerSheet(context, handler),
        icon: const Icon(Icons.bedtime_outlined),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: const Color(0xFF1DB954),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 36),
        ),
        onPressed: () => showSleepTimerSheet(context, handler),
        icon: const Icon(Icons.bedtime_rounded, size: 18),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _SleepTimerSheet extends StatelessWidget {
  const _SleepTimerSheet({required this.handler});

  final OndaAudioHandler handler;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SleepTimerState>(
      stream: handler.sleepTimerStream,
      initialData: handler.sleepTimerState,
      builder: (context, snapshot) {
        final current = snapshot.data ?? const SleepTimerState.off();

        void selectMinutes(int minutes) {
          handler.setSleepTimer(Duration(minutes: minutes));
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('Onda se pausará en $minutes minutos.'),
            ),
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Temporizador de apagado',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const Divider(height: 1),
              for (final mins in const [15, 30, 45, 60])
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: Text('$mins minutos'),
                  onTap: () => selectMinutes(mins),
                ),
              ListTile(
                leading: Icon(
                  Icons.music_note_rounded,
                  color: current.mode == SleepTimerMode.endOfTrack
                      ? const Color(0xFF1DB954)
                      : null,
                ),
                title: const Text('Al terminar la canción actual'),
                trailing: current.mode == SleepTimerMode.endOfTrack
                    ? const Icon(Icons.check_rounded, color: Color(0xFF1DB954))
                    : null,
                onTap: () {
                  handler.setSleepAtEndOfTrack();
                  Navigator.of(context).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text('Onda se pausará al terminar esta canción.'),
                    ),
                  );
                },
              ),
              if (current.isActive) ...[
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.cancel_outlined,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Desactivar temporizador',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () {
                    handler.cancelSleepTimer();
                    Navigator.of(context).pop();
                  },
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}
