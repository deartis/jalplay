import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/playlist.dart';
import '../models/song.dart';
import '../services/audio_handler.dart';
import '../services/click_service.dart';
import '../services/media_file_service.dart';

export '../services/audio_handler.dart'
    show EqualizerPreset, equalizerPresetLabels;

enum PlayerState { stopped, playing, paused }

enum SongRepeat { off, one, all }

enum SleepTimerDuration { off, fifteen, thirty, sixty }

enum SongSortField { title, artist, album }

enum StartupScreen { nowPlaying, allSongs, mainMenu }

const sleepTimerLabels = ['Desligado', '15 min', '30 min', '60 min'];
const sortFieldLabels = ['Título', 'Artista', 'Álbum'];
const startupScreenLabels = [
  'Tocando Agora',
  'Todas as Músicas',
  'Menu Principal',
];

typedef SongLoader = Future<List<Song>> Function(SongSortField sortField);
typedef ArtworkLoader = Future<Uint8List?> Function(int songId);
typedef TempDirProvider = Future<Directory> Function();

class PlayerProvider extends ChangeNotifier {
  final JalPlayAudioHandler _handler;
  final OnAudioQuery _audioQuery;
  final SongLoader? _songLoader;
  final ArtworkLoader? _artworkLoader;
  final TempDirProvider _tempDirProvider;
  final MediaFileService _mediaFileService;

  final List<StreamSubscription<dynamic>> _subs = [];

  List<Song> _songs = [];
  List<Song> _currentQueue = [];
  int _currentIndex = -1;
  PlayerState _playerState = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isLoading = false;
  bool _isShuffle = false;
  SongRepeat _repeatMode = SongRepeat.off;
  bool _hasPermission = false;
  double _volume = 1.0;
  List<int> _favoriteSongIds = [];
  bool _prefsLoaded = false;
  bool _stateLoaded = false;
  int _lastSavedSecond = -1;

  // Artwork cache
  final Map<int, Uint8List?> _artworkCache = {};
  final Map<String, Uri> _artFileCache = {};
  final Map<String, Future<void>> _artSyncInFlight = {};

  // Settings
  SleepTimerDuration _sleepTimer = SleepTimerDuration.off;
  Timer? _sleepTimerInstance;
  SongSortField _sortField = SongSortField.title;
  String _ipodTheme = 'classic';
  EqualizerPreset _equalizerPreset = EqualizerPreset.off;
  bool _clickSoundEnabled = true;
  bool _hapticEnabled = true;
  StartupScreen _startupScreen = StartupScreen.nowPlaying;

  // Playlists
  List<Playlist> _playlists = [];

  // Getters
  List<Song> get songs => _songs;
  List<Song> get currentQueue => List.unmodifiable(_currentQueue);
  int get currentIndex => _currentIndex;
  Song? get currentSong =>
      _currentIndex >= 0 && _currentIndex < _currentQueue.length
          ? _currentQueue[_currentIndex]
          : null;
  PlayerState get playerState => _playerState;
  Duration get position => _position;
  Duration get duration => _duration;
  bool get isLoading => _isLoading;
  bool get isPlaying => _playerState == PlayerState.playing;
  bool get isShuffle => _isShuffle;
  SongRepeat get repeatMode => _repeatMode;
  bool get hasPermission => _hasPermission;
  double get volume => _volume;
  List<int> get favoriteSongIds => _favoriteSongIds;
  List<Song> get favoriteSongs =>
      _songs.where((s) => _favoriteSongIds.contains(s.id)).toList();

  SleepTimerDuration get sleepTimer => _sleepTimer;
  bool get isSleepTimerActive => _sleepTimerInstance != null;
  SongSortField get sortField => _sortField;
  String get ipodTheme => _ipodTheme;
  EqualizerPreset get equalizerPreset => _equalizerPreset;
  bool get clickSoundEnabled => _clickSoundEnabled;
  bool get hapticEnabled => _hapticEnabled;
  StartupScreen get startupScreen => _startupScreen;

  void setIpodTheme(String theme) {
    _ipodTheme = theme;
    notifyListeners();
    _savePrefs();
  }

  void setStartupScreen(StartupScreen screen) {
    _startupScreen = screen;
    notifyListeners();
    _savePrefs();
  }

  Future<void> setEqualizerPreset(EqualizerPreset preset) async {
    _equalizerPreset = preset;
    await _handler.applyEqualizerPreset(preset);
    notifyListeners();
    await _savePrefs();
  }

  void setClickSoundEnabled(bool enabled) {
    _clickSoundEnabled = enabled;
    ClickService().soundEnabled = enabled;
    notifyListeners();
    _savePrefs();
  }

  void setHapticEnabled(bool enabled) {
    _hapticEnabled = enabled;
    ClickService().hapticEnabled = enabled;
    notifyListeners();
    _savePrefs();
  }

  // Playlists
  List<Playlist> get playlists => List.unmodifiable(_playlists);
  List<String> get playlistNames => _playlists.map((p) => p.name).toList();
  bool hasPlaylist(String name) => _playlists.any((p) => p.name == name);
  List<int> getPlaylistSongIds(String name) =>
      _playlists.firstWhere((p) => p.name == name).songIds;

  List<Song> getPlaylistSongs(String name) {
    final ids = getPlaylistSongIds(name);
    final byId = {for (final s in _songs) s.id: s};
    return [
      for (final id in ids) ?byId[id],
    ];
  }

  bool isSongInPlaylist(String name, int songId) =>
      getPlaylistSongIds(name).contains(songId);

  double get progress {
    if (_duration.inMilliseconds == 0) return 0.0;
    return (_position.inMilliseconds / _duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
  }

  PlayerProvider(
    this._handler, {
    OnAudioQuery? audioQuery,
    SongLoader? songLoader,
    ArtworkLoader? artworkLoader,
    TempDirProvider? tempDirProvider,
    MediaFileService? mediaFileService,
  })  : _audioQuery = audioQuery ?? OnAudioQuery(),
        _songLoader = songLoader,
        _artworkLoader = artworkLoader,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _mediaFileService = mediaFileService ?? MediaFileService() {
    _initListeners();
  }

  void _initListeners() {
    _subs.add(_handler.playbackState.listen((state) {
      if (state.playing) {
        _playerState = PlayerState.playing;
      } else {
        switch (state.processingState) {
          case AudioProcessingState.idle:
            _playerState = PlayerState.stopped;
          case AudioProcessingState.loading:
          case AudioProcessingState.buffering:
            _playerState = PlayerState.playing;
          case AudioProcessingState.ready:
            _playerState = PlayerState.paused;
          case AudioProcessingState.completed:
            _playerState = PlayerState.paused;
          default:
            _playerState = PlayerState.paused;
        }
      }

      // Cancel sleep timer on stop
      if (_playerState == PlayerState.stopped && _sleepTimerInstance != null) {
        _cancelSleepTimer();
      }

      _isShuffle = state.shuffleMode == AudioServiceShuffleMode.all;
      _repeatMode = state.repeatMode == AudioServiceRepeatMode.one
          ? SongRepeat.one
          : state.repeatMode == AudioServiceRepeatMode.all
              ? SongRepeat.all
              : SongRepeat.off;

      notifyListeners();
      _saveState();
    }));

    _subs.add(_handler.player.positionStream.listen((pos) {
      _position = pos;
      notifyListeners();
      final sec = pos.inSeconds;
      if (sec != _lastSavedSecond && sec % 5 == 0) {
        _lastSavedSecond = sec;
        _saveState();
      }
    }));

    _subs.add(_handler.player.durationStream.listen((dur) {
      if (dur != null) {
        _duration = dur;
        notifyListeners();
      }
    }));

    _subs.add(_handler.player.currentIndexStream.listen((index) {
      if (index != null && index >= 0 && index < _currentQueue.length) {
        _currentIndex = index;
        _syncNotificationArtwork(_currentQueue[index]);
        notifyListeners();
        _saveState();
      }
    }));

    _subs.add(_handler.player.volumeStream.listen((val) {
      _volume = _handler.isDucked ? _handler.userVolume : val;
      notifyListeners();
    }));
  }

  // ─── Sleep Timer ───

  void setSleepTimer(SleepTimerDuration duration) {
    _sleepTimer = duration;
    _cancelSleepTimer();
    if (duration == SleepTimerDuration.off) {
      notifyListeners();
      _savePrefs();
      return;
    }
    _scheduleSleepTimer(duration);
    notifyListeners();
    _savePrefs();
  }

  void _scheduleSleepTimer(SleepTimerDuration duration) {
    final minutes = switch (duration) {
      SleepTimerDuration.fifteen => 15,
      SleepTimerDuration.thirty => 30,
      SleepTimerDuration.sixty => 60,
      _ => 0,
    };
    if (minutes > 0) {
      _sleepTimerInstance = Timer(
        Duration(minutes: minutes),
        _onSleepTimerFired,
      );
    }
  }

  void _cancelSleepTimer() {
    _sleepTimerInstance?.cancel();
    _sleepTimerInstance = null;
  }

  void _onSleepTimerFired() {
    _sleepTimerInstance = null;
    if (_playerState == PlayerState.playing ||
        _playerState == PlayerState.paused) {
      _handler.stop();
    }
    notifyListeners();
  }

  // ─── Song Sort ───

  void setSortField(SongSortField field) {
    _sortField = field;
    notifyListeners();
    _savePrefs();
    _sortSongs();
  }

  void _sortSongsList(List<Song> list) {
    int compareText(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());

    switch (_sortField) {
      case SongSortField.title:
        list.sort((a, b) {
          final cmp = compareText(a.title, b.title);
          return cmp != 0 ? cmp : compareText(a.artist, b.artist);
        });
      case SongSortField.artist:
        list.sort((a, b) {
          final cmp = compareText(a.artist, b.artist);
          if (cmp != 0) return cmp;
          final albumCmp = compareText(a.album, b.album);
          return albumCmp != 0 ? albumCmp : compareText(a.title, b.title);
        });
      case SongSortField.album:
        list.sort((a, b) {
          final cmp = compareText(a.album, b.album);
          return cmp != 0 ? cmp : compareText(a.title, b.title);
        });
    }
  }

  void _sortSongs() {
    _sortSongsList(_songs);
    // Avoid interrupting active playback or clobbering a custom album/playlist queue
    if (_currentIndex < 0 && _playerState == PlayerState.stopped) {
      _rebuildQueue();
    }
    notifyListeners();
  }

  // ─── Rescan Library ───

  Future<void> rescanLibrary() async {
    if (!_hasPermission) return;
    _artworkCache.clear();
    _artFileCache.clear();
    await loadSongs();
  }

  // ─── Reset Settings ───

  Future<void> resetSettings() async {
    _cancelSleepTimer();
    _sleepTimer = SleepTimerDuration.off;
    _sortField = SongSortField.title;
    _isShuffle = false;
    _repeatMode = SongRepeat.off;
    _favoriteSongIds = [];
    _volume = 1.0;
    _artworkCache.clear();
    _artFileCache.clear();
    _playlists = [];
    _ipodTheme = 'classic';
    _equalizerPreset = EqualizerPreset.off;
    _clickSoundEnabled = true;
    _hapticEnabled = true;
    _startupScreen = StartupScreen.nowPlaying;
    ClickService().soundEnabled = true;
    ClickService().hapticEnabled = true;

    await _handler.stop();
    await _handler.setShuffleMode(AudioServiceShuffleMode.none);
    await _handler.setRepeatMode(AudioServiceRepeatMode.none);
    await _handler.setUserVolume(1.0);
    await _handler.applyEqualizerPreset(EqualizerPreset.off);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}

    await _sortAndRebuild();
    notifyListeners();
  }

  // ─── Playlists ───

  void createPlaylist(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    if (hasPlaylist(trimmed)) return;
    _playlists.add(Playlist(name: trimmed, songIds: []));
    notifyListeners();
    _savePrefs();
  }

  void deletePlaylist(String name) {
    _playlists.removeWhere((p) => p.name == name);
    notifyListeners();
    _savePrefs();
  }

  void addSongToPlaylist(String name, int songId) {
    final idx = _playlists.indexWhere((p) => p.name == name);
    if (idx < 0) return;
    if (_playlists[idx].songIds.contains(songId)) return;
    final updated = _playlists[idx].copyWith(
      songIds: [..._playlists[idx].songIds, songId],
    );
    _playlists[idx] = updated;
    notifyListeners();
    _savePrefs();
  }

  void removeSongFromPlaylist(String name, int songId) {
    final idx = _playlists.indexWhere((p) => p.name == name);
    if (idx < 0) return;
    final updated = _playlists[idx].copyWith(
      songIds: _playlists[idx].songIds.where((id) => id != songId).toList(),
    );
    _playlists[idx] = updated;
    notifyListeners();
    _savePrefs();
  }

  void moveSongInPlaylist(String name, int oldIndex, int newIndex) {
    final idx = _playlists.indexWhere((p) => p.name == name);
    if (idx < 0) return;
    final ids = List<int>.from(_playlists[idx].songIds);
    if (oldIndex < 0 ||
        oldIndex >= ids.length ||
        newIndex < 0 ||
        newIndex >= ids.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    _playlists[idx] = _playlists[idx].copyWith(songIds: ids);
    notifyListeners();
    _savePrefs();
  }

  void renamePlaylist(String oldName, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    if (oldName == trimmed) return;
    if (hasPlaylist(trimmed)) return;
    final idx = _playlists.indexWhere((p) => p.name == oldName);
    if (idx < 0) return;
    _playlists[idx] = _playlists[idx].copyWith(name: trimmed);
    notifyListeners();
    _savePrefs();
  }

  // ─── Permission ───

  Future<bool> requestPermission() async {
    if (await Permission.audio.isGranted) {
      _hasPermission = true;
      await _requestNotificationPermissionIfNeeded();
      notifyListeners();
      return true;
    }
    var status = await Permission.audio.request();
    if (status.isGranted) {
      _hasPermission = true;
      await _requestNotificationPermissionIfNeeded();
      notifyListeners();
      return true;
    }
    status = await Permission.storage.request();
    _hasPermission = status.isGranted;
    if (_hasPermission) {
      await _requestNotificationPermissionIfNeeded();
    }
    notifyListeners();
    return _hasPermission;
  }

  Future<void> _requestNotificationPermissionIfNeeded() async {
    try {
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Non-Android platforms or tests may not register permission handlers
    }
  }

  @visibleForTesting
  void setHasPermissionForTest(bool value) {
    _hasPermission = value;
  }

  // ─── Load songs ───

  Future<void> loadSongs() async {
    if (!_hasPermission) return;
    _isLoading = true;
    notifyListeners();

    try {
      if (!_prefsLoaded) {
        await _loadSavedPrefs();
      }

      if (_songLoader != null) {
        _songs = List<Song>.from(await _songLoader(_sortField));
      } else {
        final sortType = switch (_sortField) {
          SongSortField.title => SongSortType.TITLE,
          SongSortField.artist => SongSortType.ARTIST,
          SongSortField.album => SongSortType.ALBUM,
        };

        final songModels = await _audioQuery.querySongs(
          sortType: sortType,
          orderType: OrderType.ASC_OR_SMALLER,
          uriType: UriType.EXTERNAL,
          ignoreCase: true,
        );

        _songs = songModels
            .where((s) {
              if (s.duration == null || s.duration! < 30000) return false;
              if (s.isMusic != null && !s.isMusic!) return false;

              final path = s.data.toLowerCase();
              final title = s.title.toLowerCase();
              final displayName = s.displayName.toLowerCase();

              if (path.contains('whatsapp') || path.contains('telegram')) {
                return false;
              }
              if (title.startsWith('aud_') ||
                  title.startsWith('aud-') ||
                  title.startsWith('ptt-')) {
                return false;
              }
              if (displayName.startsWith('aud_') ||
                  displayName.startsWith('aud-') ||
                  displayName.startsWith('ptt-')) {
                return false;
              }

              return true;
            })
            .map((s) => Song.fromSongModel(s))
            .toList();
      }

      _sortSongsList(_songs);

      if (!_stateLoaded ||
          (_currentIndex < 0 && _playerState == PlayerState.stopped)) {
        await _rebuildQueue();
        if (!_stateLoaded) {
          await _restorePlaybackState();
        }
      }
    } catch (e) {
      debugPrint('Error loading songs: $e');
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<void> _sortAndRebuild() async {
    _sortSongsList(_songs);
    _currentIndex = -1;
    _position = Duration.zero;
    await _rebuildQueue();
  }

  List<MediaItem> _toMediaItems(List<Song> songs) =>
      songs.map(_toMediaItem).toList();

  Future<void> _rebuildQueue() async {
    _currentQueue = List.from(_songs);
    await _handler.updateQueue(_toMediaItems(_currentQueue));
  }

  // ─── Artwork ───

  Future<Uint8List?> getArtwork(int songId) async {
    if (_artworkCache.containsKey(songId)) return _artworkCache[songId];
    try {
      final artwork = _artworkLoader != null
          ? await _artworkLoader(songId)
          : await _audioQuery.queryArtwork(
              songId,
              ArtworkType.AUDIO,
              quality: 100,
              size: 300,
            );
      _artworkCache[songId] = artwork;
      return artwork;
    } catch (e) {
      _artworkCache[songId] = null;
      return null;
    }
  }

  Future<void> _syncNotificationArtwork(Song song) {
    final key = song.albumId != null ? 'album_${song.albumId}' : 'song_${song.id}';
    final cachedUri = _artFileCache[key];
    if (cachedUri != null) {
      return _handler.updateMediaItemArt(song.id.toString(), cachedUri);
    }

    final inFlight = _artSyncInFlight[key];
    if (inFlight != null) {
      return inFlight.then((_) {
        final uri = _artFileCache[key];
        if (uri != null) {
          return _handler.updateMediaItemArt(song.id.toString(), uri);
        }
      });
    }

    final future = () async {
      try {
        final bytes = await getArtwork(song.id);
        if (bytes == null || bytes.isEmpty) return;
        final tempDir = await _tempDirProvider();
        final file = File(p.join(tempDir.path, 'jalplay_art_$key.jpg'));
        if (!await file.exists()) {
          await file.writeAsBytes(bytes, flush: true);
        }
        final uri = Uri.file(file.path);
        _artFileCache[key] = uri;
        await _handler.updateMediaItemArt(song.id.toString(), uri);
      } catch (e) {
        debugPrint('JALPlay: Error caching notification artwork: $e');
      } finally {
        _artSyncInFlight.remove(key);
      }
    }();

    _artSyncInFlight[key] = future;
    return future;
  }

  MediaItem _toMediaItem(Song s) {
    final artKey = s.albumId != null ? 'album_${s.albumId}' : 'song_${s.id}';
    return MediaItem(
      id: s.id.toString(),
      title: s.title,
      artist: s.artist,
      album: s.album,
      duration: Duration(milliseconds: s.duration),
      artUri: _artFileCache[artKey],
      extras: {'filePath': s.data ?? ''},
    );
  }

  // ─── Playback & Queue controls ───

  Future<void> playSong(int index, {List<Song>? queue}) async {
    final targetQueue = queue ?? _songs;
    if (index < 0 || index >= targetQueue.length) return;

    bool queueChanged = _currentQueue.length != targetQueue.length;
    if (!queueChanged) {
      for (int i = 0; i < targetQueue.length; i++) {
        if (_currentQueue[i].id != targetQueue[i].id) {
          queueChanged = true;
          break;
        }
      }
    }

    if (queueChanged) {
      _currentQueue = List.from(targetQueue);
      await _handler.updateQueue(_toMediaItems(_currentQueue));
    }

    _currentIndex = index;
    await _handler.playIndex(index);
    unawaited(_syncNotificationArtwork(_currentQueue[index]));
    notifyListeners();
  }

  Future<void> playQueueItem(int index) async {
    if (index < 0 || index >= _currentQueue.length) return;
    _currentIndex = index;
    await _handler.playIndex(index);
    unawaited(_syncNotificationArtwork(_currentQueue[index]));
    notifyListeners();
  }

  Future<void> playNext(Song song) async {
    if (_currentQueue.isEmpty || _currentIndex < 0) {
      await playSong(0, queue: [song]);
      return;
    }
    final insertIndex = (_currentIndex + 1).clamp(0, _currentQueue.length);
    _currentQueue.insert(insertIndex, song);
    await _handler.insertQueueItemAt(insertIndex, _toMediaItem(song));
    notifyListeners();
  }

  Future<void> addToQueue(Song song) async {
    if (_currentQueue.isEmpty) {
      _currentQueue = [song];
      await _handler.updateQueue([_toMediaItem(song)]);
      notifyListeners();
      return;
    }
    _currentQueue.add(song);
    await _handler.addQueueItem(_toMediaItem(song));
    notifyListeners();
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _currentQueue.length) return;
    _currentQueue.removeAt(index);
    await _handler.removeQueueItemAt(index);

    if (_currentQueue.isEmpty) {
      _currentIndex = -1;
      await _handler.stop();
    } else if (index < _currentIndex) {
      _currentIndex--;
    } else if (index == _currentIndex) {
      _currentIndex = _currentIndex.clamp(0, _currentQueue.length - 1);
    }
    notifyListeners();
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= _currentQueue.length ||
        newIndex < 0 ||
        newIndex >= _currentQueue.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = _currentQueue.removeAt(oldIndex);
    _currentQueue.insert(newIndex, moved);

    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }

    await _handler.moveQueueItem(oldIndex, newIndex);
    notifyListeners();
  }

  Future<void> togglePlayPause() async {
    if (_playerState == PlayerState.playing) {
      await _handler.pause();
    } else if (_playerState == PlayerState.paused) {
      await _handler.play();
    } else if (_currentIndex >= 0) {
      await playSong(
        _currentIndex,
        queue: _currentQueue.isNotEmpty ? _currentQueue : null,
      );
    }
  }

  Future<void> next() => _handler.skipToNext();

  Future<void> previous() => _handler.skipToPrevious();

  Future<void> seekTo(Duration position) => _handler.seek(position);

  Future<void> seekRelative(int seconds) async {
    final newPos = _position + Duration(seconds: seconds);
    Duration clamped = newPos;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (clamped > _duration) clamped = _duration;
    await seekTo(clamped);
  }

  Future<void> fastForward({int seconds = 5}) => seekRelative(seconds);

  Future<void> rewind({int seconds = 5}) => seekRelative(-seconds);

  Future<void> setVolume(double val) async {
    final clamped = val.clamp(0.0, 1.0);
    _volume = clamped;
    notifyListeners();
    await _handler.setUserVolume(clamped);
  }

  void toggleShuffle() {
    final newMode = _isShuffle
        ? AudioServiceShuffleMode.none
        : AudioServiceShuffleMode.all;
    _handler.setShuffleMode(newMode);
  }

  void toggleRepeat() {
    AudioServiceRepeatMode newMode;
    switch (_repeatMode) {
      case SongRepeat.off:
        newMode = AudioServiceRepeatMode.all;
      case SongRepeat.all:
        newMode = AudioServiceRepeatMode.one;
      case SongRepeat.one:
        newMode = AudioServiceRepeatMode.none;
    }
    _handler.setRepeatMode(newMode);
  }

  // ─── Menu helpers ───

  List<String> get artists {
    final set = <String>{};
    for (final s in _songs) {
      set.add(s.artist);
    }
    return set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<String> get albums {
    final set = <String>{};
    for (final s in _songs) {
      set.add(s.album);
    }
    return set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<String> get genres {
    final set = <String>{};
    for (final s in _songs) {
      set.add(s.genre);
    }
    return set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<String> get folderPaths {
    final set = <String>{};
    for (final s in _songs) {
      if (s.folderPath.isNotEmpty) {
        set.add(s.folderPath);
      }
    }
    final list = set.toList();
    list.sort((a, b) {
      final nameCmp = p
          .basename(a)
          .toLowerCase()
          .compareTo(p.basename(b).toLowerCase());
      return nameCmp != 0 ? nameCmp : a.toLowerCase().compareTo(b.toLowerCase());
    });
    return list;
  }

  String folderDisplayName(String folderPath) {
    if (folderPath.isEmpty) return 'Pasta Desconhecida';
    final name = p.basename(folderPath);
    if (name.isEmpty) return folderPath;
    final hasDuplicateName = folderPaths.any(
      (other) =>
          other != folderPath &&
          p.basename(other).toLowerCase() == name.toLowerCase(),
    );
    if (hasDuplicateName) {
      final parent = p.basename(p.dirname(folderPath));
      if (parent.isNotEmpty && parent != '.' && parent != p.separator) {
        return '$parent/$name';
      }
    }
    return name;
  }

  List<Song> songsByArtist(String artist) =>
      _songs.where((s) => s.artist == artist).toList();

  List<Song> songsByAlbum(String album) =>
      _songs.where((s) => s.album == album).toList();

  List<Song> songsByGenre(String genre) =>
      _songs.where((s) => s.genre == genre).toList();

  List<Song> songsByFolder(String folderPath) =>
      _songs.where((s) => s.folderPath == folderPath).toList();

  List<Song> search(String query) {
    if (query.trim().isEmpty) return _songs;
    final q = query.toLowerCase();
    return _songs
        .where(
          (s) =>
              s.title.toLowerCase().contains(q) ||
              s.artist.toLowerCase().contains(q) ||
              s.album.toLowerCase().contains(q) ||
              s.genre.toLowerCase().contains(q),
        )
        .toList();
  }

  bool isFavorite(int songId) => _favoriteSongIds.contains(songId);

  Future<void> toggleFavorite(int songId) async {
    if (_favoriteSongIds.contains(songId)) {
      _favoriteSongIds.remove(songId);
    } else {
      _favoriteSongIds.add(songId);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'jalplay_favorites',
        _favoriteSongIds.map((id) => id.toString()).toList(),
      );
    } catch (e) {
      debugPrint('Error saving favorites: $e');
    }
  }

  // ─── Device File Management (Delete / Rename) ───

  Future<bool> deleteSongFromDevice(Song song) async {
    if (song.id < 0) return false;
    final deleted = await _mediaFileService.deleteSong(song.id);
    if (!deleted) return false;

    // Remove all occurrences of the deleted song from the active queue.
    for (int i = _currentQueue.length - 1; i >= 0; i--) {
      if (_currentQueue[i].id == song.id) {
        await removeFromQueue(i);
      }
    }

    _songs.removeWhere((s) => s.id == song.id);
    _favoriteSongIds.remove(song.id);
    _artworkCache.remove(song.id);
    _playlists = _playlists
        .map(
          (pl) => pl.copyWith(
            songIds: pl.songIds.where((id) => id != song.id).toList(),
          ),
        )
        .toList();

    notifyListeners();
    await _savePrefs();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'jalplay_favorites',
        _favoriteSongIds.map((id) => id.toString()).toList(),
      );
    } catch (_) {}
    return true;
  }

  Future<bool> renameSongOnDevice(Song song, String newTitle) async {
    final trimmed = newTitle.trim();
    if (song.id < 0 || trimmed.isEmpty) return false;
    final renamed = await _mediaFileService.renameSong(song.id, trimmed);
    if (!renamed) return false;

    String? updatedData = song.data;
    if (updatedData != null && updatedData.isNotEmpty) {
      final dir = p.dirname(updatedData);
      final ext = p.extension(updatedData);
      final sanitized = trimmed.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
      final fileName =
          ext.isNotEmpty && !sanitized.toLowerCase().endsWith(ext.toLowerCase())
              ? '$sanitized$ext'
              : sanitized;
      updatedData = p.join(dir, fileName);
    }

    final updatedSong = song.copyWith(title: trimmed, data: updatedData);

    for (int i = 0; i < _songs.length; i++) {
      if (_songs[i].id == song.id) {
        _songs[i] = updatedSong;
      }
    }
    for (int i = 0; i < _currentQueue.length; i++) {
      if (_currentQueue[i].id == song.id) {
        _currentQueue[i] = updatedSong;
      }
    }

    if (_sortField == SongSortField.title) {
      _sortSongsList(_songs);
    }

    await _handler.updateMediaItemTitle(song.id.toString(), trimmed);
    notifyListeners();
    return true;
  }

  // ─── External Audio (ACTION_VIEW) ───

  Future<void> playExternalUri(String uri, {String? title}) async {
    final trimmed = uri.trim();
    if (trimmed.isEmpty) return;

    // Match against loaded library first so album art & full queue work if present.
    final parsed = Uri.tryParse(trimmed);
    final decodedPath = (parsed != null && parsed.scheme == 'file')
        ? parsed.toFilePath()
        : trimmed;
    final libIdx = _songs.indexWhere(
      (s) => s.data == trimmed || s.data == decodedPath,
    );
    if (libIdx >= 0) {
      await playSong(libIdx);
      return;
    }

    String resolvedTitle = title?.trim() ?? '';
    if (resolvedTitle.isEmpty) {
      final pathPart = parsed != null && parsed.path.isNotEmpty
          ? parsed.path
          : trimmed;
      resolvedTitle = p.basenameWithoutExtension(pathPart);
    }
    if (resolvedTitle.isEmpty) {
      resolvedTitle = 'Áudio Externo';
    }

    final externalSong = Song(
      id: -(trimmed.hashCode.abs() + 1),
      title: resolvedTitle,
      artist: 'Arquivo Externo',
      album: '',
      duration: 0,
      data: trimmed,
    );
    await playSong(0, queue: [externalSong]);
  }

  // ─── Persistence ───

  Future<void> _saveState() async {
    if (!_stateLoaded) return;
    if (_playerState == PlayerState.stopped) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final song = currentSong;
      if (song != null && song.id >= 0) {
        await prefs.setString('jalplay_last_song_id', song.id.toString());
        await prefs.setInt(
          'jalplay_last_position_ms',
          _position.inMilliseconds,
        );
      }
      await prefs.setBool('jalplay_is_shuffle', _isShuffle);
      await prefs.setString('jalplay_repeat_mode', _repeatMode.name);
    } catch (e) {
      debugPrint('Error saving state: $e');
    }
  }

  Future<void> _savePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jalplay_sleep_timer', _sleepTimer.name);
      await prefs.setString('jalplay_sort_field', _sortField.name);
      await prefs.setString('jalplay_ipod_theme', _ipodTheme);
      await prefs.setString('jalplay_equalizer', _equalizerPreset.name);
      await prefs.setBool('jalplay_click_sound', _clickSoundEnabled);
      await prefs.setBool('jalplay_haptic', _hapticEnabled);
      await prefs.setString('jalplay_startup_screen', _startupScreen.name);
      await prefs.setString(
        'jalplay_playlists',
        Playlist.encodeList(_playlists),
      );
    } catch (e) {
      debugPrint('Error saving prefs: $e');
    }
  }

  Future<void> _loadSavedPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final savedSleep = prefs.getString('jalplay_sleep_timer');
      if (savedSleep != null) {
        _sleepTimer = SleepTimerDuration.values.firstWhere(
          (e) => e.name == savedSleep,
          orElse: () => SleepTimerDuration.off,
        );
        if (_sleepTimer != SleepTimerDuration.off) {
          _scheduleSleepTimer(_sleepTimer);
        }
      }

      final savedSort = prefs.getString('jalplay_sort_field');
      if (savedSort != null) {
        _sortField = SongSortField.values.firstWhere(
          (e) => e.name == savedSort,
          orElse: () => SongSortField.title,
        );
      }
      _ipodTheme = prefs.getString('jalplay_ipod_theme') ?? 'classic';

      final savedEq = prefs.getString('jalplay_equalizer');
      if (savedEq != null) {
        _equalizerPreset = EqualizerPreset.values.firstWhere(
          (e) => e.name == savedEq,
          orElse: () => EqualizerPreset.off,
        );
        await _handler.applyEqualizerPreset(_equalizerPreset);
      }

      _clickSoundEnabled = prefs.getBool('jalplay_click_sound') ?? true;
      _hapticEnabled = prefs.getBool('jalplay_haptic') ?? true;
      ClickService().soundEnabled = _clickSoundEnabled;
      ClickService().hapticEnabled = _hapticEnabled;

      final savedStartup = prefs.getString('jalplay_startup_screen');
      if (savedStartup != null) {
        _startupScreen = StartupScreen.values.firstWhere(
          (e) => e.name == savedStartup,
          orElse: () => StartupScreen.nowPlaying,
        );
      }

      final savedPlaylists = prefs.getString('jalplay_playlists');
      if (savedPlaylists != null && savedPlaylists.isNotEmpty) {
        _playlists = Playlist.decodeList(savedPlaylists);
      }

      final savedFavorites = prefs.getStringList('jalplay_favorites');
      if (savedFavorites != null) {
        _favoriteSongIds = savedFavorites
            .map((idStr) => int.tryParse(idStr))
            .whereType<int>()
            .toList();
      }
    } catch (e) {
      debugPrint('Error loading saved prefs: $e');
    } finally {
      _prefsLoaded = true;
    }
  }

  Future<void> _restorePlaybackState() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final savedShuffle = prefs.getBool('jalplay_is_shuffle') ?? false;
      final shuffleMode = savedShuffle
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none;
      await _handler.setShuffleMode(shuffleMode);

      final savedRepeat = prefs.getString('jalplay_repeat_mode') ?? 'off';
      final repeatMode = switch (savedRepeat) {
        'one' => AudioServiceRepeatMode.one,
        'all' => AudioServiceRepeatMode.all,
        _ => AudioServiceRepeatMode.none,
      };
      await _handler.setRepeatMode(repeatMode);

      final lastSongId = prefs.getString('jalplay_last_song_id');
      final lastPositionMs = prefs.getInt('jalplay_last_position_ms') ?? 0;
      if (lastSongId != null) {
        final idx = _songs.indexWhere((s) => s.id.toString() == lastSongId);
        if (idx >= 0) {
          _currentIndex = idx;
          _position = Duration(milliseconds: lastPositionMs);
          _duration = Duration(milliseconds: _songs[idx].duration);
          await _handler.prepareIndex(
            idx,
            Duration(milliseconds: lastPositionMs),
          );
          await _syncNotificationArtwork(_songs[idx]);
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('Error loading saved state: $e');
    } finally {
      _stateLoaded = true;
      await _saveState();
    }
  }

  Future<void> shutdown() async {
    await _handler.stop();
    await SystemNavigator.pop();
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    _subs.clear();
    _sleepTimerInstance?.cancel();
    _handler.disposePlayer();
    super.dispose();
  }
}

class IpodThemeData {
  final List<Color> bodyGradient;
  final List<Color> wheelGradient;
  final Color wheelLabelColor;
  final List<Color> wheelCenterGradient;

  // Display screen theme colors
  final Color screenBg;
  final Color screenBgAlt;
  final Color primary;
  final Color accent;
  final Color darkAccent;
  final Color subtitleColor;

  const IpodThemeData({
    required this.bodyGradient,
    required this.wheelGradient,
    required this.wheelLabelColor,
    required this.wheelCenterGradient,
    required this.screenBg,
    required this.screenBgAlt,
    required this.primary,
    required this.accent,
    required this.darkAccent,
    required this.subtitleColor,
  });
}

const Map<String, IpodThemeData> ipodThemes = {
  'classic': IpodThemeData(
    bodyGradient: [Color(0xFFF8F8F8), Color(0xFFE8E8E8), Color(0xFFD8D8D8)],
    wheelGradient: [Color(0xFFFAFAFA), Color(0xFFDFDFDF), Color(0xFFC4C4C4)],
    wheelLabelColor: Color(0xFF0071C5),
    wheelCenterGradient: [
      Color(0xFFF5F5F5),
      Color(0xFFDDDDDD),
      Color(0xFFC8C8C8),
    ],
    screenBg: Color(0xFF1A1A2E),
    screenBgAlt: Color(0xFF16162A),
    primary: Color(0xFF0071C5),
    accent: Color(0xFF00BFFF),
    darkAccent: Color(0xFF0F3460),
    subtitleColor: Color(0xFF4A90A4),
  ),
  'charcoal': IpodThemeData(
    bodyGradient: [Color(0xFF404040), Color(0xFF282828), Color(0xFF181818)],
    wheelGradient: [Color(0xFF383838), Color(0xFF242424), Color(0xFF1C1C1C)],
    wheelLabelColor: Color(0xFF00A300),
    wheelCenterGradient: [
      Color(0xFF4A4A4A),
      Color(0xFF333333),
      Color(0xFF222222),
    ],
    screenBg: Color(0xFF0D1B0D),
    screenBgAlt: Color(0xFF081408),
    primary: Color(0xFF00A300),
    accent: Color(0xFF39FF14),
    darkAccent: Color(0xFF002200),
    subtitleColor: Color(0xFF008000),
  ),
  'cobalt': IpodThemeData(
    bodyGradient: [Color(0xFF0A4D68), Color(0xFF088395), Color(0xFF05BFDB)],
    wheelGradient: [Color(0xFF0E2954), Color(0xFF0A4D68), Color(0xFF088395)],
    wheelLabelColor: Colors.white,
    wheelCenterGradient: [
      Color(0xFF088395),
      Color(0xFF0A4D68),
      Color(0xFF05BFDB),
    ],
    screenBg: Color(0xFF0E1A2F),
    screenBgAlt: Color(0xFF0A1426),
    primary: Color(0xFF0A4D68),
    accent: Color(0xFF05BFDB),
    darkAccent: Color(0xFF088395),
    subtitleColor: Color(0xFF4A90A4),
  ),
  'rose': IpodThemeData(
    bodyGradient: [Color(0xFFFFB6C1), Color(0xFFFF69B4), Color(0xFFFF1493)],
    wheelGradient: [Color(0xFFFFF0F5), Color(0xFFFFB6C1), Color(0xFFFF69B4)],
    wheelLabelColor: Color(0xFFFF1493),
    wheelCenterGradient: [
      Color(0xFFFFF0F5),
      Color(0xFFFFC0CB),
      Color(0xFFFFB6C1),
    ],
    screenBg: Color(0xFF2B0A1A),
    screenBgAlt: Color(0xFF200713),
    primary: Color(0xFFC71585),
    accent: Color(0xFFFF69B4),
    darkAccent: Color(0xFF4A0E2E),
    subtitleColor: Color(0xFFFFB6C1),
  ),
  'u2': IpodThemeData(
    bodyGradient: [Color(0xFF262626), Color(0xFF161616), Color(0xFF0A0A0A)],
    wheelGradient: [Color(0xFF303030), Color(0xFF1F1F1F), Color(0xFF101010)],
    wheelLabelColor: Color(0xFFFF0000),
    wheelCenterGradient: [
      Color(0xFFFF0000),
      Color(0xFFCC0000),
      Color(0xFF990000),
    ],
    screenBg: Color(0xFF140505),
    screenBgAlt: Color(0xFF0A0202),
    primary: Color(0xFFCC0000),
    accent: Color(0xFFFF3333),
    darkAccent: Color(0xFF4A0000),
    subtitleColor: Color(0xFFFF6666),
  ),
  'purple': IpodThemeData(
    bodyGradient: [Color(0xFF6A1B9A), Color(0xFF4A148C), Color(0xFF311B92)],
    wheelGradient: [Color(0xFFEDE7F6), Color(0xFFD1C4E9), Color(0xFFB39DDB)],
    wheelLabelColor: Color(0xFF4A148C),
    wheelCenterGradient: [
      Color(0xFFEDE7F6),
      Color(0xFFB39DDB),
      Color(0xFF9575CD),
    ],
    screenBg: Color(0xFF1C0D2B),
    screenBgAlt: Color(0xFF13071F),
    primary: Color(0xFF8E24AA),
    accent: Color(0xFFE040FB),
    darkAccent: Color(0xFF3A0D5C),
    subtitleColor: Color(0xFFD1C4E9),
  ),
};
