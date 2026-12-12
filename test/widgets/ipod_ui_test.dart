import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jalplay/models/song.dart';
import 'package:jalplay/providers/player_provider.dart';
import 'package:jalplay/services/audio_handler.dart';
import 'package:jalplay/widgets/click_wheel.dart';
import 'package:jalplay/widgets/ipod_body.dart';
import 'package:jalplay/widgets/now_playing.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioPlayer extends Fake implements ja.AudioPlayer {
  final _playbackEventController = StreamController<ja.PlaybackEvent>.broadcast();
  final _playerStateController = StreamController<ja.PlayerState>.broadcast();
  final _currentIndexController = StreamController<int?>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  bool _playing = false;
  ja.ProcessingState _processingState = ja.ProcessingState.ready;
  Duration _position = Duration.zero;
  final Duration _duration = const Duration(seconds: 200);
  double _volume = 1.0;
  int? _currentIndex = 0;
  final List<Duration?> seekedPositions = [];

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
  Duration? get duration => _duration;

  @override
  double get speed => 1.0;

  @override
  double get volume => _volume;

  @override
  int? get currentIndex => _currentIndex;

  @override
  ja.LoopMode get loopMode => ja.LoopMode.off;

  @override
  bool get shuffleModeEnabled => false;

  @override
  List<int>? get effectiveIndices => null;

  @override
  Future<Duration?> setAudioSource(
    ja.AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    _durationController.add(_duration);
    return _duration;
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
    seekedPositions.add(position);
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
  Future<void> setShuffleModeEnabled(bool enabled) async {}

  @override
  Future<void> shuffle() async {}

  @override
  Future<void> setLoopMode(ja.LoopMode mode) async {}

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

List<Song> _testSongs() => const [
      Song(
        id: 10,
        title: 'Alpha Song',
        artist: 'Artist A',
        album: 'Album 1',
        duration: 200000,
        data: '/music/alpha.mp3',
      ),
      Song(
        id: 20,
        title: 'Beta Song',
        artist: 'Artist B',
        album: 'Album 2',
        duration: 200000,
        data: '/music/beta.mp3',
      ),
      Song(
        id: 30,
        title: 'Gamma Song',
        artist: 'Artist B',
        album: 'Album 2',
        duration: 200000,
        data: '/music/gamma.mp3',
      ),
    ];

class _TestHarness {
  final Directory tempDir;
  final _FakeAudioPlayer fakePlayer;
  final JalPlayAudioHandler handler;
  final PlayerProvider provider;

  _TestHarness._(this.tempDir, this.fakePlayer, this.handler, this.provider);

  static Future<_TestHarness> create() async {
    SharedPreferences.setMockInitialValues({});
    final tempDir = Directory.systemTemp.createTempSync('jalplay_ui_test_');
    final fakePlayer = _FakeAudioPlayer();
    final handler = JalPlayAudioHandler(
      player: fakePlayer,
      enableAudioSession: false,
    );
    final provider = PlayerProvider(
      handler,
      songLoader: (_) async => _testSongs(),
      artworkLoader: (_) async => null,
      tempDirProvider: () async => tempDir,
    );
    provider.setHasPermissionForTest(true);
    await provider.loadSongs();
    return _TestHarness._(tempDir, fakePlayer, handler, provider);
  }

  void dispose() {
    provider.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

void main() {
  testWidgets('NowPlaying progress bar seeks relative to its own width',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    await harness.provider.playSong(0);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 400,
              child: NowPlayingScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final barFinder = find.byKey(const Key('now_playing_progress_bar'));
    final rect = tester.getRect(barFinder);

    // Tap near 75% of the progress bar width
    await tester.tapAt(Offset(rect.left + rect.width * 0.75, rect.center.dy));
    await tester.pump();

    expect(harness.fakePlayer.seekedPositions.last, isNotNull);
    expect(
      harness.fakePlayer.seekedPositions.last!.inSeconds,
      closeTo(150, 3),
    );

    // Pause so animation timers don't spin indefinitely on teardown
    await harness.provider.togglePlayPause();
    await tester.pump();
  });

  testWidgets(
      'IpodBody supports nowPlaying actions, reset overlay, and allSongs ID match',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    // Playing Gamma Song inside Album 2 (queue index 1, allSongs index 2)
    await harness.provider.playSong(
      1,
      queue: harness.provider.songsByAlbum('Album 2'),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 820,
              child: IpodBody(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(harness.handler.playbackState.value.playing, isTrue);
    expect(harness.provider.isPlaying, isTrue);

    // Starts on NowPlaying because a song is active; long press center opens Ações
    final wheelCenter = tester.getCenter(find.byType(ClickWheel));
    final hold = await tester.startGesture(wheelCenter);
    await tester.pump(const Duration(milliseconds: 700));
    await hold.up();
    await tester.pump();

    expect(find.text('Ações'), findsOneWidget);
    expect(find.text('Favoritar'), findsOneWidget);

    // Tap center to favorite Gamma Song
    await tester.tapAt(wheelCenter);
    await tester.pump();
    expect(harness.provider.isFavorite(30), isTrue);

    // Navigate back via MENU to main -> Todas as Músicas (now index 0 on Main Menu)
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // MENU -> Main
    await tester.pumpAndSettle();

    await tester.tapAt(wheelCenter); // Enter Todas as Músicas directly
    await tester.pumpAndSettle();

    // Only 1 playing icon should exist (on Gamma Song), not on Beta Song (index 1)
    expect(find.text('Todas as Músicas'), findsOneWidget);
    expect(harness.provider.isPlaying, isTrue);
    expect(harness.provider.currentSong?.id, equals(30));
    expect(find.byIcon(Icons.volume_up), findsOneWidget);

    // Back to Main -> Configurações -> Redefinir Ajustes
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // Back to Main
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Configurações'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configurações'));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -380));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Redefinir Ajustes'));
    await tester.pumpAndSettle();

    // Uses Portuguese 'Cancelar' and 'Redefinir' (no 'Cancel')
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Redefinir'), findsOneWidget);

    // Cancel reset via MENU button
    await tester.tapAt(wheelCenter + const Offset(0, -85));
    await tester.pumpAndSettle();
    expect(find.text('Redefinir'), findsNothing);
  });

  testWidgets(
      'SearchScreen works with Click Wheel center selection inside IpodBody',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 820,
              child: IpodBody(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Buscar'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Beta');
    await tester.pump();

    expect(find.text('1 resultados'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);

    // Select via ClickWheel center button (transitions to NowPlaying with repeating animation)
    final wheelCenter = tester.getCenter(find.byType(ClickWheel));
    await tester.tapAt(wheelCenter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.provider.currentSong?.id, equals(20));
    expect(find.text('Tocando Agora'), findsOneWidget);

    await harness.provider.togglePlayPause();
    await tester.pump();
  });

  testWidgets('IpodBody navigates Gêneros, Pastas, and Fila (A Seguir)',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 820,
              child: IpodBody(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final wheelCenter = tester.getCenter(find.byType(ClickWheel));

    // Música -> Gêneros
    await tester.tap(find.text('Música'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gêneros'));
    await tester.pumpAndSettle();
    expect(find.text('Sem Gênero'), findsOneWidget);

    // Back -> Pastas
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // MENU
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pastas'));
    await tester.pumpAndSettle();
    expect(find.text('music'), findsOneWidget);

    // Open folder 'music' and play Alpha Song
    await tester.tap(find.text('music'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha Song'), findsOneWidget);

    // Long-press Alpha Song -> Tocar a Seguir
    final hold = await tester.startGesture(wheelCenter);
    await tester.pump(const Duration(milliseconds: 700));
    await hold.up();
    await tester.pump();
    expect(find.text('Tocar a Seguir'), findsOneWidget);
    expect(find.text('Adicionar à Fila'), findsOneWidget);

    await tester.tap(find.text('Tocar a Seguir'));
    await tester.pump();
    expect(harness.provider.currentQueue.map((s) => s.id), equals([10]));

    // Go back to Main -> Fila (A Seguir)
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // -> Pastas
    await tester.pumpAndSettle();
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // -> Música
    await tester.pumpAndSettle();
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // -> Main
    await tester.pumpAndSettle();

    await tester.tap(find.text('Fila (A Seguir)'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Alpha Song'),
      ),
      findsOneWidget,
    );

    // Long-press on queue item -> Remover da Fila
    final holdQueue = await tester.startGesture(wheelCenter);
    await tester.pump(const Duration(milliseconds: 700));
    await holdQueue.up();
    await tester.pump();
    expect(find.text('Remover da Fila'), findsOneWidget);

    await tester.tap(find.text('Remover da Fila'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(harness.provider.currentQueue, isEmpty);
    expect(find.text('Fila vazia'), findsOneWidget);

    // Advance past toast timer so no pending timers remain on teardown
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
      'IpodBody creates, renames playlists and reorders songs inside a playlist',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 820,
              child: IpodBody(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final wheelCenter = tester.getCenter(find.byType(ClickWheel));

    // Música -> Playlists
    await tester.tap(find.text('Música'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();

    // Create playlist directly from '+ Nova Playlist'
    expect(find.text('+ Nova Playlist'), findsOneWidget);
    await tester.tap(find.text('+ Nova Playlist'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Treino');
    await tester.tap(find.text('CRIAR'));
    await tester.pump();
    expect(harness.provider.playlistNames, equals(['Treino']));

    // Add 2 songs so we can test reordering
    harness.provider.addSongToPlaylist('Treino', 10);
    harness.provider.addSongToPlaylist('Treino', 20);
    await tester.pump();

    // Open playlist 'Treino'
    await tester.tap(find.text('Treino'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);

    // Long-press first song (Alpha Song) -> Mover para Baixo
    final holdSong = await tester.startGesture(wheelCenter);
    await tester.pump(const Duration(milliseconds: 700));
    await holdSong.up();
    await tester.pump();
    expect(find.text('Mover para Baixo'), findsOneWidget);

    await tester.tap(find.text('Mover para Baixo'));
    await tester.pump();
    expect(
      harness.provider.getPlaylistSongs('Treino').map((s) => s.id).toList(),
      equals([20, 10]),
    );

    // Back to Playlists and rename 'Treino' -> 'Corrida'
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // MENU
    await tester.pumpAndSettle();

    // Scroll down 1 notch to select 'Treino' (index 1), then long-press
    // Easier: tap MENU? No, simulate scroll or long-press after selecting.
    // Let's use rename directly by scrolling down on ClickWheel:
    final wheelRect = tester.getRect(find.byType(ClickWheel));
    // Drag clockwise along top of wheel to increment _selectedIndex from 0 to 1
    await tester.dragFrom(
      Offset(wheelRect.center.dx - 20, wheelRect.top + 30),
      const Offset(80, 10),
    );
    await tester.pump();

    final holdPlaylist = await tester.startGesture(wheelCenter);
    await tester.pump(const Duration(milliseconds: 700));
    await holdPlaylist.up();
    await tester.pump();
    expect(find.text('Renomear'), findsOneWidget);

    await tester.tap(find.text('Renomear'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Corrida');
    await tester.tap(find.text('SALVAR'));
    await tester.pump();

    expect(harness.provider.playlistNames, equals(['Corrida']));
    expect(
      harness.provider.getPlaylistSongs('Corrida').map((s) => s.id).toList(),
      equals([20, 10]),
    );

    // Clear feedback timer
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
      'IpodBody toggles NowPlaying scrubbing via center press and configures EQ/click/haptic',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    await harness.provider.playSong(0);
    await harness.provider.togglePlayPause(); // Pause so animations don't spin

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 820,
              child: IpodBody(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final wheelCenter = tester.getCenter(find.byType(ClickWheel));
    final wheelRect = tester.getRect(find.byType(ClickWheel));

    // Starts in NowPlaying ('Tocando Agora'); center press enters scrubbing mode
    expect(find.text('Tocando Agora'), findsOneWidget);
    await tester.tapAt(wheelCenter);
    await tester.pump();
    expect(find.text('Avançar / Voltar'), findsOneWidget);

    // Drag clockwise on wheel ring to scrub forward
    await tester.dragFrom(
      Offset(wheelRect.center.dx - 20, wheelRect.top + 30),
      const Offset(80, 10),
    );
    await tester.pump();
    expect(harness.provider.position.inSeconds, greaterThan(0));

    // Center press exits scrubbing mode back to 'Tocando Agora'
    await tester.tapAt(wheelCenter);
    await tester.pump();
    expect(find.text('Tocando Agora'), findsOneWidget);

    // Navigate back to Main -> Configurações
    await tester.tapAt(wheelCenter + const Offset(0, -85)); // MENU
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Configurações'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configurações'));
    await tester.pumpAndSettle();

    // Select Equalizador -> Rock
    await tester.tap(find.text('Equalizador (Desligado)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rock'));
    await tester.pumpAndSettle();
    expect(harness.provider.equalizerPreset, equals(EqualizerPreset.rock));
    expect(find.text('Equalizador (Rock)'), findsOneWidget);

    // Toggle Som de Clique & Vibração
    await tester.ensureVisible(find.text('Som de Clique (Ligado)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Som de Clique (Ligado)'));
    await tester.pump();
    expect(harness.provider.clickSoundEnabled, isFalse);
    expect(find.text('Som de Clique (Desligado)'), findsOneWidget);

    await tester.ensureVisible(find.text('Vibração (Ligada)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vibração (Ligada)'));
    await tester.pump();
    expect(harness.provider.hapticEnabled, isFalse);
    expect(find.text('Vibração (Desligada)'), findsOneWidget);

    // Advance past toast & seek overlay timers
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'Todas as Músicas plays without leaving screen, mini-player opens NowPlaying, and StartupScreen.allSongs works',
      (tester) async {
    final harness = await _TestHarness.create();
    addTearDown(harness.dispose);

    harness.provider.setStartupScreen(StartupScreen.allSongs);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerProvider>.value(
        value: harness.provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 820,
              child: IpodBody(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Starts directly on Todas as Músicas per StartupScreen.allSongs
    expect(find.text('Todas as Músicas'), findsOneWidget);

    // Tap Alpha Song -> starts playing AND stays on Todas as Músicas
    await tester.tap(find.text('Alpha Song'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(harness.provider.currentSong?.id, equals(10));
    expect(harness.provider.isPlaying, isTrue);
    expect(find.text('Todas as Músicas'), findsOneWidget);
    expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);

    // Advance playback position and tap Alpha Song again -> should NOT restart
    await harness.provider.seekTo(const Duration(seconds: 42));
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Alpha Song'),
      ),
    );
    await tester.pump();
    expect(harness.provider.position, equals(const Duration(seconds: 42)));

    // Pause before opening NowPlaying so repeating animations don't spin on teardown
    await harness.provider.togglePlayPause();
    await tester.pump();

    // Tapping mini-player opens NowPlaying (album art screen)
    await tester.tap(find.byKey(const Key('mini_player_bar')));
    await tester.pumpAndSettle();
    expect(find.text('Tocando Agora'), findsOneWidget);
  });
}
