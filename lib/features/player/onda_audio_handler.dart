import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/settings/app_settings.dart';

enum SleepTimerMode { off, countdown, endOfTrack }

class SleepTimerState {
  const SleepTimerState({
    required this.mode,
    this.deadline,
  });

  const SleepTimerState.off() : this(mode: SleepTimerMode.off);

  final SleepTimerMode mode;
  final DateTime? deadline;

  bool get isActive => mode != SleepTimerMode.off;
}

class OndaAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  OndaAudioHandler() {
    _init();
  }

  final AppSettings _settings = AppSettings();
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudnessEnhancer = AndroidLoudnessEnhancer();

  late final AudioPlayer _player = AudioPlayer(
    audioPipeline: AudioPipeline(
      androidAudioEffects: [
        _equalizer,
        _loudnessEnhancer,
      ],
    ),
  );

  final List<StreamSubscription<Object?>> _subscriptions = [];
  final StreamController<SleepTimerState> _sleepController =
      StreamController<SleepTimerState>.broadcast();

  SleepTimerState _sleepState = const SleepTimerState.off();
  Timer? _sleepTimer;
  String? _sleepTargetTrackId;
  bool _suppressEndOfTrackPause = false;

  List<double> _pendingEqGains = const <double>[];
  bool _eqBandsApplied = false;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  AndroidEqualizer get equalizer => _equalizer;
  AndroidLoudnessEnhancer get loudnessEnhancer => _loudnessEnhancer;

  SleepTimerState get sleepTimerState => _sleepState;
  Stream<SleepTimerState> get sleepTimerStream => _sleepController.stream;

  void _init() {
    unawaited(() async {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    }());

    unawaited(_loadSavedAudioEffects());

    _subscriptions.add(
      _player.playbackEventStream.listen(_broadcastState),
    );

    _subscriptions.add(
      _player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.ready) {
          unawaited(_applyPendingEqBandsIfNeeded());
        }
        if (_sleepState.mode == SleepTimerMode.endOfTrack &&
            state.processingState == ProcessingState.completed) {
          unawaited(_triggerSleepPause());
        }
        _broadcastState(_player.playbackEvent);
      }),
    );

    _subscriptions.add(
      _player.currentIndexStream.listen((_) {
        _syncCurrentMediaItem();
      }),
    );

    _subscriptions.add(
      _player.sequenceStateStream.listen((_) {
        _syncCurrentMediaItem();
        _broadcastState(_player.playbackEvent);
      }),
    );

    _subscriptions.add(
      _player.durationStream.listen((duration) {
        if (duration == null || duration <= Duration.zero) return;
        final sourceTag = _player.sequenceState.currentSource?.tag;
        if (sourceTag is! MediaItem) {
          _syncCurrentMediaItem(durationOverride: duration);
          return;
        }

        final items = List<MediaItem>.from(queue.value);
        final index = _player.currentIndex;
        if (index != null &&
            index >= 0 &&
            index < items.length &&
            items[index].id == sourceTag.id &&
            items[index].duration != duration) {
          items[index] = sourceTag.copyWith(duration: duration);
          queue.add(items);
        }
        _syncCurrentMediaItem(durationOverride: duration);
      }),
    );

    _subscriptions.add(
      _player.shuffleModeEnabledStream.listen((_) {
        _broadcastState(_player.playbackEvent);
      }),
    );

    _subscriptions.add(
      _player.loopModeStream.listen((_) {
        _broadcastState(_player.playbackEvent);
      }),
    );
  }

  Future<void> _loadSavedAudioEffects() async {
    if (!Platform.isAndroid) return;
    try {
      final loudnessEnabled = await _settings.getLoudnessEnabled();
      final loudnessGainDb = await _settings.getLoudnessGainDb();
      final eqEnabled = await _settings.getEqualizerEnabled();
      final eqGains = await _settings.getEqualizerBandGains();

      _pendingEqGains = eqGains;
      await _loudnessEnhancer.setTargetGain(loudnessGainDb);
      await _loudnessEnhancer.setEnabled(loudnessEnabled);
      await _equalizer.setEnabled(eqEnabled);
    } catch (_) {}
  }

  Future<void> _applyPendingEqBandsIfNeeded() async {
    if (!Platform.isAndroid || _eqBandsApplied || _pendingEqGains.isEmpty) {
      return;
    }
    _eqBandsApplied = true;
    try {
      final params = await _equalizer.parameters
          .timeout(const Duration(seconds: 2));
      for (var i = 0;
          i < params.bands.length && i < _pendingEqGains.length;
          i++) {
        final clamped = _pendingEqGains[i]
            .clamp(params.minDecibels, params.maxDecibels)
            .toDouble();
        await params.bands[i].setGain(clamped);
      }
    } catch (_) {
      _eqBandsApplied = false;
    }
  }

  Future<void> setLoudnessEnabled(bool enabled) async {
    await _settings.setLoudnessEnabled(enabled);
    if (!Platform.isAndroid) return;
    try {
      await _loudnessEnhancer.setEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setLoudnessGainDb(double gainDb) async {
    final clamped = gainDb
        .clamp(AppSettings.minLoudnessGainDb, AppSettings.maxLoudnessGainDb)
        .toDouble();
    await _settings.setLoudnessGainDb(clamped);
    if (!Platform.isAndroid) return;
    try {
      await _loudnessEnhancer.setTargetGain(clamped);
    } catch (_) {}
  }

  Future<void> setEqualizerEnabled(bool enabled) async {
    await _settings.setEqualizerEnabled(enabled);
    if (!Platform.isAndroid) return;
    try {
      await _equalizer.setEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setEqualizerBandGain(int bandIndex, double gainDb) async {
    if (!Platform.isAndroid) return;
    try {
      final params = await _equalizer.parameters
          .timeout(const Duration(seconds: 2));
      if (bandIndex < 0 || bandIndex >= params.bands.length) return;
      final clamped =
          gainDb.clamp(params.minDecibels, params.maxDecibels).toDouble();
      await params.bands[bandIndex].setGain(clamped);

      final updated = [for (final band in params.bands) band.gain];
      _pendingEqGains = updated;
      _eqBandsApplied = true;
      await _settings.setEqualizerBandGains(updated);
    } catch (_) {}
  }

  Future<void> applyEqualizerGains(List<double> gainsDb) async {
    if (!Platform.isAndroid || gainsDb.isEmpty) return;
    try {
      final params = await _equalizer.parameters
          .timeout(const Duration(seconds: 2));
      final updated = <double>[];
      for (var i = 0; i < params.bands.length; i++) {
        final raw = i < gainsDb.length ? gainsDb[i] : 0.0;
        final clamped =
            raw.clamp(params.minDecibels, params.maxDecibels).toDouble();
        await params.bands[i].setGain(clamped);
        updated.add(clamped);
      }
      _pendingEqGains = updated;
      _eqBandsApplied = true;
      await _settings.setEqualizerBandGains(updated);
    } catch (_) {}
  }

  void setSleepTimer(Duration duration) {
    if (duration <= Duration.zero) {
      cancelSleepTimer();
      return;
    }
    _sleepTimer?.cancel();
    _sleepTargetTrackId = null;
    _emitSleepState(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        deadline: DateTime.now().add(duration),
      ),
    );
    _sleepTimer = Timer(duration, () {
      unawaited(_triggerSleepPause());
    });
  }

  void setSleepAtEndOfTrack() {
    final currentId = mediaItem.value?.id;
    if (currentId == null) return;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTargetTrackId = currentId;
    _emitSleepState(const SleepTimerState(mode: SleepTimerMode.endOfTrack));
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTargetTrackId = null;
    if (_sleepState.isActive) {
      _emitSleepState(const SleepTimerState.off());
    }
  }

  void _emitSleepState(SleepTimerState next) {
    _sleepState = next;
    if (!_sleepController.isClosed) {
      _sleepController.add(next);
    }
  }

  Future<void> _triggerSleepPause() async {
    cancelSleepTimer();
    await _player.pause();
    _broadcastState(_player.playbackEvent);
  }

  void _syncCurrentMediaItem({Duration? durationOverride}) {
    final sourceTag = _player.sequenceState.currentSource?.tag;
    MediaItem? base;
    if (sourceTag is MediaItem) {
      base = sourceTag;
    } else {
      final items = queue.value;
      final index = _player.currentIndex;
      if (index != null && index >= 0 && index < items.length) {
        base = items[index];
      }
    }
    if (base == null) return;

    final current = mediaItem.value;
    final resolvedDuration = durationOverride ?? _player.duration;
    final targetDuration =
        (resolvedDuration != null && resolvedDuration > Duration.zero)
            ? resolvedDuration
            : (current?.id == base.id ? current?.duration : base.duration);

    final updated = base.duration == targetDuration
        ? base
        : base.copyWith(duration: targetDuration);

    if (current != null &&
        current.id == updated.id &&
        current.title == updated.title &&
        current.artist == updated.artist &&
        current.artUri == updated.artUri &&
        current.duration == updated.duration) {
      return;
    }

    final prevId = current?.id;
    mediaItem.add(updated);

    if (_sleepState.mode == SleepTimerMode.endOfTrack &&
        prevId != null &&
        prevId != updated.id) {
      if (_suppressEndOfTrackPause) {
        _sleepTargetTrackId = updated.id;
      } else if (_sleepTargetTrackId != null &&
          updated.id != _sleepTargetTrackId) {
        cancelSleepTimer();
        unawaited(_player.pause().then((_) => _player.seek(Duration.zero)));
      }
    }
  }

  Future<void> playQueue(
    List<MediaItem> items, {
    int initialIndex = 0,
  }) async {
    if (items.isEmpty) return;

    final validItems = <MediaItem>[];
    final sources = <AudioSource>[];
    int mappedInitial = 0;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final rawPath = item.extras?['localPath'] as String?;
      if (rawPath == null || rawPath.isEmpty) continue;
      if (rawPath.startsWith('http://') || rawPath.startsWith('https://')) {
        throw ArgumentError('Onda no reproduce streaming remoto: $rawPath');
      }
      if (!File(rawPath).existsSync()) continue;

      if (i == initialIndex) {
        mappedInitial = validItems.length;
      }
      validItems.add(item);
      sources.add(AudioSource.file(rawPath, tag: item));
    }

    if (sources.isEmpty) {
      throw StateError('No hay archivos de audio locales válidos en la cola.');
    }

    _suppressEndOfTrackPause = true;
    try {
      queue.add(validItems);
      mediaItem.add(validItems[mappedInitial]);

      await _player.setAudioSources(
        sources,
        initialIndex: mappedInitial,
        initialPosition: Duration.zero,
        preload: true,
      );

      if (_player.shuffleModeEnabled) {
        await _player.shuffle();
      }

      await _player.play();
      _syncCurrentMediaItem();
      _broadcastState(_player.playbackEvent);
      unawaited(_applyPendingEqBandsIfNeeded());
    } finally {
      _suppressEndOfTrackPause = false;
    }
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    final items = List<MediaItem>.from(queue.value);
    if (oldIndex < 0 || oldIndex >= items.length) return;
    if (newIndex < 0 || newIndex >= items.length || oldIndex == newIndex) {
      return;
    }

    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);

    queue.add(items);
    if (oldIndex < _player.sequence.length &&
        newIndex < _player.sequence.length) {
      await _player.moveAudioSource(oldIndex, newIndex);
    }
    _syncCurrentMediaItem();
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    final items = List<MediaItem>.from(queue.value);
    if (index < 0 || index >= items.length) return;
    if (items.length == 1) {
      await clearQueue();
      return;
    }

    final activeIndex = _player.currentIndex;
    final removingActive = activeIndex == index;
    final wasPlaying = _player.playing;

    items.removeAt(index);
    if (index < _player.sequence.length) {
      await _player.removeAudioSourceAt(index);
    }
    queue.add(items);

    if (removingActive && !wasPlaying) {
      await _player.pause();
    }
    _syncCurrentMediaItem();
    _broadcastState(_player.playbackEvent);
  }

  Future<void> addTrackToQueue(
    MediaItem item, {
    bool playNext = false,
  }) async {
    final rawPath = item.extras?['localPath'] as String?;
    if (rawPath == null || rawPath.isEmpty || !File(rawPath).existsSync()) {
      return;
    }
    if (queue.value.isEmpty) {
      await playQueue([item], initialIndex: 0);
      return;
    }

    final source = AudioSource.file(rawPath, tag: item);
    final items = List<MediaItem>.from(queue.value);
    final insertIndex = playNext
        ? ((_player.currentIndex ?? -1) + 1).clamp(0, items.length)
        : items.length;

    await _player.insertAudioSource(insertIndex, source);
    items.insert(insertIndex, item);
    queue.add(items);
    _broadcastState(_player.playbackEvent);
  }

  Future<void> clearQueue() async {
    cancelSleepTimer();
    await stop();
    await _player.clearAudioSources();
    queue.add(const []);
    mediaItem.add(null);
  }

  Future<void> removeTrackFromQueue(String trackId) async {
    final currentQueue = List<MediaItem>.from(queue.value);
    final indicesToRemove = <int>[];
    for (var i = 0; i < currentQueue.length; i++) {
      final item = currentQueue[i];
      if (item.extras?['trackId'] == trackId || item.id == trackId) {
        indicesToRemove.add(i);
      }
    }
    if (indicesToRemove.isEmpty) return;

    if (indicesToRemove.length == currentQueue.length) {
      await clearQueue();
      return;
    }

    final activeIndex = _player.currentIndex;
    final removingActive =
        activeIndex != null && indicesToRemove.contains(activeIndex);
    final wasPlaying = _player.playing;

    for (final index in indicesToRemove.reversed) {
      currentQueue.removeAt(index);
      if (index < _player.sequence.length) {
        await _player.removeAudioSourceAt(index);
      }
    }

    queue.add(currentQueue);
    if (removingActive && !wasPlaying) {
      await _player.pause();
    }
    _syncCurrentMediaItem();
    _broadcastState(_player.playbackEvent);
  }

  Future<void> toggleShuffle() async {
    final next = _player.shuffleModeEnabled
        ? AudioServiceShuffleMode.none
        : AudioServiceShuffleMode.all;
    await setShuffleMode(next);
  }

  Future<void> cycleRepeatMode() async {
    final next = switch (_player.loopMode) {
      LoopMode.off => AudioServiceRepeatMode.all,
      LoopMode.all => AudioServiceRepeatMode.one,
      LoopMode.one => AudioServiceRepeatMode.none,
    };
    await setRepeatMode(next);
  }

  @override
  Future<void> play() async {
    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero, index: 0);
    }
    await _player.play();
    _syncCurrentMediaItem();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    await _player.seek(Duration.zero);
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
        updatePosition: Duration.zero,
      ),
    );
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> skipToNext() async {
    _suppressEndOfTrackPause = true;
    try {
      if (_player.hasNext) {
        await _player.seekToNext();
      } else if (_player.loopMode == LoopMode.all && queue.value.isNotEmpty) {
        final firstIndex = _player.effectiveIndices.isNotEmpty
            ? _player.effectiveIndices.first
            : 0;
        await _player.seek(Duration.zero, index: firstIndex);
      }
      _syncCurrentMediaItem();
      _broadcastState(_player.playbackEvent);
    } finally {
      _suppressEndOfTrackPause = false;
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      _broadcastState(_player.playbackEvent);
      return;
    }
    _suppressEndOfTrackPause = true;
    try {
      if (_player.hasPrevious) {
        await _player.seekToPrevious();
      } else if (_player.loopMode == LoopMode.all && queue.value.isNotEmpty) {
        final lastIndex = _player.effectiveIndices.isNotEmpty
            ? _player.effectiveIndices.last
            : queue.value.length - 1;
        await _player.seek(Duration.zero, index: lastIndex);
      } else {
        await _player.seek(Duration.zero);
      }
      _syncCurrentMediaItem();
      _broadcastState(_player.playbackEvent);
    } finally {
      _suppressEndOfTrackPause = false;
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= queue.value.length) return;
    _suppressEndOfTrackPause = true;
    try {
      await _player.seek(Duration.zero, index: index);
      if (!_player.playing) {
        await _player.play();
      }
      _syncCurrentMediaItem();
      _broadcastState(_player.playbackEvent);
    } finally {
      _suppressEndOfTrackPause = false;
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final loopMode = switch (repeatMode) {
      AudioServiceRepeatMode.none => LoopMode.off,
      AudioServiceRepeatMode.one => LoopMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group =>
        LoopMode.all,
    };
    await _player.setLoopMode(loopMode);
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all ||
        shuffleMode == AudioServiceShuffleMode.group;
    if (enabled) {
      await _player.shuffle();
    }
    await _player.setShuffleModeEnabled(enabled);
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> onTaskRemoved() async {
    if (!playbackState.value.playing) {
      await stop();
    }
  }

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.play,
          MediaAction.pause,
          MediaAction.stop,
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
          MediaAction.playPause,
          MediaAction.setShuffleMode,
          MediaAction.setRepeatMode,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _player.currentIndex,
        repeatMode: switch (_player.loopMode) {
          LoopMode.off => AudioServiceRepeatMode.none,
          LoopMode.one => AudioServiceRepeatMode.one,
          LoopMode.all => AudioServiceRepeatMode.all,
        },
        shuffleMode: _player.shuffleModeEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  Future<void> dispose() async {
    cancelSleepTimer();
    await _sleepController.close();
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _player.dispose();
  }
}
