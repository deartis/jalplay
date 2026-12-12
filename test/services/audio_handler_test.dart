import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jalplay/services/audio_handler.dart';
import 'package:just_audio/just_audio.dart';

class _FakeAudioPlayer extends Fake implements AudioPlayer {
  final _playbackEventController = StreamController<PlaybackEvent>.broadcast();
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _currentIndexController = StreamController<int?>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  bool _playing = false;
  ProcessingState _processingState = ProcessingState.ready;
  Duration _position = Duration.zero;
  final Duration _duration = const Duration(minutes: 3);
  double _volume = 1.0;
  int? _currentIndex = 0;
  LoopMode _loopMode = LoopMode.off;
  bool _shuffleModeEnabled = false;
  List<int>? _effectiveIndices;
  int shuffleCallCount = 0;
  final List<int?> seekedIndices = [];
  final List<Duration?> seekedPositions = [];

  @override
  Stream<PlaybackEvent> get playbackEventStream =>
      _playbackEventController.stream;

  @override
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  @override
  Stream<int?> get currentIndexStream => _currentIndexController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Stream<double> get volumeStream => _volumeController.stream;

  @override
  bool get playing => _playing;

  @override
  ProcessingState get processingState => _processingState;

  @override
  Duration get position => _position;

  @override
  Duration get bufferedPosition => _position;

  @override
  Duration? get duration => _duration;

  @override
  double get speed => 1.0;

  @override
  double get volume => _volume;

  @override
  int? get currentIndex => _currentIndex;

  @override
  LoopMode get loopMode => _loopMode;

  @override
  bool get shuffleModeEnabled => _shuffleModeEnabled;

  @override
  List<int>? get effectiveIndices => _effectiveIndices;

  void setEffectiveIndices(List<int>? indices) {
    _effectiveIndices = indices;
  }

  void setPosition(Duration pos) {
    _position = pos;
    _positionController.add(pos);
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    return _duration;
  }

  @override
  Future<void> play() async {
    _playing = true;
    _playerStateController.add(PlayerState(_playing, _processingState));
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _playerStateController.add(PlayerState(_playing, _processingState));
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _processingState = ProcessingState.idle;
    _playerStateController.add(PlayerState(_playing, _processingState));
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekedPositions.add(position);
    seekedIndices.add(index);
    if (position != null) {
      _position = position;
      _positionController.add(position);
    }
    if (index != null) {
      _currentIndex = index;
      _currentIndexController.add(index);
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    _volumeController.add(volume);
  }

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffleModeEnabled = enabled;
  }

  @override
  Future<void> shuffle() async {
    shuffleCallCount++;
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    _loopMode = mode;
  }

  @override
  Future<void> dispose() async {
    await _playbackEventController.close();
    await _playerStateController.close();
    await _currentIndexController.close();
    await _positionController.close();
    await _durationController.close();
    await _volumeController.close();
  }
}

List<MediaItem> _sampleItems(int count) => List.generate(
      count,
      (i) => MediaItem(
        id: '${i + 1}',
        title: 'Song ${i + 1}',
        artist: 'Artist ${i + 1}',
        album: 'Album ${i + 1}',
        duration: const Duration(minutes: 3),
        extras: {'filePath': '/music/song_${i + 1}.mp3'},
      ),
    );

void main() {
  late _FakeAudioPlayer fakePlayer;
  late JalPlayAudioHandler handler;

  setUp(() {
    fakePlayer = _FakeAudioPlayer();
    handler = JalPlayAudioHandler(
      player: fakePlayer,
      enableAudioSession: false,
    );
  });

  tearDown(() async {
    await handler.disposePlayer();
  });

  group('AudioSession interruptions & noisy output', () {
    test('becomingNoisy pauses active playback and does not resume', () async {
      await handler.play();
      expect(fakePlayer.playing, isTrue);

      await handler.handleBecomingNoisy();
      expect(fakePlayer.playing, isFalse);
    });

    test('pause interruption pauses and resumes only if still paused by system',
        () async {
      await handler.play();

      await handler.handleInterruption(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      expect(fakePlayer.playing, isFalse);

      await handler.handleInterruption(
        AudioInterruptionEvent(false, AudioInterruptionType.pause),
      );
      expect(fakePlayer.playing, isTrue);
    });

    test('manual pause during interruption prevents auto-resume', () async {
      await handler.play();

      await handler.handleInterruption(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      expect(fakePlayer.playing, isFalse);

      // User manually presses pause/stop while interrupted
      await handler.pause();

      await handler.handleInterruption(
        AudioInterruptionEvent(false, AudioInterruptionType.pause),
      );
      expect(fakePlayer.playing, isFalse);
    });

    test('duck interruption scales userVolume and restores it cleanly',
        () async {
      await handler.setUserVolume(0.8);
      await handler.play();

      await handler.handleInterruption(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      expect(handler.isDucked, isTrue);
      expect(fakePlayer.volume, closeTo(0.2, 0.001));
      expect(handler.userVolume, closeTo(0.8, 0.001));

      // Adjusting user volume while ducked keeps user preference intact
      await handler.setUserVolume(0.4);
      expect(fakePlayer.volume, closeTo(0.1, 0.001));

      await handler.handleInterruption(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      expect(handler.isDucked, isFalse);
      expect(fakePlayer.volume, closeTo(0.4, 0.001));
    });
  });

  group('Queue navigation & shuffle', () {
    test('skipToNext and skipToPrevious are safe when queue is empty',
        () async {
      await handler.skipToNext();
      await handler.skipToPrevious();
      expect(fakePlayer.seekedIndices, isEmpty);
    });

    test('shuffle uses effectiveIndices sequentially for next and previous',
        () async {
      await handler.updateQueue(_sampleItems(3));
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      expect(fakePlayer.shuffleCallCount, equals(1));

      fakePlayer.setEffectiveIndices([2, 0, 1]);
      await handler.skipToQueueItem(2);
      fakePlayer.setPosition(const Duration(seconds: 1));

      await handler.skipToNext();
      expect(fakePlayer.currentIndex, equals(0));

      await handler.skipToNext();
      expect(fakePlayer.currentIndex, equals(1));

      await handler.skipToPrevious();
      expect(fakePlayer.currentIndex, equals(0));

      await handler.skipToPrevious();
      expect(fakePlayer.currentIndex, equals(2));
    });

    test('skipToPrevious restarts track when position > 3s', () async {
      await handler.updateQueue(_sampleItems(3));
      fakePlayer.setEffectiveIndices([0, 1, 2]);
      await handler.skipToQueueItem(1);
      fakePlayer.setPosition(const Duration(seconds: 10));

      await handler.skipToPrevious();
      expect(fakePlayer.currentIndex, equals(1));
      expect(fakePlayer.position, equals(Duration.zero));
    });

    test('explicit skipToNext advances even when repeat-one is active',
        () async {
      await handler.updateQueue(_sampleItems(3));
      fakePlayer.setEffectiveIndices([0, 1, 2]);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await handler.skipToQueueItem(2);

      await handler.skipToNext();
      expect(fakePlayer.currentIndex, equals(0));
    });

    test('updateMediaItemArt updates queued item and active mediaItem',
        () async {
      await handler.updateQueue(_sampleItems(2));
      await handler.skipToQueueItem(0);

      final artUri = Uri.file('/tmp/art_1.jpg');
      await handler.updateMediaItemArt('1', artUri);

      expect(handler.queue.value.first.artUri, equals(artUri));
      expect(handler.mediaItem.value?.artUri, equals(artUri));
    });

    test('live queue mutations insert, append, move, and remove items',
        () async {
      final items = _sampleItems(3);
      await handler.updateQueue([items[0], items[1]]);

      await handler.addQueueItem(items[2]);
      expect(
        handler.queue.value.map((m) => m.id).toList(),
        equals(['1', '2', '3']),
      );

      const extra = MediaItem(
        id: '99',
        title: 'Extra',
        extras: {'filePath': '/music/extra.mp3'},
      );
      await handler.insertQueueItemAt(1, extra);
      expect(
        handler.queue.value.map((m) => m.id).toList(),
        equals(['1', '99', '2', '3']),
      );

      await handler.moveQueueItem(3, 1);
      expect(
        handler.queue.value.map((m) => m.id).toList(),
        equals(['1', '3', '99', '2']),
      );

      await handler.removeQueueItemAt(2);
      expect(
        handler.queue.value.map((m) => m.id).toList(),
        equals(['1', '3', '2']),
      );
    });
  });

  group('Equalizer & external URI handling', () {
    test('applyEqualizerPreset enables EQ, sets band gains, and disables on off',
        () async {
      final eqPlayer = _FakeAudioPlayer();
      final fakeBands = List.generate(5, (i) => _FakeEqBand(i));
      final fakeEq = _FakeAndroidEqualizer(fakeBands);
      final eqHandler = JalPlayAudioHandler(
        player: eqPlayer,
        equalizer: fakeEq,
        enableAudioSession: false,
      );

      await eqHandler.applyEqualizerPreset(EqualizerPreset.bassBoost);
      expect(eqHandler.equalizerPreset, equals(EqualizerPreset.bassBoost));
      expect(fakeEq.enabled, isTrue);
      expect(fakeBands[0].gain, greaterThan(fakeBands[4].gain));
      for (final b in fakeBands) {
        expect(b.gain, inInclusiveRange(-15.0, 15.0));
      }

      await eqHandler.applyEqualizerPreset(EqualizerPreset.off);
      expect(eqHandler.equalizerPreset, equals(EqualizerPreset.off));
      expect(fakeEq.enabled, isFalse);

      await eqHandler.disposePlayer();
    });

    test('updateQueue accepts Android content:// URIs without error', () async {
      const contentItem = MediaItem(
        id: '-1',
        title: 'External MP3',
        extras: {'filePath': 'content://media/external/audio/media/42'},
      );
      await handler.updateQueue([contentItem]);
      expect(handler.queue.value.length, equals(1));
      expect(handler.queue.value.first.title, equals('External MP3'));
    });
  });
}

class _FakeEqBand extends Fake implements AndroidEqualizerBand {
  @override
  final int index;
  double _gain = 0.0;

  _FakeEqBand(this.index);

  @override
  double get gain => _gain;

  @override
  Future<void> setGain(double gain) async {
    _gain = gain;
  }
}

class _FakeEqParams extends Fake implements AndroidEqualizerParameters {
  @override
  final List<AndroidEqualizerBand> bands;

  _FakeEqParams(this.bands);

  @override
  double get minDecibels => -15.0;

  @override
  double get maxDecibels => 15.0;
}

class _FakeAndroidEqualizer extends Fake implements AndroidEqualizer {
  final List<_FakeEqBand> _bands;
  bool _enabled = false;

  _FakeAndroidEqualizer(this._bands);

  @override
  bool get enabled => _enabled;

  @override
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
  }

  @override
  Future<AndroidEqualizerParameters> get parameters async =>
      _FakeEqParams(_bands);
}
