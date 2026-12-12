import 'dart:async';
import 'dart:math' as math;
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

enum EqualizerPreset {
  off,
  rock,
  pop,
  jazz,
  classical,
  electronic,
  bassBoost,
  vocal,
}

const List<String> equalizerPresetLabels = [
  'Desligado',
  'Rock',
  'Pop',
  'Jazz',
  'Clássico',
  'Eletrônica',
  'Graves',
  'Vocal',
];

class JalPlayAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  final AudioPlayer _player;
  final AndroidEqualizer? _equalizer;
  final ConcatenatingAudioSource _playlist =
      ConcatenatingAudioSource(children: []);

  StreamSubscription<PlaybackEvent>? _playbackEventSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<int?>? _currentIndexSub;
  StreamSubscription<void>? _becomingNoisySub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;

  double _userVolume = 1.0;
  bool _isDucked = false;
  bool _resumeAfterInterruption = false;
  EqualizerPreset _equalizerPreset = EqualizerPreset.off;

  static const Map<EqualizerPreset, List<double>> _presetCurves = {
    EqualizerPreset.rock: [0.65, 0.30, -0.20, 0.40, 0.65],
    EqualizerPreset.pop: [-0.15, 0.40, 0.60, 0.25, -0.15],
    EqualizerPreset.jazz: [0.40, 0.20, -0.25, 0.30, 0.50],
    EqualizerPreset.classical: [0.50, 0.20, -0.10, 0.35, 0.55],
    EqualizerPreset.electronic: [0.75, 0.30, -0.15, 0.35, 0.70],
    EqualizerPreset.bassBoost: [0.95, 0.65, 0.10, 0.00, 0.00],
    EqualizerPreset.vocal: [-0.30, 0.15, 0.65, 0.50, -0.20],
  };

  factory JalPlayAudioHandler({
    AudioPlayer? player,
    AndroidEqualizer? equalizer,
    bool enableAudioSession = true,
  }) {
    final resolvedEq =
        equalizer ?? (player == null ? AndroidEqualizer() : null);
    final resolvedPlayer = player ??
        AudioPlayer(
          handleInterruptions: false,
          audioPipeline: resolvedEq != null
              ? AudioPipeline(androidAudioEffects: [resolvedEq])
              : null,
        );
    return JalPlayAudioHandler._(
      player: resolvedPlayer,
      equalizer: resolvedEq,
      enableAudioSession: enableAudioSession,
    );
  }

  JalPlayAudioHandler._({
    required AudioPlayer player,
    AndroidEqualizer? equalizer,
    required bool enableAudioSession,
  })  : _player = player,
        _equalizer = equalizer {
    _playbackEventSub =
        _player.playbackEventStream.listen((_) => _broadcastState());
    _playerStateSub =
        _player.playerStateStream.listen((_) => _broadcastState());

    _currentIndexSub = _player.currentIndexStream.listen((index) {
      if (index != null && index >= 0 && index < queue.value.length) {
        mediaItem.add(queue.value[index]);
      }
    });

    if (enableAudioSession) {
      _initAudioSession();
    }

    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.stop,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: AudioProcessingState.idle,
      playing: false,
      repeatMode: AudioServiceRepeatMode.none,
      shuffleMode: AudioServiceShuffleMode.none,
    ));
  }

  AudioPlayer get player => _player;
  double get userVolume => _userVolume;
  bool get isDucked => _isDucked;
  EqualizerPreset get equalizerPreset => _equalizerPreset;

  Future<void> applyEqualizerPreset(EqualizerPreset preset) async {
    _equalizerPreset = preset;
    final eq = _equalizer;
    if (eq == null) return;
    try {
      if (preset == EqualizerPreset.off) {
        await eq.setEnabled(false);
        return;
      }
      await eq.setEnabled(true);
      final params = await eq.parameters;
      final bands = params.bands;
      if (bands.isEmpty) return;

      final curve = _presetCurves[preset] ?? const [0.0, 0.0, 0.0, 0.0, 0.0];
      final maxGain = math.min(6.0, params.maxDecibels);
      final minGain = math.max(-6.0, params.minDecibels);

      for (int i = 0; i < bands.length; i++) {
        final t = bands.length == 1 ? 0.0 : i / (bands.length - 1);
        final curvePos = t * (curve.length - 1);
        final lo = curvePos.floor();
        final hi = curvePos.ceil();
        final frac = curvePos - lo;
        final norm = curve[lo] * (1 - frac) + curve[hi] * frac;
        final gain = norm >= 0 ? norm * maxGain : norm * (-minGain);
        await bands[i].setGain(
          gain.clamp(params.minDecibels, params.maxDecibels),
        );
      }
    } catch (e) {
      debugPrint('JALPlay: equalizer error: $e');
    }
  }

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
        handleBecomingNoisy();
      });
      _interruptionSub = session.interruptionEventStream.listen(
        handleInterruption,
      );
    } catch (e) {
      debugPrint('JALPlay: AudioSession init error: $e');
    }
  }

  /// Pauses playback when audio output becomes noisy (e.g., headphones unplugged).
  Future<void> handleBecomingNoisy() async {
    _resumeAfterInterruption = false;
    if (_player.playing) {
      await _player.pause();
    }
  }

  /// Handles OS audio focus interruptions including temporary ducking for music.
  Future<void> handleInterruption(AudioInterruptionEvent event) async {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_player.playing && !_isDucked) {
            _isDucked = true;
            await _player.setVolume((_userVolume * 0.25).clamp(0.0, 1.0));
          }
          _resumeAfterInterruption = false;
        case AudioInterruptionType.pause:
          if (_player.playing) {
            _resumeAfterInterruption = true;
            await _player.pause();
          }
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = false;
          if (_player.playing) {
            await _player.pause();
          }
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_isDucked) {
            _isDucked = false;
            await _player.setVolume(_userVolume);
          }
          _resumeAfterInterruption = false;
        case AudioInterruptionType.pause:
          final shouldResume = _resumeAfterInterruption;
          _resumeAfterInterruption = false;
          if (shouldResume) {
            await _player.play();
          }
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = false;
      }
    }
  }

  // ─── Queue management ───

  AudioSource _sourceFromMediaItem(MediaItem item) {
    final raw = item.extras?['filePath'] as String? ?? '';
    final uri = raw.contains('://') ? Uri.parse(raw) : Uri.file(raw);
    return AudioSource.uri(uri, tag: item);
  }

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    this.queue.add(queue);
    final sources = queue.map(_sourceFromMediaItem).toList();
    await _playlist.clear();
    await _playlist.addAll(sources);
    try {
      await _player.setAudioSource(_playlist, preload: false);
      if (playbackState.value.shuffleMode == AudioServiceShuffleMode.all &&
          sources.length > 1) {
        await _player.shuffle();
      }
    } catch (e) {
      debugPrint('JALPlay: updateQueue error: $e');
    }
  }

  Future<void> insertQueueItemAt(int index, MediaItem item) async {
    final currentQueue = List<MediaItem>.from(queue.value);
    final targetIndex = index.clamp(0, currentQueue.length);
    currentQueue.insert(targetIndex, item);
    queue.add(currentQueue);
    try {
      await _playlist.insert(targetIndex, _sourceFromMediaItem(item));
    } catch (e) {
      debugPrint('JALPlay: insertQueueItemAt($targetIndex) error: $e');
    }
  }

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    await insertQueueItemAt(queue.value.length, mediaItem);
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    final currentQueue = List<MediaItem>.from(queue.value);
    if (index < 0 || index >= currentQueue.length) return;
    currentQueue.removeAt(index);
    queue.add(currentQueue);
    try {
      if (index < _playlist.length) {
        await _playlist.removeAt(index);
      }
    } catch (e) {
      debugPrint('JALPlay: removeQueueItemAt($index) error: $e');
    }
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    final currentQueue = List<MediaItem>.from(queue.value);
    if (oldIndex < 0 ||
        oldIndex >= currentQueue.length ||
        newIndex < 0 ||
        newIndex >= currentQueue.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = currentQueue.removeAt(oldIndex);
    currentQueue.insert(newIndex, moved);
    queue.add(currentQueue);
    try {
      if (oldIndex < _playlist.length && newIndex < _playlist.length) {
        await _playlist.move(oldIndex, newIndex);
      }
    } catch (e) {
      debugPrint('JALPlay: moveQueueItem($oldIndex -> $newIndex) error: $e');
    }
  }

  /// Updates the cached artwork URI for a queued item and the active notification.
  Future<void> updateMediaItemArt(String mediaId, Uri artUri) async {
    final currentQueue = List<MediaItem>.from(queue.value);
    final idx = currentQueue.indexWhere((item) => item.id == mediaId);
    if (idx >= 0) {
      currentQueue[idx] = currentQueue[idx].copyWith(artUri: artUri);
      queue.add(currentQueue);
    }
    final currentMedia = mediaItem.value;
    if (currentMedia != null && currentMedia.id == mediaId) {
      mediaItem.add(currentMedia.copyWith(artUri: artUri));
    } else if (idx >= 0 && _player.currentIndex == idx) {
      mediaItem.add(currentQueue[idx]);
    }
  }

  /// Updates the displayed title for a queued item and the active notification.
  Future<void> updateMediaItemTitle(String mediaId, String newTitle) async {
    final currentQueue = List<MediaItem>.from(queue.value);
    var changed = false;
    for (int i = 0; i < currentQueue.length; i++) {
      if (currentQueue[i].id == mediaId) {
        currentQueue[i] = currentQueue[i].copyWith(title: newTitle);
        changed = true;
      }
    }
    if (changed) {
      queue.add(currentQueue);
    }
    final currentMedia = mediaItem.value;
    if (currentMedia != null && currentMedia.id == mediaId) {
      mediaItem.add(currentMedia.copyWith(title: newTitle));
    }
  }

  // ─── Public playback controls ───

  Future<void> setUserVolume(double volume) async {
    _userVolume = volume.clamp(0.0, 1.0);
    final target = _isDucked ? (_userVolume * 0.25).clamp(0.0, 1.0) : _userVolume;
    await _player.setVolume(target);
  }

  @override
  Future<void> play() async {
    _resumeAfterInterruption = false;
    await _player.play();
  }

  @override
  Future<void> pause() async {
    _resumeAfterInterruption = false;
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    _resumeAfterInterruption = false;
    _isDucked = false;
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    await stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> fastForward() async {
    final newPos = _player.position + const Duration(seconds: 10);
    final duration = _player.duration ?? Duration.zero;
    await seek(newPos > duration ? duration : newPos);
  }

  @override
  Future<void> rewind() async {
    final newPos = _player.position - const Duration(seconds: 10);
    await seek(newPos < Duration.zero ? Duration.zero : newPos);
  }

  int? _relativeQueueIndex(int offset) {
    final total = queue.value.length;
    if (total == 0) return null;

    final indices = _player.effectiveIndices;
    final current = _player.currentIndex;

    if (indices == null || indices.isEmpty) {
      final base = current ?? 0;
      final candidate = base + offset;
      if (candidate >= 0 && candidate < total) return candidate;
      if (_player.loopMode == LoopMode.all || _player.loopMode == LoopMode.one) {
        return ((candidate % total) + total) % total;
      }
      return null;
    }

    if (current == null) return indices.first;
    final pos = indices.indexOf(current);
    if (pos < 0) return indices.first;

    final nextPos = pos + offset;
    if (nextPos >= 0 && nextPos < indices.length) {
      return indices[nextPos];
    }
    if (_player.loopMode == LoopMode.all || _player.loopMode == LoopMode.one) {
      final wrapped = ((nextPos % indices.length) + indices.length) % indices.length;
      return indices[wrapped];
    }
    return null;
  }

  @override
  Future<void> skipToNext() async {
    try {
      final target = _relativeQueueIndex(1);
      if (target == null) return;
      _resumeAfterInterruption = false;
      await _player.seek(Duration.zero, index: target);
      await _player.play();
    } catch (e) {
      debugPrint('JALPlay: skipToNext error: $e');
    }
  }

  @override
  Future<void> skipToPrevious() async {
    try {
      if (queue.value.isEmpty) return;
      if (_player.position.inSeconds > 3) {
        await _player.seek(Duration.zero);
        return;
      }
      final target = _relativeQueueIndex(-1);
      if (target == null) {
        await _player.seek(Duration.zero);
        return;
      }
      _resumeAfterInterruption = false;
      await _player.seek(Duration.zero, index: target);
      await _player.play();
    } catch (e) {
      debugPrint('JALPlay: skipToPrevious error: $e');
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    try {
      if (index < 0 || index >= queue.value.length) return;
      _resumeAfterInterruption = false;
      await _player.seek(Duration.zero, index: index);
      await _player.play();
    } catch (e) {
      debugPrint('JALPlay: skipToQueueItem($index) error: $e');
    }
  }

  Future<void> prepareIndex(int index, Duration position) async {
    if (index < 0 || index >= queue.value.length) return;
    try {
      await _player.seek(position, index: index);
    } catch (e) {
      debugPrint('JALPlay: prepareIndex($index) error: $e');
    }
  }

  Future<void> playIndex(int index) => skipToQueueItem(index);

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all;
    await _player.setShuffleModeEnabled(enabled);
    if (enabled && queue.value.length > 1) {
      await _player.shuffle();
    }
    playbackState.add(playbackState.value.copyWith(shuffleMode: shuffleMode));
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    LoopMode loopMode;
    switch (repeatMode) {
      case AudioServiceRepeatMode.one:
        loopMode = LoopMode.one;
      case AudioServiceRepeatMode.all:
        loopMode = LoopMode.all;
      default:
        loopMode = LoopMode.off;
    }
    await _player.setLoopMode(loopMode);
    playbackState.add(playbackState.value.copyWith(repeatMode: repeatMode));
  }

  // ─── State broadcasting ───

  void _broadcastState() {
    final playing = _player.playing;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.stop,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _player.currentIndex,
    ));
  }

  Future<void> disposePlayer() async {
    await _playbackEventSub?.cancel();
    await _playerStateSub?.cancel();
    await _currentIndexSub?.cancel();
    await _becomingNoisySub?.cancel();
    await _interruptionSub?.cancel();
    await _player.stop();
    await _player.dispose();
  }
}
