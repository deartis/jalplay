import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:jalplay/models/song.dart';
import 'package:jalplay/providers/player_provider.dart';
import 'package:jalplay/services/audio_handler.dart';
import 'package:jalplay/services/media_file_service.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioPlayer extends Fake implements ja.AudioPlayer {
  final _playbackEventController = StreamController<ja.PlaybackEvent>.broadcast();
  final _playerStateController = StreamController<ja.PlayerState>.broadcast();
  final _currentIndexController = StreamController<int?>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  bool _playing = false;
  ja.ProcessingState _processingState = ja.ProcessingState.idle;
  Duration _position = Duration.zero;
  double _volume = 1.0;
  int? _currentIndex;
  ja.LoopMode _loopMode = ja.LoopMode.off;
  bool _shuffleModeEnabled = false;
  int setAudioSourceCalls = 0;

  @override
  Stream<ja.PlaybackEvent> get playbackEventStream =>
      _playbackEventController.stream;

  @override
  Stream<ja.PlayerState> get playerStateStream => _playerStateController.stream;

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
  ja.ProcessingState get processingState => _processingState;

  @override
  Duration get position => _position;

  @override
  Duration get bufferedPosition => _position;

  @override
  Duration? get duration => const Duration(minutes: 3);

  @override
  double get speed => 1.0;

  @override
  double get volume => _volume;

  @override
  int? get currentIndex => _currentIndex;

  @override
  ja.LoopMode get loopMode => _loopMode;

  @override
  bool get shuffleModeEnabled => _shuffleModeEnabled;

  @override
  List<int>? get effectiveIndices => null;

  @override
  Future<Duration?> setAudioSource(
    ja.AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    setAudioSourceCalls++;
    _processingState = ja.ProcessingState.ready;
    _playerStateController.add(ja.PlayerState(_playing, _processingState));
    return duration;
  }

  @override
  Future<void> play() async {
    _playing = true;
    _processingState = ja.ProcessingState.ready;
    _playerStateController.add(ja.PlayerState(_playing, _processingState));
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _playerStateController.add(ja.PlayerState(_playing, _processingState));
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _processingState = ja.ProcessingState.idle;
    _playerStateController.add(ja.PlayerState(_playing, _processingState));
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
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
  Future<void> shuffle() async {}

  @override
  Future<void> setLoopMode(ja.LoopMode mode) async {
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

List<Song> _sampleSongs() => const [
      Song(
        id: 1,
        title: 'zeta',
        artist: 'charlie',
        album: 'B-Sides',
        duration: 180000,
        albumId: 101,
        data: '/music/1.mp3',
      ),
      Song(
        id: 2,
        title: 'Alpha',
        artist: 'Bravo',
        album: 'Debut',
        duration: 200000,
        albumId: 102,
        data: '/music/2.mp3',
      ),
      Song(
        id: 3,
        title: 'Middle',
        artist: 'alpha',
        album: 'Encore',
        duration: 210000,
        albumId: 103,
        data: '/music/3.mp3',
      ),
    ];

void main() {
  late Directory tempDir;
  late _FakeAudioPlayer fakePlayer;
  late JalPlayAudioHandler handler;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('jalplay_test_');
    fakePlayer = _FakeAudioPlayer();
    handler = JalPlayAudioHandler(
      player: fakePlayer,
      enableAudioSession: false,
    );
  });

  tearDown(() async {
    await handler.disposePlayer();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('loadSongs restores saved sort field before sorting and caches artwork',
      () async {
    SharedPreferences.setMockInitialValues({
      'jalplay_sort_field': 'artist',
      'jalplay_ipod_theme': 'u2',
      'jalplay_last_song_id': '2',
      'jalplay_last_position_ms': 45000,
    });

    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (id) async => Uint8List.fromList([1, 2, 3, id]),
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);

    await provider.loadSongs();
    await Future<void>.delayed(Duration.zero);

    expect(provider.sortField, equals(SongSortField.artist));
    expect(provider.ipodTheme, equals('u2'));
    // Case-insensitive artist sort: alpha, Bravo, charlie
    expect(provider.songs.map((s) => s.id).toList(), equals([3, 2, 1]));
    expect(provider.currentSong?.id, equals(2));
    expect(provider.position, equals(const Duration(seconds: 45)));

    // Notification artwork cached to temp directory and attached to MediaItem
    final expectedArt = File('${tempDir.path}/jalplay_art_album_102.jpg');
    expect(expectedArt.existsSync(), isTrue);
    expect(handler.mediaItem.value?.artUri, equals(Uri.file(expectedArt.path)));

    provider.dispose();
  });

  test('setSortField sorts songs without interrupting active playback queue',
      () async {
    SharedPreferences.setMockInitialValues({});
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);

    await provider.loadSongs();
    final albumQueue = [provider.songs[0], provider.songs[2]];
    await provider.playSong(1, queue: albumQueue);
    await Future<void>.delayed(Duration.zero);
    final callsBeforeSort = fakePlayer.setAudioSourceCalls;

    provider.setSortField(SongSortField.album);

    expect(fakePlayer.setAudioSourceCalls, equals(callsBeforeSort));
    expect(provider.isPlaying, isTrue);
    expect(provider.currentSong?.id, equals(albumQueue[1].id));
    expect(provider.songs.map((s) => s.album).toList(),
        equals(['B-Sides', 'Debut', 'Encore']));

    provider.dispose();
  });

  test('getPlaylistSongs preserves insertion order and supports CRUD', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    provider.createPlaylist('Roadtrip');
    provider.addSongToPlaylist('Roadtrip', 1); // zeta
    provider.addSongToPlaylist('Roadtrip', 2); // Alpha
    provider.addSongToPlaylist('Roadtrip', 3); // Middle

    expect(
      provider.getPlaylistSongs('Roadtrip').map((s) => s.id).toList(),
      equals([1, 2, 3]),
    );

    provider.renamePlaylist('Roadtrip', 'Estrada');
    expect(provider.hasPlaylist('Estrada'), isTrue);
    expect(provider.hasPlaylist('Roadtrip'), isFalse);

    provider.removeSongFromPlaylist('Estrada', 2);
    expect(
      provider.getPlaylistSongs('Estrada').map((s) => s.id).toList(),
      equals([1, 3]),
    );

    provider.deletePlaylist('Estrada');
    expect(provider.playlists, isEmpty);

    provider.dispose();
  });

  test('resetSettings clears preferences, state, favorites, and stops player',
      () async {
    SharedPreferences.setMockInitialValues({});
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    provider.setIpodTheme('purple');
    provider.setSortField(SongSortField.album);
    await provider.toggleFavorite(2);
    provider.createPlaylist('Gym');
    await provider.setVolume(0.5);
    await provider.playSong(0);

    await provider.resetSettings();

    expect(provider.ipodTheme, equals('classic'));
    expect(provider.sortField, equals(SongSortField.title));
    expect(provider.favoriteSongIds, isEmpty);
    expect(provider.playlists, isEmpty);
    expect(provider.volume, equals(1.0));
    expect(provider.playerState, equals(PlayerState.stopped));

    provider.dispose();
  });

  test('genres, folders, and search by genre work from library songs',
      () async {
    SharedPreferences.setMockInitialValues({});
    const library = [
      Song(
        id: 1,
        title: 'Track A',
        artist: 'Artist 1',
        album: 'Album 1',
        genre: 'Jazz',
        duration: 180000,
        data: '/storage/Music/Jazz/a.mp3',
      ),
      Song(
        id: 2,
        title: 'Track B',
        artist: 'Artist 2',
        album: 'Album 2',
        genre: 'Rock',
        duration: 200000,
        data: '/storage/Music/Rock/b.mp3',
      ),
      Song(
        id: 3,
        title: 'Track C',
        artist: 'Artist 3',
        album: 'Album 3',
        genre: 'Jazz',
        duration: 210000,
        data: '/storage/Downloads/Jazz/c.mp3',
      ),
    ];

    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => library,
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    expect(provider.genres, equals(['Jazz', 'Rock']));
    expect(
      provider.songsByGenre('Jazz').map((s) => s.id).toList(),
      equals([1, 3]),
    );
    expect(provider.folderPaths.length, equals(3));
    expect(
      provider.folderDisplayName('/storage/Music/Jazz'),
      equals('Music/Jazz'),
    );
    expect(
      provider.folderDisplayName('/storage/Downloads/Jazz'),
      equals('Downloads/Jazz'),
    );
    expect(
      provider.folderDisplayName('/storage/Music/Rock'),
      equals('Rock'),
    );
    expect(
      provider.songsByFolder('/storage/Music/Rock').map((s) => s.id).toList(),
      equals([2]),
    );
    expect(provider.search('jazz').map((s) => s.id).toList(), equals([1, 3]));

    provider.dispose();
  });

  test('queue controls support playNext, addToQueue, move, remove, and play',
      () async {
    SharedPreferences.setMockInitialValues({});
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    final s0 = provider.songs[0];
    final s1 = provider.songs[1];
    final s2 = provider.songs[2];

    await provider.playSong(0, queue: [s0, s2]);
    await Future<void>.delayed(Duration.zero);
    expect(provider.currentQueue.map((s) => s.id).toList(), equals([s0.id, s2.id]));

    await provider.playNext(s1);
    expect(
      provider.currentQueue.map((s) => s.id).toList(),
      equals([s0.id, s1.id, s2.id]),
    );

    await provider.addToQueue(s0);
    expect(
      provider.currentQueue.map((s) => s.id).toList(),
      equals([s0.id, s1.id, s2.id, s0.id]),
    );

    await provider.moveQueueItem(2, 1);
    expect(
      provider.currentQueue.map((s) => s.id).toList(),
      equals([s0.id, s2.id, s1.id, s0.id]),
    );

    await provider.removeFromQueue(3);
    expect(
      provider.currentQueue.map((s) => s.id).toList(),
      equals([s0.id, s2.id, s1.id]),
    );

    await provider.playQueueItem(2);
    await Future<void>.delayed(Duration.zero);
    expect(provider.currentSong?.id, equals(s1.id));

    provider.dispose();
  });

  test('playlist supports reordering and prevents duplicate or blank names',
      () async {
    SharedPreferences.setMockInitialValues({});
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    provider.createPlaylist('  Mix  ');
    provider.createPlaylist('Mix');
    provider.createPlaylist('   ');
    expect(provider.playlistNames, equals(['Mix']));

    provider.createPlaylist('Chill');
    provider.renamePlaylist('Mix', 'Chill'); // blocked: duplicate
    expect(provider.playlistNames, equals(['Mix', 'Chill']));

    provider.addSongToPlaylist('Mix', 1);
    provider.addSongToPlaylist('Mix', 2);
    provider.addSongToPlaylist('Mix', 3);
    provider.moveSongInPlaylist('Mix', 2, 0);
    expect(
      provider.getPlaylistSongs('Mix').map((s) => s.id).toList(),
      equals([3, 1, 2]),
    );

    provider.dispose();
  });

  test('equalizer, click sound, and haptic preferences persist and reset',
      () async {
    SharedPreferences.setMockInitialValues({
      'jalplay_equalizer': 'rock',
      'jalplay_click_sound': false,
      'jalplay_haptic': false,
    });
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    expect(provider.equalizerPreset, equals(EqualizerPreset.rock));
    expect(handler.equalizerPreset, equals(EqualizerPreset.rock));
    expect(provider.clickSoundEnabled, isFalse);
    expect(provider.hapticEnabled, isFalse);

    await provider.setEqualizerPreset(EqualizerPreset.jazz);
    expect(provider.equalizerPreset, equals(EqualizerPreset.jazz));

    await provider.resetSettings();
    expect(provider.equalizerPreset, equals(EqualizerPreset.off));
    expect(provider.clickSoundEnabled, isTrue);
    expect(provider.hapticEnabled, isTrue);

    provider.dispose();
  });

  test('playExternalUri matches library songs or creates ad-hoc track',
      () async {
    SharedPreferences.setMockInitialValues({});
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    // Matches existing library track via file:// URI
    await provider.playExternalUri('file:///music/2.mp3');
    await Future<void>.delayed(Duration.zero);
    expect(provider.currentSong?.id, equals(2));
    expect(provider.currentQueue.length, equals(3));

    // Plays unknown content:// URI as standalone external track
    await provider.playExternalUri(
      'content://media/external/audio/media/999',
      title: 'Minha Gravacao',
    );
    await Future<void>.delayed(Duration.zero);
    expect(provider.currentSong?.title, equals('Minha Gravacao'));
    expect(provider.currentSong?.artist, equals('Arquivo Externo'));
    expect(provider.currentQueue.length, equals(1));

    provider.dispose();
  });

  test('renameSongOnDevice and deleteSongFromDevice update library, queue, favorites, and playlists',
      () async {
    SharedPreferences.setMockInitialValues({});
    final fakeMedia = _FakeMediaFileService();
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _sampleSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
      mediaFileService: fakeMedia,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();

    final song = provider.songs.firstWhere((s) => s.id == 2);
    await provider.toggleFavorite(2);
    provider.createPlaylist('Favs');
    provider.addSongToPlaylist('Favs', 2);
    await provider.playSong(provider.songs.indexOf(song));
    await Future<void>.delayed(Duration.zero);

    final renamed = await provider.renameSongOnDevice(song, 'Nova Faixa');
    expect(renamed, isTrue);
    expect(fakeMedia.renamedIds, equals([2]));
    expect(provider.songs.firstWhere((s) => s.id == 2).title, equals('Nova Faixa'));
    expect(provider.currentSong?.title, equals('Nova Faixa'));
    expect(handler.mediaItem.value?.title, equals('Nova Faixa'));

    final deleted = await provider.deleteSongFromDevice(
      provider.songs.firstWhere((s) => s.id == 2),
    );
    expect(deleted, isTrue);
    expect(fakeMedia.deletedIds, equals([2]));
    expect(provider.songs.any((s) => s.id == 2), isFalse);
    expect(provider.currentQueue.any((s) => s.id == 2), isFalse);
    expect(provider.isFavorite(2), isFalse);
    expect(provider.getPlaylistSongs('Favs'), isEmpty);

    provider.dispose();
  });
}

class _FakeMediaFileService extends MediaFileService {
  final List<int> deletedIds = [];
  final List<int> renamedIds = [];

  @override
  Future<bool> deleteSong(int songId) async {
    deletedIds.add(songId);
    return true;
  }

  @override
  Future<bool> renameSong(int songId, String newTitle) async {
    renamedIds.add(songId);
    return true;
  }
}
