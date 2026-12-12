import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';
import '../providers/update_provider.dart';
import '../screens/search_screen.dart';
import '../services/click_service.dart';
import '../services/intent_service.dart';
import 'click_wheel.dart';
import 'menu_list.dart';
import 'now_playing.dart';



enum MenuScreen {
  main,
  music,
  allSongs,
  artists,
  artistSongs,
  albums,
  albumSongs,
  genres,
  genreSongs,
  folders,
  folderSongs,
  search,
  nowPlaying,
  queue,
  favorites,
  playlists,
  playlistSongs,
  settings,
  settingsOptions,
  about,
}

enum _OverlayType {
  none,
  songActions,
  playlistPicker,
  createPlaylist,
  playlistActions,
  renamePlaylist,
  playlistSongActions,
  queueSongActions,
  renameSong,
  confirmDeleteSong,
  confirmDeletePlaylist,
  confirmRemovePlaylistSong,
  confirmReset,
}

class IpodBody extends StatefulWidget {
  const IpodBody({super.key});

  @override
  State<IpodBody> createState() => _IpodBodyState();
}

class _IpodBodyState extends State<IpodBody> {
  MenuScreen _screen = MenuScreen.main;
  int _selectedIndex = 0;
  String? _selectedArtist;
  String? _selectedAlbum;
  String? _selectedGenre;
  String? _selectedFolder;

  bool _showVolumeOverlay = false;
  Timer? _volumeOverlayTimer;

  bool _isScrubbing = false;
  Timer? _scrubModeTimer;

  bool _showSeekOverlay = false;
  String _seekOverlayText = '';
  IconData _seekOverlayIcon = Icons.fast_forward;
  Timer? _seekOverlayTimer;

  final List<MenuScreen> _history = [];
  bool _slidingForward = true;

  // Search state
  final GlobalKey<SearchScreenState> _searchKey = GlobalKey<SearchScreenState>();
  int _searchResultsCount = 0;

  // Settings state
  String? _settingsCategory;

  // Playlist & overlay state
  String? _selectedPlaylist;
  _OverlayType _overlay = _OverlayType.none;
  int _overlaySongId = 0;
  Song? _overlaySong;
  int _overlayItemIndex = 0;
  int _overlayPlaylistIndex = 0;
  String _createPlaylistName = '';
  final TextEditingController _playlistNameController = TextEditingController();
  String? _playlistToEdit;
  String? _playlistToDelete;
  Song? _songToRemove;
  Timer? _overlayTimer;

  final List<String> _mainMenuItems = [
    'Todas as Músicas',
    'Música',
    'Buscar',
    'Tocando Agora',
    'Fila (A Seguir)',
    'Configurações',
    'Desligar',
  ];
  final List<String> _musicMenuItems = [
    'Todas as Músicas',
    'Artistas',
    'Álbuns',
    'Gêneros',
    'Pastas',
    'Favoritos',
    'Playlists',
  ];
  final List<String> _settingsMenuItems = [
    'Tela Inicial',
    'Temporizador',
    'Equalizador',
    'Ordenar',
    'Tema do iPod',
    'Som de Clique',
    'Vibração',
    'Atualizar Biblioteca',
    'Verificar Atualização',
    'Sobre',
    'Redefinir Ajustes',
  ];

  final Map<String, List<String>> _settingsOptions = {
    'startupScreen': startupScreenLabels,
    'sleepTimer': sleepTimerLabels,
    'equalizer': equalizerPresetLabels,
    'sorting': sortFieldLabels,
    'ipodTheme': ['Clássico', 'Grafite', 'Azul Cobalto', 'Rosa Pink', 'U2 Edition', 'Roxo Ametista'],
  };

  bool _showFeedback = false;
  String _feedbackText = '';
  IconData _feedbackIcon = Icons.check_circle_outline;
  Color? _feedbackIconColor;
  Timer? _feedbackTimer;

  PlayerProvider? _playerProvider;
  int? _lastSongId;
  StreamSubscription<ExternalAudioRequest>? _intentSub;

  @override
  void initState() {
    super.initState();
    final provider = context.read<PlayerProvider>();
    _playerProvider = provider;
    provider.addListener(_onPlayerProviderChanged);
    _lastSongId = provider.currentSong?.id;

    // Restore initial screen according to user preference
    switch (provider.startupScreen) {
      case StartupScreen.allSongs:
        _screen = MenuScreen.allSongs;
        _history.add(MenuScreen.main);
        _selectedIndex =
            _getInitialSelectedIndexForScreen(MenuScreen.allSongs, provider);
      case StartupScreen.nowPlaying:
        if (provider.currentSong != null) {
          _screen = MenuScreen.nowPlaying;
          _history.add(MenuScreen.main);
        }
      case StartupScreen.mainMenu:
        _screen = MenuScreen.main;
    }

    _listenExternalAudioIntents();
  }

  void _listenExternalAudioIntents() {
    final intentService = IntentService();
    intentService.getInitialAudio().then((req) {
      if (req != null && mounted) {
        _handleExternalAudio(req);
      }
    });
    _intentSub = intentService.onAudioStream.listen((req) {
      if (mounted) {
        _handleExternalAudio(req);
      }
    });
  }

  Future<void> _handleExternalAudio(ExternalAudioRequest req) async {
    final provider = _playerProvider;
    if (provider == null) return;
    await provider.playExternalUri(req.uri, title: req.title);
    if (!mounted) return;
    if (_screen != MenuScreen.nowPlaying) {
      _navigateTo(MenuScreen.nowPlaying);
    }
  }

  void _onPlayerProviderChanged() {
    if (!mounted) return;
    final provider = _playerProvider;
    if (provider == null) return;

    final currentSong = provider.currentSong;
    if (currentSong != null && currentSong.id != _lastSongId) {
      _lastSongId = currentSong.id;
      
      // Update _selectedIndex if current screen is a song list
      setState(() {
        _selectedIndex = _getInitialSelectedIndexForScreen(_screen, provider);
      });
    }
  }

  int _getInitialSelectedIndexForScreen(MenuScreen screen, PlayerProvider provider) {
    if (screen == MenuScreen.queue) {
      if (provider.currentQueue.isEmpty) return 0;
      return provider.currentIndex.clamp(0, provider.currentQueue.length - 1);
    }

    final current = provider.currentSong;
    if (current == null) return 0;
    
    switch (screen) {
      case MenuScreen.allSongs:
        if (provider.songs.isEmpty) return 0;
        final idx = provider.songs.indexWhere((s) => s.id == current.id);
        return idx >= 0 ? idx : 0;
        
      case MenuScreen.artistSongs:
        if (_selectedArtist != null) {
          final songs = provider.songsByArtist(_selectedArtist!);
          if (songs.isEmpty) return 0;
          final idx = songs.indexWhere((s) => s.id == current.id);
          return idx >= 0 ? idx : 0;
        }
        return 0;
        
      case MenuScreen.albumSongs:
        if (_selectedAlbum != null) {
          final songs = provider.songsByAlbum(_selectedAlbum!);
          if (songs.isEmpty) return 0;
          final idx = songs.indexWhere((s) => s.id == current.id);
          return idx >= 0 ? idx : 0;
        }
        return 0;

      case MenuScreen.genreSongs:
        if (_selectedGenre != null) {
          final songs = provider.songsByGenre(_selectedGenre!);
          if (songs.isEmpty) return 0;
          final idx = songs.indexWhere((s) => s.id == current.id);
          return idx >= 0 ? idx : 0;
        }
        return 0;

      case MenuScreen.folderSongs:
        if (_selectedFolder != null) {
          final songs = provider.songsByFolder(_selectedFolder!);
          if (songs.isEmpty) return 0;
          final idx = songs.indexWhere((s) => s.id == current.id);
          return idx >= 0 ? idx : 0;
        }
        return 0;
        
      case MenuScreen.favorites:
        final songs = provider.favoriteSongs;
        if (songs.isEmpty) return 0;
        final idx = songs.indexWhere((s) => s.id == current.id);
        return idx >= 0 ? idx : 0;
        
      case MenuScreen.playlistSongs:
        if (_selectedPlaylist != null) {
          final songs = provider.getPlaylistSongs(_selectedPlaylist!);
          if (songs.isEmpty) return 0;
          final idx = songs.indexWhere((s) => s.id == current.id);
          return idx >= 0 ? idx : 0;
        }
        return 0;
        
      default:
        return 0;
    }
  }

  void _exitScrubMode() {
    _scrubModeTimer?.cancel();
    _isScrubbing = false;
  }

  void _scheduleScrubModeExit() {
    _scrubModeTimer?.cancel();
    _scrubModeTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _isScrubbing) {
        setState(() => _isScrubbing = false);
      }
    });
  }

  void _navigateTo(MenuScreen screen) {
    _exitScrubMode();
    setState(() {
      _slidingForward = true;
      _history.add(_screen);
      _screen = screen;
      final provider = context.read<PlayerProvider>();
      _selectedIndex = _getInitialSelectedIndexForScreen(screen, provider);
    });
  }

  void _navigateBack() {
    if (_history.isEmpty) return;
    _exitScrubMode();
    setState(() {
      _slidingForward = false;
      _screen = _history.removeLast();
      final provider = context.read<PlayerProvider>();
      _selectedIndex = _getInitialSelectedIndexForScreen(_screen, provider);
    });
  }

  int _getMaxIndex(PlayerProvider provider) {
    switch (_screen) {
      case MenuScreen.main:
        return _mainMenuItems.length - 1;
      case MenuScreen.music:
        return _musicMenuItems.length - 1;
      case MenuScreen.allSongs:
        return provider.songs.length - 1;
      case MenuScreen.artists:
        return provider.artists.length - 1;
      case MenuScreen.artistSongs:
        return (_selectedArtist != null
                    ? provider.songsByArtist(_selectedArtist!)
                    : provider.songs)
                .length -
            1;
      case MenuScreen.albums:
        return provider.albums.length - 1;
      case MenuScreen.albumSongs:
        return (_selectedAlbum != null
                    ? provider.songsByAlbum(_selectedAlbum!)
                    : provider.songs)
                .length -
            1;
      case MenuScreen.genres: {
        final count = provider.genres.length;
        return count == 0 ? 0 : count - 1;
      }
      case MenuScreen.genreSongs: {
        final count = (_selectedGenre != null
                ? provider.songsByGenre(_selectedGenre!)
                : provider.songs)
            .length;
        return count == 0 ? 0 : count - 1;
      }
      case MenuScreen.folders: {
        final count = provider.folderPaths.length;
        return count == 0 ? 0 : count - 1;
      }
      case MenuScreen.folderSongs: {
        final count = (_selectedFolder != null
                ? provider.songsByFolder(_selectedFolder!)
                : provider.songs)
            .length;
        return count == 0 ? 0 : count - 1;
      }
      case MenuScreen.queue: {
        final count = provider.currentQueue.length;
        return count == 0 ? 0 : count - 1;
      }
      case MenuScreen.favorites:
        final count = provider.favoriteSongs.length;
        return count == 0 ? 0 : count - 1;
      case MenuScreen.playlists:
        // Index 0 is '+ Nova Playlist'; 1..N are saved playlists.
        return provider.playlistNames.length;
      case MenuScreen.playlistSongs: {
        final songs = _selectedPlaylist != null
            ? provider.getPlaylistSongs(_selectedPlaylist!)
            : <Song>[];
        return songs.isEmpty ? 0 : songs.length - 1;
      }
      case MenuScreen.settings:
        return _settingsMenuItems.length - 1;
      case MenuScreen.settingsOptions:
        final options = _settingsOptions[_settingsCategory];
        return (options?.length ?? 1) - 1;
      case MenuScreen.search:
        return _searchResultsCount == 0 ? 0 : _searchResultsCount - 1;
      case MenuScreen.about:
      case MenuScreen.nowPlaying:
        return 0;
    }
  }

  @override
  void dispose() {
    _playerProvider?.removeListener(_onPlayerProviderChanged);
    _intentSub?.cancel();
    _volumeOverlayTimer?.cancel();
    _scrubModeTimer?.cancel();
    _seekOverlayTimer?.cancel();
    _feedbackTimer?.cancel();
    _overlayTimer?.cancel();
    _playlistNameController.dispose();
    super.dispose();
  }

  void _showSeekFeedback({required bool isFastForward, Duration? targetPos}) {
    final provider = context.read<PlayerProvider>();
    final pos = targetPos ?? provider.position;
    final m = pos.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = pos.inSeconds.remainder(60).toString().padLeft(2, '0');

    setState(() {
      _showSeekOverlay = true;
      _seekOverlayIcon = isFastForward ? Icons.fast_forward : Icons.fast_rewind;
      _seekOverlayText = targetPos != null
          ? '$m:$s'
          : (isFastForward ? '>> +5s  ($m:$s)' : '<< -5s  ($m:$s)');
    });

    _seekOverlayTimer?.cancel();
    _seekOverlayTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() {
          _showSeekOverlay = false;
        });
      }
    });
  }

  void _showToast(
    String text, {
    IconData icon = Icons.check_circle_outline,
    Color? iconColor,
  }) {
    setState(() {
      _showFeedback = true;
      _feedbackText = text;
      _feedbackIcon = icon;
      _feedbackIconColor = iconColor;
    });
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() {
          _showFeedback = false;
        });
      }
    });
  }

  Song? _getSelectedSong(PlayerProvider provider) {
    List<Song> list;
    switch (_screen) {
      case MenuScreen.allSongs:
        list = provider.songs;
      case MenuScreen.artistSongs:
        list = provider.songsByArtist(_selectedArtist ?? '');
      case MenuScreen.albumSongs:
        list = provider.songsByAlbum(_selectedAlbum ?? '');
      case MenuScreen.genreSongs:
        list = provider.songsByGenre(_selectedGenre ?? '');
      case MenuScreen.folderSongs:
        list = provider.songsByFolder(_selectedFolder ?? '');
      case MenuScreen.queue:
        list = provider.currentQueue;
      case MenuScreen.favorites:
        list = provider.favoriteSongs;
      case MenuScreen.playlistSongs:
        list = _selectedPlaylist != null
            ? provider.getPlaylistSongs(_selectedPlaylist!)
            : const <Song>[];
      case MenuScreen.nowPlaying:
        return provider.currentSong;
      default:
        return null;
    }
    if (_selectedIndex < 0 || _selectedIndex >= list.length) return null;
    return list[_selectedIndex];
  }

  void _onCenterLongPress() {
    final provider = context.read<PlayerProvider>();

    ClickService().playMediumImpact();

    // Long-press on playlist → rename / delete actions
    if (_screen == MenuScreen.playlists) {
      final names = provider.playlistNames;
      final playlistIdx = _selectedIndex - 1;
      if (playlistIdx < 0 || playlistIdx >= names.length) return;
      setState(() {
        _overlay = _OverlayType.playlistActions;
        _playlistToEdit = names[playlistIdx];
        _overlayPlaylistIndex = 0;
      });
      return;
    }

    // Long-press on playlist song → reorder / play next / remove
    if (_screen == MenuScreen.playlistSongs) {
      final songs = _selectedPlaylist != null
          ? provider.getPlaylistSongs(_selectedPlaylist!)
          : <Song>[];
      if (songs.isEmpty || _selectedIndex >= songs.length) return;
      final song = songs[_selectedIndex];
      setState(() {
        _overlay = _OverlayType.playlistSongActions;
        _overlaySong = song;
        _overlaySongId = song.id;
        _overlayItemIndex = _selectedIndex;
        _overlayPlaylistIndex = 0;
      });
      return;
    }

    // Long-press on queue song → reorder / remove from queue
    if (_screen == MenuScreen.queue) {
      final queue = provider.currentQueue;
      if (queue.isEmpty || _selectedIndex >= queue.length) return;
      final song = queue[_selectedIndex];
      setState(() {
        _overlay = _OverlayType.queueSongActions;
        _overlaySong = song;
        _overlaySongId = song.id;
        _overlayItemIndex = _selectedIndex;
        _overlayPlaylistIndex = 0;
      });
      return;
    }

    final song = _getSelectedSong(provider);
    if (song == null) return;

    // Show song actions overlay
    setState(() {
      _overlay = _OverlayType.songActions;
      _overlaySong = song;
      _overlaySongId = song.id;
      _overlayPlaylistIndex = 0;
    });
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _overlay = _OverlayType.none);
    });
  }

  void _onScroll(double delta) {
    final provider = context.read<PlayerProvider>();

    if (_overlay != _OverlayType.none) {
      _scrollOverlay(delta);
      return;
    }

    if (_screen == MenuScreen.nowPlaying) {
      if (_isScrubbing) {
        final duration = provider.duration;
        if (duration > Duration.zero) {
          final stepSeconds = (delta * 3).round();
          var target = provider.position + Duration(seconds: stepSeconds);
          if (target < Duration.zero) target = Duration.zero;
          if (target > duration) target = duration;
          provider.seekTo(target);
          _showSeekFeedback(isFastForward: delta >= 0, targetPos: target);
          _scheduleScrubModeExit();
        }
        return;
      }

      final newVolume = (provider.volume + (delta * 0.05)).clamp(0.0, 1.0);
      provider.setVolume(newVolume);

      setState(() {
        _showVolumeOverlay = true;
      });
      _volumeOverlayTimer?.cancel();
      _volumeOverlayTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) {
          setState(() {
            _showVolumeOverlay = false;
          });
        }
      });
      return;
    }

    final max = _getMaxIndex(provider);
    if (max < 0) return;
    setState(() {
      _selectedIndex = (_selectedIndex + delta.round()).clamp(0, max);
    });
  }

  void _onCenterPress() {
    final provider = context.read<PlayerProvider>();

    // Handle overlay selections
    if (_overlay == _OverlayType.songActions) {
      _selectSongAction(_overlayPlaylistIndex, provider);
      return;
    }
    if (_overlay == _OverlayType.playlistPicker) {
      _selectPlaylistForSong(_overlayPlaylistIndex, provider);
      return;
    }
    if (_overlay == _OverlayType.createPlaylist) {
      _confirmCreatePlaylist(provider);
      return;
    }
    if (_overlay == _OverlayType.playlistActions) {
      _selectPlaylistAction(_overlayPlaylistIndex, provider);
      return;
    }
    if (_overlay == _OverlayType.renamePlaylist) {
      _confirmRenamePlaylist(provider);
      return;
    }
    if (_overlay == _OverlayType.playlistSongActions) {
      _selectPlaylistSongAction(_overlayPlaylistIndex, provider);
      return;
    }
    if (_overlay == _OverlayType.queueSongActions) {
      _selectQueueSongAction(_overlayPlaylistIndex, provider);
      return;
    }
    if (_overlay == _OverlayType.renameSong) {
      _confirmRenameSong(provider);
      return;
    }
    if (_overlay == _OverlayType.confirmDeleteSong) {
      if (_overlayPlaylistIndex == 1) {
        _confirmDeleteSong(provider);
      } else {
        _dismissOverlay();
      }
      return;
    }
    if (_overlay == _OverlayType.confirmDeletePlaylist) {
      if (_overlayPlaylistIndex == 1 && _playlistToDelete != null) {
        provider.deletePlaylist(_playlistToDelete!);
        final remaining = provider.playlistNames.length;
        setState(() {
          _selectedIndex = _selectedIndex.clamp(0, remaining);
        });
      }
      _dismissOverlay();
      return;
    }
    if (_overlay == _OverlayType.confirmRemovePlaylistSong) {
      if (_overlayPlaylistIndex == 1 &&
          _songToRemove != null &&
          _selectedPlaylist != null) {
        provider.removeSongFromPlaylist(_selectedPlaylist!, _songToRemove!.id);
        final remaining = provider.getPlaylistSongs(_selectedPlaylist!).length;
        setState(() {
          _selectedIndex = remaining == 0
              ? 0
              : _selectedIndex.clamp(0, remaining - 1);
        });
      }
      _dismissOverlay();
      return;
    }
    if (_overlay == _OverlayType.confirmReset) {
      if (_overlayPlaylistIndex == 1) {
        provider.resetSettings();
        _dismissOverlay();
        _navigateBack();
      } else {
        _dismissOverlay();
      }
      return;
    }

    switch (_screen) {
      case MenuScreen.main:
        _selectMainMenuItem(_selectedIndex, provider);
      case MenuScreen.music:
        _selectMusicMenuItem(_selectedIndex);
      case MenuScreen.allSongs:
        if (provider.songs.isEmpty ||
            _selectedIndex < 0 ||
            _selectedIndex >= provider.songs.length) {
          break;
        }
        if (provider.currentSong?.id == provider.songs[_selectedIndex].id &&
            provider.isPlaying) {
          break;
        }
        provider.playSong(_selectedIndex);
      case MenuScreen.artists:
        if (provider.artists.isEmpty) break;
        _selectedArtist = provider.artists[_selectedIndex];
        _navigateTo(MenuScreen.artistSongs);
      case MenuScreen.artistSongs:
        _playSelectedSong(provider.songsByArtist(_selectedArtist!), provider);
      case MenuScreen.albums:
        if (provider.albums.isEmpty) break;
        _selectedAlbum = provider.albums[_selectedIndex];
        _navigateTo(MenuScreen.albumSongs);
      case MenuScreen.albumSongs:
        _playSelectedSong(provider.songsByAlbum(_selectedAlbum!), provider);
      case MenuScreen.genres:
        if (provider.genres.isEmpty) break;
        _selectedGenre = provider.genres[_selectedIndex];
        _navigateTo(MenuScreen.genreSongs);
      case MenuScreen.genreSongs:
        _playSelectedSong(provider.songsByGenre(_selectedGenre ?? ''), provider);
      case MenuScreen.folders:
        if (provider.folderPaths.isEmpty) break;
        _selectedFolder = provider.folderPaths[_selectedIndex];
        _navigateTo(MenuScreen.folderSongs);
      case MenuScreen.folderSongs:
        _playSelectedSong(
          provider.songsByFolder(_selectedFolder ?? ''),
          provider,
        );
      case MenuScreen.queue:
        if (provider.currentQueue.isEmpty ||
            _selectedIndex < 0 ||
            _selectedIndex >= provider.currentQueue.length) {
          break;
        }
        provider.playQueueItem(_selectedIndex);
        _navigateTo(MenuScreen.nowPlaying);
      case MenuScreen.favorites:
        _playSelectedSong(provider.favoriteSongs, provider);
      case MenuScreen.playlists:
        if (_selectedIndex == 0) {
          _overlayTimer?.cancel();
          _playlistNameController.clear();
          setState(() {
            _overlay = _OverlayType.createPlaylist;
            _overlaySongId = 0;
            _overlaySong = null;
            _createPlaylistName = '';
          });
          break;
        }
        final names = provider.playlistNames;
        final playlistIdx = _selectedIndex - 1;
        if (playlistIdx < 0 || playlistIdx >= names.length) break;
        _selectedPlaylist = names[playlistIdx];
        _navigateTo(MenuScreen.playlistSongs);
      case MenuScreen.playlistSongs: {
        if (_selectedPlaylist == null) break;
        final songs = provider.getPlaylistSongs(_selectedPlaylist!);
        _playSelectedSong(songs, provider);
        break;
      }
      case MenuScreen.settings:
        _selectSettingsMenuItem(_selectedIndex, provider);
      case MenuScreen.settingsOptions:
        _selectSettingsOption(_selectedIndex, provider);
      case MenuScreen.search:
        _searchKey.currentState?.selectCurrent();
      case MenuScreen.about:
        break;
      case MenuScreen.nowPlaying:
        if (provider.currentSong != null) {
          setState(() => _isScrubbing = !_isScrubbing);
          if (_isScrubbing) {
            _scheduleScrubModeExit();
          } else {
            _scrubModeTimer?.cancel();
          }
        }
        break;
    }
  }

  void _playSelectedSong(List<Song> songs, PlayerProvider provider) {
    if (songs.isEmpty || _selectedIndex < 0 || _selectedIndex >= songs.length) {
      return;
    }
    provider.playSong(_selectedIndex, queue: songs);
    _navigateTo(MenuScreen.nowPlaying);
  }

  void _selectMainMenuItem(int index, PlayerProvider provider) {
    switch (index) {
      case 0:
        _navigateTo(MenuScreen.allSongs);
      case 1:
        _navigateTo(MenuScreen.music);
      case 2:
        _searchResultsCount = 0;
        _navigateTo(MenuScreen.search);
      case 3:
        if (provider.currentSong != null) {
          _navigateTo(MenuScreen.nowPlaying);
        }
      case 4:
        _navigateTo(MenuScreen.queue);
      case 5:
        _navigateTo(MenuScreen.settings);
      case 6:
        provider.shutdown();
    }
  }

  void _selectMusicMenuItem(int index) {
    switch (index) {
      case 0:
        _navigateTo(MenuScreen.allSongs);
      case 1:
        _navigateTo(MenuScreen.artists);
      case 2:
        _navigateTo(MenuScreen.albums);
      case 3:
        _navigateTo(MenuScreen.genres);
      case 4:
        _navigateTo(MenuScreen.folders);
      case 5:
        _navigateTo(MenuScreen.favorites);
      case 6:
        _navigateTo(MenuScreen.playlists);
    }
  }

  static const _themeKeys = ['classic', 'charcoal', 'cobalt', 'rose', 'u2', 'purple'];

  void _selectSettingsMenuItem(int index, PlayerProvider provider) {
    switch (index) {
      case 0: // Startup Screen
        _settingsCategory = 'startupScreen';
        _navigateTo(MenuScreen.settingsOptions);
      case 1: // Sleep Timer
        _settingsCategory = 'sleepTimer';
        _navigateTo(MenuScreen.settingsOptions);
      case 2: // Equalizer
        _settingsCategory = 'equalizer';
        _navigateTo(MenuScreen.settingsOptions);
      case 3: // Sorting
        _settingsCategory = 'sorting';
        _navigateTo(MenuScreen.settingsOptions);
      case 4: // Theme
        _settingsCategory = 'ipodTheme';
        _navigateTo(MenuScreen.settingsOptions);
      case 5: // Click Sound toggle
        final next = !provider.clickSoundEnabled;
        provider.setClickSoundEnabled(next);
        _showToast(
          next ? 'Som de clique: Ligado' : 'Som de clique: Desligado',
          icon: next ? Icons.volume_up : Icons.volume_off,
        );
      case 6: // Haptic Vibration toggle
        final next = !provider.hapticEnabled;
        provider.setHapticEnabled(next);
        _showToast(
          next ? 'Vibração: Ligada' : 'Vibração: Desligada',
          icon: Icons.vibration,
        );
      case 7: // Rescan Library
        provider.rescanLibrary();
        _navigateBack();
      case 8: // Check for Update
        _checkForUpdateManually();
      case 9: // About
        _navigateTo(MenuScreen.about);
      case 10: // Reset Settings
        setState(() {
          _overlay = _OverlayType.confirmReset;
          _overlayPlaylistIndex = 0; // Default to 'Cancelar'
        });
    }
  }

  Future<void> _checkForUpdateManually() async {
    UpdateProvider? updater;
    try {
      updater = context.read<UpdateProvider>();
    } catch (_) {
      return;
    }
    _showToast('Verificando atualização...', icon: Icons.sync);
    await updater.checkForUpdate(silent: false);
    if (!mounted) return;
    if (updater.availableUpdate != null) {
      _showToast(
        'Nova versão ${updater.availableUpdate!.version}!',
        icon: Icons.system_update_alt,
      );
    } else if (updater.status == UpdateStatus.error) {
      _showToast(
        updater.errorMessage ?? 'Sem conexão',
        icon: Icons.wifi_off,
      );
    } else {
      _showToast(
        'Já está atualizado (${updater.currentVersion})',
        icon: Icons.check_circle_outline,
      );
    }
  }

  void _selectSettingsOption(int index, PlayerProvider provider) {
    switch (_settingsCategory) {
      case 'startupScreen':
        provider.setStartupScreen(StartupScreen.values[index]);
      case 'sleepTimer':
        provider.setSleepTimer(SleepTimerDuration.values[index]);
      case 'equalizer':
        provider.setEqualizerPreset(EqualizerPreset.values[index]);
      case 'sorting':
        provider.setSortField(SongSortField.values[index]);
      case 'ipodTheme':
        provider.setIpodTheme(_themeKeys[index]);
    }
    _navigateBack();
  }

  void _dismissOverlay() {
    _overlayTimer?.cancel();
    setState(() {
      _overlay = _OverlayType.none;
      _createPlaylistName = '';
      _playlistNameController.clear();
      _playlistToEdit = null;
      _playlistToDelete = null;
      _songToRemove = null;
      _overlaySong = null;
    });
  }

  void _onMenu() {
    if (_overlay != _OverlayType.none) {
      // Go back one overlay level
      if (_overlay == _OverlayType.playlistPicker) {
        setState(() {
          _overlay = _OverlayType.songActions;
          _overlayPlaylistIndex = 0;
        });
        _overlayTimer?.cancel();
        _overlayTimer = Timer(const Duration(seconds: 10), () {
          if (mounted) setState(() => _overlay = _OverlayType.none);
        });
        return;
      }
      if (_overlay == _OverlayType.createPlaylist && _overlaySongId != 0) {
        setState(() {
          _overlay = _OverlayType.playlistPicker;
          _overlayPlaylistIndex = 0;
        });
        return;
      }
      if (_overlay == _OverlayType.renamePlaylist) {
        setState(() {
          _overlay = _OverlayType.playlistActions;
          _overlayPlaylistIndex = 0;
        });
        return;
      }
      if (_overlay == _OverlayType.renameSong) {
        setState(() {
          _overlay = _OverlayType.songActions;
          _overlayPlaylistIndex = 0;
        });
        return;
      }
      _dismissOverlay();
      return;
    }
    if (_history.isNotEmpty) {
      _navigateBack();
    }
  }

  // ─── Song, Playlist & Queue Actions ───

  List<String> _songActionLabels(PlayerProvider provider) => [
        provider.isFavorite(_overlaySongId) ? 'Desfavoritar' : 'Favoritar',
        'Tocar a Seguir',
        'Adicionar à Fila',
        'Adicionar à Playlist...',
        if ((_overlaySong?.id ?? -1) >= 0) ...[
          'Renomear Música',
          'Excluir do Aparelho',
        ],
      ];

  static const _playlistActions = ['Renomear', 'Excluir'];

  static const _playlistSongActions = [
    'Mover para Cima',
    'Mover para Baixo',
    'Tocar a Seguir',
    'Remover da Playlist',
  ];

  static const _queueSongActions = [
    'Mover para Cima',
    'Mover para Baixo',
    'Remover da Fila',
  ];

  void _selectSongAction(int index, PlayerProvider provider) {
    switch (index) {
      case 0: // Favoritar / Desfavoritar
        provider.toggleFavorite(_overlaySongId);
        final isFav = provider.isFavorite(_overlaySongId);
        _showToast(
          isFav ? 'Adicionado aos Favoritos' : 'Removido dos Favoritos',
          icon: isFav ? Icons.favorite : Icons.favorite_border,
          iconColor: Colors.redAccent,
        );
        _dismissOverlay();
      case 1: // Tocar a Seguir
        if (_overlaySong != null) {
          provider.playNext(_overlaySong!);
          _showToast('Tocará a seguir', icon: Icons.queue_play_next);
        }
        _dismissOverlay();
      case 2: // Adicionar à Fila
        if (_overlaySong != null) {
          provider.addToQueue(_overlaySong!);
          _showToast('Adicionado à fila', icon: Icons.playlist_add);
        }
        _dismissOverlay();
      case 3: // Adicionar à Playlist
        _overlayTimer?.cancel();
        setState(() {
          _overlay = _OverlayType.playlistPicker;
          _overlayPlaylistIndex = 0;
        });
      case 4: // Renomear Música
        if (_overlaySong == null || _overlaySong!.id < 0) return;
        _overlayTimer?.cancel();
        _playlistNameController.text = _overlaySong!.title;
        setState(() {
          _createPlaylistName = _overlaySong!.title;
          _overlay = _OverlayType.renameSong;
        });
      case 5: // Excluir do Aparelho
        if (_overlaySong == null || _overlaySong!.id < 0) return;
        _overlayTimer?.cancel();
        setState(() {
          _overlay = _OverlayType.confirmDeleteSong;
          _overlayPlaylistIndex = 0;
        });
    }
  }

  Future<void> _confirmRenameSong(PlayerProvider provider) async {
    final song = _overlaySong;
    final newName = _createPlaylistName.trim();
    if (song == null || newName.isEmpty) return;
    _dismissOverlay();
    final ok = await provider.renameSongOnDevice(song, newName);
    if (!mounted) return;
    _showToast(
      ok ? 'Música renomeada' : 'Não foi possível renomear',
      icon: ok ? Icons.edit : Icons.error_outline,
    );
  }

  Future<void> _confirmDeleteSong(PlayerProvider provider) async {
    final song = _overlaySong;
    if (song == null) {
      _dismissOverlay();
      return;
    }
    _dismissOverlay();
    final ok = await provider.deleteSongFromDevice(song);
    if (!mounted) return;
    if (ok) {
      final maxIdx = _getMaxIndex(provider);
      setState(() {
        _selectedIndex = maxIdx <= 0 ? 0 : _selectedIndex.clamp(0, maxIdx);
      });
      if (_screen == MenuScreen.nowPlaying && provider.currentSong == null) {
        _navigateBack();
      }
      _showToast('Música excluída', icon: Icons.delete_outline);
    } else {
      _showToast('Exclusão cancelada', icon: Icons.info_outline);
    }
  }

  void _selectPlaylistForSong(int index, PlayerProvider provider) {
    final names = provider.playlistNames;
    if (index < names.length) {
      provider.addSongToPlaylist(names[index], _overlaySongId);
      _showToast('Adicionado à "${names[index]}"', icon: Icons.playlist_add_check);
      _dismissOverlay();
    } else {
      // "Criar Nova..." option
      _overlayTimer?.cancel();
      _playlistNameController.clear();
      setState(() {
        _overlay = _OverlayType.createPlaylist;
        _createPlaylistName = '';
      });
    }
  }

  void _confirmCreatePlaylist(PlayerProvider provider) {
    final name = _createPlaylistName.trim();
    if (name.isEmpty) return;
    if (provider.playlistNames.contains(name)) {
      _showToast('Playlist já existe', icon: Icons.info_outline);
      return;
    }
    provider.createPlaylist(name);
    if (_overlaySongId != 0) {
      provider.addSongToPlaylist(name, _overlaySongId);
    }
    _showToast(
      _overlaySongId != 0 ? 'Adicionado à "$name"' : 'Playlist "$name" criada',
      icon: Icons.playlist_add_check,
    );
    _dismissOverlay();
  }

  void _selectPlaylistAction(int index, PlayerProvider provider) {
    switch (index) {
      case 0: // Renomear
        _overlayTimer?.cancel();
        final currentName = _playlistToEdit ?? '';
        _playlistNameController.text = currentName;
        setState(() {
          _createPlaylistName = currentName;
          _overlay = _OverlayType.renamePlaylist;
        });
      case 1: // Excluir
        setState(() {
          _playlistToDelete = _playlistToEdit;
          _overlay = _OverlayType.confirmDeletePlaylist;
          _overlayPlaylistIndex = 0;
        });
    }
  }

  void _confirmRenamePlaylist(PlayerProvider provider) {
    final newName = _createPlaylistName.trim();
    final oldName = _playlistToEdit;
    if (oldName == null || newName.isEmpty) return;
    if (newName != oldName && provider.playlistNames.contains(newName)) {
      _showToast('Playlist já existe', icon: Icons.info_outline);
      return;
    }
    provider.renamePlaylist(oldName, newName);
    if (_selectedPlaylist == oldName) {
      _selectedPlaylist = newName;
    }
    _showToast('Playlist renomeada', icon: Icons.edit);
    _dismissOverlay();
  }

  void _selectPlaylistSongAction(int index, PlayerProvider provider) {
    final playlist = _selectedPlaylist;
    if (playlist == null) {
      _dismissOverlay();
      return;
    }
    switch (index) {
      case 0: // Mover para Cima
        if (_overlayItemIndex > 0) {
          provider.moveSongInPlaylist(
            playlist,
            _overlayItemIndex,
            _overlayItemIndex - 1,
          );
          setState(() => _selectedIndex = _overlayItemIndex - 1);
          _showToast('Movida para cima', icon: Icons.arrow_upward);
        }
        _dismissOverlay();
      case 1: // Mover para Baixo
        final count = provider.getPlaylistSongs(playlist).length;
        if (_overlayItemIndex < count - 1) {
          provider.moveSongInPlaylist(
            playlist,
            _overlayItemIndex,
            _overlayItemIndex + 1,
          );
          setState(() => _selectedIndex = _overlayItemIndex + 1);
          _showToast('Movida para baixo', icon: Icons.arrow_downward);
        }
        _dismissOverlay();
      case 2: // Tocar a Seguir
        if (_overlaySong != null) {
          provider.playNext(_overlaySong!);
          _showToast('Tocará a seguir', icon: Icons.queue_play_next);
        }
        _dismissOverlay();
      case 3: // Remover da Playlist
        setState(() {
          _songToRemove = _overlaySong;
          _overlay = _OverlayType.confirmRemovePlaylistSong;
          _overlayPlaylistIndex = 0;
        });
    }
  }

  void _selectQueueSongAction(int index, PlayerProvider provider) {
    switch (index) {
      case 0: // Mover para Cima
        if (_overlayItemIndex > 0) {
          provider.moveQueueItem(_overlayItemIndex, _overlayItemIndex - 1);
          setState(() => _selectedIndex = _overlayItemIndex - 1);
          _showToast('Movida para cima', icon: Icons.arrow_upward);
        }
        _dismissOverlay();
      case 1: // Mover para Baixo
        final count = provider.currentQueue.length;
        if (_overlayItemIndex < count - 1) {
          provider.moveQueueItem(_overlayItemIndex, _overlayItemIndex + 1);
          setState(() => _selectedIndex = _overlayItemIndex + 1);
          _showToast('Movida para baixo', icon: Icons.arrow_downward);
        }
        _dismissOverlay();
      case 2: // Remover da Fila
        provider.removeFromQueue(_overlayItemIndex);
        final remaining = provider.currentQueue.length;
        setState(() {
          _selectedIndex = remaining == 0
              ? 0
              : _selectedIndex.clamp(0, remaining - 1);
        });
        _showToast('Removida da fila', icon: Icons.remove_circle_outline);
        _dismissOverlay();
    }
  }

  void _scrollOverlay(double delta) {
    final provider = context.read<PlayerProvider>();
    int max;
    switch (_overlay) {
      case _OverlayType.songActions:
        max = _songActionLabels(provider).length - 1;
      case _OverlayType.playlistPicker:
        max = provider.playlistNames.length; // +1 for "Criar Nova"
      case _OverlayType.playlistActions:
        max = _playlistActions.length - 1;
      case _OverlayType.playlistSongActions:
        max = _playlistSongActions.length - 1;
      case _OverlayType.queueSongActions:
        max = _queueSongActions.length - 1;
      case _OverlayType.confirmDeleteSong:
      case _OverlayType.confirmDeletePlaylist:
      case _OverlayType.confirmRemovePlaylistSong:
      case _OverlayType.confirmReset:
        max = 1;
      case _OverlayType.createPlaylist:
      case _OverlayType.renamePlaylist:
      case _OverlayType.renameSong:
      case _OverlayType.none:
        return;
    }
    setState(() {
      _overlayPlaylistIndex =
          (_overlayPlaylistIndex + delta.round()).clamp(0, max);
    });
  }

  void _openNowPlaying() {
    final provider = context.read<PlayerProvider>();
    if (provider.currentSong != null) {
      _navigateTo(MenuScreen.nowPlaying);
    }
  }

  int _selectedOptionIndex(PlayerProvider provider) {
    switch (_settingsCategory) {
      case 'startupScreen':
        return StartupScreen.values.indexOf(provider.startupScreen);
      case 'sleepTimer':
        return SleepTimerDuration.values.indexOf(provider.sleepTimer);
      case 'equalizer':
        return EqualizerPreset.values.indexOf(provider.equalizerPreset);
      case 'sorting':
        return SongSortField.values.indexOf(provider.sortField);
      case 'ipodTheme':
        return _themeKeys.indexOf(provider.ipodTheme);
      default:
        return 0;
    }
  }

  Widget _buildScreenContent(PlayerProvider provider) {
    switch (_screen) {
      case MenuScreen.main:
        return MenuList(
          key: const ValueKey('main'),
          title: 'JALPlay',
          items: _mainMenuItems,
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          onMiniPlayerTap: _openNowPlaying,
        );

      case MenuScreen.music:
        return MenuList(
          key: const ValueKey('music'),
          title: 'Música',
          items: _musicMenuItems,
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          onMiniPlayerTap: _openNowPlaying,
        );

      case MenuScreen.allSongs:
        return MenuList(
          key: const ValueKey('allSongs'),
          title: 'Todas as Músicas',
          items: provider.songs.map((s) => s.title).toList(),
          subtitles: provider.songs.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              i < provider.songs.length &&
              provider.currentSong?.id == provider.songs[i].id &&
              provider.isPlaying,
          onMiniPlayerTap: _openNowPlaying,
        );

      case MenuScreen.artists:
        return MenuList(
          key: const ValueKey('artists'),
          title: 'Artistas',
          items: provider.artists,
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
        );

      case MenuScreen.artistSongs:
        final songs = provider.songsByArtist(_selectedArtist ?? '');
        return MenuList(
          key: ValueKey('artistSongs_$_selectedArtist'),
          title: _selectedArtist ?? 'Músicas',
          items: songs.map((s) => s.title).toList(),
          subtitles: songs.map((s) => s.album).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              i < songs.length &&
              provider.currentSong?.id == songs[i].id &&
              provider.isPlaying,
        );

      case MenuScreen.favorites:
        final songs = provider.favoriteSongs;
        return MenuList(
          key: const ValueKey('favorites'),
          title: 'Favoritos',
          items: songs.isEmpty
              ? ['Nenhum favorito ainda']
              : songs.map((s) => s.title).toList(),
          subtitles: songs.isEmpty
              ? null
              : songs.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            if (songs.isEmpty) return;
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              songs.isNotEmpty &&
              i < songs.length &&
              provider.currentSong?.id == songs[i].id &&
              provider.isPlaying,
        );

      case MenuScreen.playlists: {
        final names = provider.playlistNames;
        return MenuList(
          key: const ValueKey('playlists'),
          title: 'Playlists',
          items: ['+ Nova Playlist', ...names],
          subtitles: [
            '',
            ...names.map((n) {
              final count = provider.getPlaylistSongs(n).length;
              return count == 1 ? '1 música' : '$count músicas';
            }),
          ],
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
        );
      }

      case MenuScreen.playlistSongs: {
        final songs = _selectedPlaylist != null
            ? provider.getPlaylistSongs(_selectedPlaylist!)
            : <Song>[];
        return MenuList(
          key: ValueKey('playlistSongs_$_selectedPlaylist'),
          title: _selectedPlaylist ?? 'Playlist',
          items: songs.isEmpty
              ? ['Nenhuma música na playlist']
              : songs.map((s) => s.title).toList(),
          subtitles: songs.isEmpty
              ? null
              : songs.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            if (songs.isEmpty) return;
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              songs.isNotEmpty &&
              i < songs.length &&
              provider.currentSong?.id == songs[i].id &&
              provider.isPlaying,
        );
      }

      case MenuScreen.albums:
        return MenuList(
          key: const ValueKey('albums'),
          title: 'Álbuns',
          items: provider.albums,
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
        );

      case MenuScreen.albumSongs:
        final songs = provider.songsByAlbum(_selectedAlbum ?? '');
        return MenuList(
          key: ValueKey('albumSongs_$_selectedAlbum'),
          title: _selectedAlbum ?? 'Músicas',
          items: songs.map((s) => s.title).toList(),
          subtitles: songs.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              i < songs.length &&
              provider.currentSong?.id == songs[i].id &&
              provider.isPlaying,
        );

      case MenuScreen.genres: {
        final genres = provider.genres;
        return MenuList(
          key: const ValueKey('genres'),
          title: 'Gêneros',
          items: genres.isEmpty ? ['Nenhum gênero'] : genres,
          subtitles: genres.isEmpty
              ? null
              : genres.map((g) {
                  final count = provider.songsByGenre(g).length;
                  return count == 1 ? '1 música' : '$count músicas';
                }).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            if (genres.isEmpty) return;
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
        );
      }

      case MenuScreen.genreSongs: {
        final songs = provider.songsByGenre(_selectedGenre ?? '');
        return MenuList(
          key: ValueKey('genreSongs_$_selectedGenre'),
          title: _selectedGenre ?? 'Gênero',
          items: songs.map((s) => s.title).toList(),
          subtitles: songs.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              i < songs.length &&
              provider.currentSong?.id == songs[i].id &&
              provider.isPlaying,
        );
      }

      case MenuScreen.folders: {
        final folders = provider.folderPaths;
        return MenuList(
          key: const ValueKey('folders'),
          title: 'Pastas',
          items: folders.isEmpty
              ? ['Nenhuma pasta']
              : folders.map(provider.folderDisplayName).toList(),
          subtitles: folders.isEmpty
              ? null
              : folders.map((f) {
                  final count = provider.songsByFolder(f).length;
                  return count == 1 ? '1 música' : '$count músicas';
                }).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            if (folders.isEmpty) return;
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
        );
      }

      case MenuScreen.folderSongs: {
        final songs = provider.songsByFolder(_selectedFolder ?? '');
        return MenuList(
          key: ValueKey('folderSongs_$_selectedFolder'),
          title: _selectedFolder != null
              ? provider.folderDisplayName(_selectedFolder!)
              : 'Pasta',
          items: songs.map((s) => s.title).toList(),
          subtitles: songs.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              i < songs.length &&
              provider.currentSong?.id == songs[i].id &&
              provider.isPlaying,
        );
      }

      case MenuScreen.queue: {
        final queue = provider.currentQueue;
        return MenuList(
          key: const ValueKey('queue'),
          title: 'Fila (A Seguir)',
          items: queue.isEmpty
              ? ['Fila vazia']
              : queue.map((s) => s.title).toList(),
          subtitles: queue.isEmpty
              ? null
              : queue.map((s) => s.artist).toList(),
          selectedIndex: _selectedIndex,
          onSelect: (i) {
            if (queue.isEmpty) return;
            setState(() => _selectedIndex = i);
            _onCenterPress();
          },
          isPlaying: (i) =>
              queue.isNotEmpty &&
              i == provider.currentIndex &&
              provider.isPlaying,
        );
      }

      case MenuScreen.search:
        return SearchScreen(
          key: _searchKey,
          selectedIndex: _selectedIndex,
          onResultsCountChanged: (count) =>
              setState(() => _searchResultsCount = count),
          onSelectedIndexChanged: (i) => setState(() => _selectedIndex = i),
          onSongSelected: (globalIndex) {
            provider.playSong(globalIndex);
            _navigateTo(MenuScreen.nowPlaying);
          },
        );

      case MenuScreen.nowPlaying:
        return NowPlayingScreen(
          key: const ValueKey('nowPlaying'),
          isScrubbing: _isScrubbing,
        );

      case MenuScreen.settings:
        return _buildSettingsMenu();

      case MenuScreen.settingsOptions:
        return _buildSettingsOptions(provider);

      case MenuScreen.about:
        return _buildAboutScreen(
            ipodThemes[provider.ipodTheme] ?? ipodThemes['classic']!);
    }
  }

  Widget _buildSettingsMenu() {
    final provider = context.read<PlayerProvider>();
    final items = List<String>.from(_settingsMenuItems);

    // Show startup screen preference
    final startupIdx = StartupScreen.values.indexOf(provider.startupScreen);
    items[0] =
        'Tela Inicial (${startupScreenLabels[startupIdx >= 0 ? startupIdx : 0]})';

    // Show sleep timer status
    if (provider.isSleepTimerActive) {
      final mins = switch (provider.sleepTimer) {
        SleepTimerDuration.fifteen => 15,
        SleepTimerDuration.thirty => 30,
        SleepTimerDuration.sixty => 60,
        _ => 0,
      };
      items[1] = 'Temporizador ($mins min)';
    }

    // Show current equalizer preset
    final eqIdx = EqualizerPreset.values.indexOf(provider.equalizerPreset);
    items[2] = 'Equalizador (${equalizerPresetLabels[eqIdx >= 0 ? eqIdx : 0]})';

    // Show current sort
    items[3] = 'Ordenar (${sortFieldLabels[SongSortField.values.indexOf(provider.sortField)]})';

    // Show current theme
    final themeLabels = _settingsOptions['ipodTheme']!;
    final themeIdx = _themeKeys.indexOf(provider.ipodTheme);
    items[4] = 'Tema do iPod (${themeLabels[themeIdx >= 0 ? themeIdx : 0]})';

    // Show click sound & vibration toggles
    items[5] = 'Som de Clique (${provider.clickSoundEnabled ? 'Ligado' : 'Desligado'})';
    items[6] = 'Vibração (${provider.hapticEnabled ? 'Ligada' : 'Desligada'})';

    return MenuList(
      key: const ValueKey('settings'),
      title: 'Configurações',
      items: items,
      selectedIndex: _selectedIndex,
      onSelect: (i) {
        setState(() => _selectedIndex = i);
        _onCenterPress();
      },
      onMiniPlayerTap: _openNowPlaying,
    );
  }

  Widget _buildSettingsOptions(PlayerProvider provider) {
    const categoryTitles = {
      'startupScreen': 'Tela Inicial',
      'sleepTimer': 'Temporizador',
      'equalizer': 'Equalizador',
      'sorting': 'Ordenar',
      'ipodTheme': 'Tema do iPod',
    };
    final options = _settingsOptions[_settingsCategory] ?? [];
    final selected = _selectedOptionIndex(provider);

    return MenuList(
      key: ValueKey('settings_$_settingsCategory'),
      title: categoryTitles[_settingsCategory] ?? '',
      items: options,
      selectedIndex: _selectedIndex,
      onSelect: (i) {
        setState(() => _selectedIndex = i);
        _onCenterPress();
      },
      subtitles: options.asMap().entries.map((e) {
        return e.key == selected ? '✓' : '';
      }).toList(),
    );
  }

  Widget _buildAboutScreen(IpodThemeData theme) {
    return Column(
      children: [
        Container(
          height: 20,
          color: theme.primary,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: const Row(
            children: [
              Text(
                'Sobre',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'JALPlay',
                    style: TextStyle(
                      color: theme.primary,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                      letterSpacing: 4,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'v1.2.0',
                    style: TextStyle(
                      color: theme.subtitleColor,
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Reprodutor MP3 estilo iPod\npara Android',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: theme.accent,
                      fontSize: 9,
                      fontFamily: 'monospace',
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '☕ Pague um café (PIX):',
                    style: TextStyle(
                      color: theme.accent,
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 2),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: theme.darkAccent,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: theme.primary, width: 0.8),
                    ),
                    child: const SelectableText(
                      '7b16efd5-bf9d-438c-b48c-e30419704613',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 8,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Feito com Flutter & just_audio',
                    style: TextStyle(
                      color: theme.subtitleColor,
                      fontSize: 8,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<PlayerProvider>(
      builder: (context, provider, _) {
        final theme = ipodThemes[provider.ipodTheme] ?? ipodThemes['classic']!;
        return Center(
          child: AspectRatio(
            aspectRatio: 0.52,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: theme.bodyGradient,
                ),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                    spreadRadius: 2,
                  ),
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.8),
                    blurRadius: 10,
                    offset: const Offset(-3, -3),
                  ),
                ],
              ),
              child: Column(
                children: [
                  const SizedBox(height: 16),

                  // ─── Logo bar ───
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFF888888),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          'JALPlay',
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 10,
                            letterSpacing: 2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFF888888),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // ─── LCD Screen ───
                  Expanded(
                    flex: 5,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Container(
                        decoration: BoxDecoration(
                          color: theme.screenBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: const Color(0xFF888888),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.6),
                              blurRadius: 2,
                              spreadRadius: 2,
                              blurStyle: BlurStyle.solid,
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Stack(
                            children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 250),
                                transitionBuilder: (child, animation) {
                                  final isNew =
                                      child.key == ValueKey(_screen.name);
                                  final beginOffset = isNew
                                      ? Offset(_slidingForward ? 1.0 : -1.0, 0)
                                      : Offset(_slidingForward ? -1.0 : 1.0, 0);
                                  return SlideTransition(
                                    position: Tween<Offset>(
                                      begin: beginOffset,
                                      end: Offset.zero,
                                    ).animate(
                                      CurvedAnimation(
                                        parent: animation,
                                        curve: Curves.easeInOut,
                                      ),
                                    ),
                                    child: child,
                                  );
                                },
                                child: KeyedSubtree(
                                  key: ValueKey(_screen.name),
                                  child: _buildScreenContent(provider),
                                ),
                              ),
                              if (_showVolumeOverlay)
                                _buildVolumeOverlay(provider, theme),
                              if (_showSeekOverlay)
                                _buildSeekOverlay(provider, theme),
                              if (_showFeedback)
                                _buildFeedbackOverlay(theme),
                              if (_overlay == _OverlayType.confirmReset)
                                _buildConfirmOverlay(
                                  theme: theme,
                                  iconColor: Colors.orangeAccent,
                                  message:
                                      'Redefinir todos os ajustes\ne favoritos?',
                                  confirmLabel: 'Redefinir',
                                  onCancel: _dismissOverlay,
                                  onConfirm: () {
                                    provider.resetSettings();
                                    _dismissOverlay();
                                    _navigateBack();
                                  },
                                ),
                              if (_overlay == _OverlayType.songActions)
                                _buildActionListOverlay(
                                  theme: theme,
                                  title: 'Ações',
                                  items: _songActionLabels(provider),
                                  onSelect: (i) =>
                                      _selectSongAction(i, provider),
                                ),
                              if (_overlay == _OverlayType.playlistPicker)
                                _buildPlaylistPickerOverlay(provider, theme),
                              if (_overlay == _OverlayType.createPlaylist)
                                _buildTextInputOverlay(
                                  theme: theme,
                                  title: 'Nova Playlist',
                                  hintText: 'Nome da playlist',
                                  submitLabel: 'CRIAR',
                                  onSubmit: () =>
                                      _confirmCreatePlaylist(provider),
                                ),
                              if (_overlay == _OverlayType.playlistActions)
                                _buildActionListOverlay(
                                  theme: theme,
                                  title: _playlistToEdit ?? 'Playlist',
                                  items: _playlistActions,
                                  onSelect: (i) =>
                                      _selectPlaylistAction(i, provider),
                                ),
                              if (_overlay == _OverlayType.renamePlaylist)
                                _buildTextInputOverlay(
                                  theme: theme,
                                  title: 'Renomear Playlist',
                                  hintText: 'Novo nome',
                                  submitLabel: 'SALVAR',
                                  onSubmit: () =>
                                      _confirmRenamePlaylist(provider),
                                ),
                              if (_overlay == _OverlayType.playlistSongActions)
                                _buildActionListOverlay(
                                  theme: theme,
                                  title: _overlaySong?.title ?? 'Música',
                                  items: _playlistSongActions,
                                  onSelect: (i) =>
                                      _selectPlaylistSongAction(i, provider),
                                ),
                              if (_overlay == _OverlayType.queueSongActions)
                                _buildActionListOverlay(
                                  theme: theme,
                                  title: _overlaySong?.title ?? 'Fila',
                                  items: _queueSongActions,
                                  onSelect: (i) =>
                                      _selectQueueSongAction(i, provider),
                                ),
                              if (_overlay == _OverlayType.renameSong)
                                _buildTextInputOverlay(
                                  theme: theme,
                                  title: 'Renomear Música',
                                  hintText: 'Novo nome da música',
                                  submitLabel: 'SALVAR',
                                  onSubmit: () => _confirmRenameSong(provider),
                                ),
                              if (_overlay == _OverlayType.confirmDeleteSong)
                                _buildConfirmOverlay(
                                  theme: theme,
                                  message:
                                      'Excluir "${_overlaySong?.title ?? ''}"\ndo aparelho?',
                                  confirmLabel: 'Excluir',
                                  onCancel: _dismissOverlay,
                                  onConfirm: () => _confirmDeleteSong(provider),
                                ),
                              if (_overlay == _OverlayType.confirmDeletePlaylist)
                                _buildConfirmOverlay(
                                  theme: theme,
                                  message:
                                      'Excluir "${_playlistToDelete ?? ''}"?',
                                  confirmLabel: 'Excluir',
                                  onCancel: _dismissOverlay,
                                  onConfirm: () {
                                    if (_playlistToDelete != null) {
                                      provider.deletePlaylist(_playlistToDelete!);
                                      final remaining =
                                          provider.playlistNames.length;
                                      setState(() {
                                        _selectedIndex =
                                            _selectedIndex.clamp(0, remaining);
                                      });
                                    }
                                    _dismissOverlay();
                                  },
                                ),
                              if (_overlay ==
                                  _OverlayType.confirmRemovePlaylistSong)
                                _buildConfirmOverlay(
                                  theme: theme,
                                  message:
                                      'Remover "${_songToRemove?.title ?? ''}" da playlist?',
                                  confirmLabel: 'Remover',
                                  onCancel: _dismissOverlay,
                                  onConfirm: () {
                                    if (_songToRemove != null &&
                                        _selectedPlaylist != null) {
                                      provider.removeSongFromPlaylist(
                                        _selectedPlaylist!,
                                        _songToRemove!.id,
                                      );
                                      final remaining = provider
                                          .getPlaylistSongs(_selectedPlaylist!)
                                          .length;
                                      setState(() {
                                        _selectedIndex = remaining == 0
                                            ? 0
                                            : _selectedIndex.clamp(
                                                0, remaining - 1);
                                      });
                                    }
                                    _dismissOverlay();
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // ─── Click Wheel ───
                  Expanded(
                    flex: 4,
                    child: Center(
                      child: FractionallySizedBox(
                        widthFactor: 0.85,
                        child: AspectRatio(
                          aspectRatio: 1.0,
                          child: ClickWheel(
                            onMenu: _onMenu,
                            onRewind: provider.previous,
                            onRewindHold: () {
                              provider.rewind(seconds: 5);
                              _showSeekFeedback(isFastForward: false);
                            },
                            onPlayPause: provider.togglePlayPause,
                            onFastForward: provider.next,
                            onFastForwardHold: () {
                              provider.fastForward(seconds: 5);
                              _showSeekFeedback(isFastForward: true);
                            },
                            onCenterPress: _onCenterPress,
                            onCenterLongPress: _onCenterLongPress,
                            onScroll: _onScroll,
                            wheelGradientColors: theme.wheelGradient,
                            labelColor: theme.wheelLabelColor,
                            centerButtonGradientColors: theme.wheelCenterGradient,
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ─── Overlays ───

  BoxDecoration _overlayDecoration(IpodThemeData theme, {double radius = 8}) {
    return BoxDecoration(
      color: theme.screenBg.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: theme.primary, width: 1.5),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.8),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  Widget _buildActionListOverlay({
    required IpodThemeData theme,
    required String title,
    required List<String> items,
    required void Function(int) onSelect,
  }) {
    return Positioned(
      left: 24,
      right: 24,
      top: 30,
      bottom: 30,
      child: Container(
        decoration: _overlayDecoration(theme),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.accent,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ...List.generate(items.length, (i) {
                  final selected = i == _overlayPlaylistIndex;
                  return GestureDetector(
                    onTap: () => onSelect(i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 10,
                      ),
                      color: selected
                          ? theme.primary.withValues(alpha: 0.3)
                          : Colors.transparent,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              items[i],
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected ? Colors.white : theme.accent,
                                fontSize: 10,
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaylistPickerOverlay(
    PlayerProvider provider,
    IpodThemeData theme,
  ) {
    final names = provider.playlistNames;
    final items = [...names, 'Criar Nova...'];
    return Positioned(
      left: 24,
      right: 24,
      top: 30,
      bottom: 30,
      child: Container(
        decoration: _overlayDecoration(theme),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: Text(
                'Adicionar à Playlist',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.accent,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: List.generate(items.length, (i) {
                  final selected = i == _overlayPlaylistIndex;
                  return GestureDetector(
                    onTap: () => _selectPlaylistForSong(i, provider),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 5,
                        horizontal: 12,
                      ),
                      color: selected
                          ? theme.primary.withValues(alpha: 0.3)
                          : Colors.transparent,
                      child: Text(
                        items[i],
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? Colors.white : theme.accent,
                          fontSize: 10,
                          fontWeight:
                              selected ? FontWeight.bold : FontWeight.normal,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextInputOverlay({
    required IpodThemeData theme,
    required String title,
    required String hintText,
    required String submitLabel,
    required VoidCallback onSubmit,
  }) {
    return Positioned(
      left: 24,
      right: 24,
      top: 15,
      bottom: 15,
      child: Container(
        decoration: _overlayDecoration(theme),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: theme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: TextField(
                    controller: _playlistNameController,
                    autofocus: true,
                    onChanged: (v) => setState(() => _createPlaylistName = v),
                    onSubmitted: (_) => onSubmit(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                    cursorColor: theme.primary,
                    decoration: InputDecoration(
                      hintText: hintText,
                      hintStyle: TextStyle(
                        color: theme.subtitleColor,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: theme.primary),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: theme.accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: onSubmit,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 8),
                    decoration: BoxDecoration(
                      color: theme.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      submitLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVolumeOverlay(PlayerProvider provider, IpodThemeData theme) {
    final volume = provider.volume;
    IconData iconData = Icons.volume_up;
    if (volume == 0) {
      iconData = Icons.volume_mute;
    } else if (volume < 0.5) {
      iconData = Icons.volume_down;
    }

    return Positioned(
      left: 16,
      right: 16,
      bottom: 24,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _showVolumeOverlay ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: _overlayDecoration(theme, radius: 6),
            child: Row(
              children: [
                Icon(iconData, color: theme.accent, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 6,
                    decoration: BoxDecoration(
                      color: theme.darkAccent,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: volume,
                      child: Container(
                        decoration: BoxDecoration(
                          color: theme.primary,
                          borderRadius: BorderRadius.circular(3),
                          gradient: LinearGradient(
                            colors: [theme.primary, theme.accent],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSeekOverlay(PlayerProvider provider, IpodThemeData theme) {
    return Positioned(
      left: 16,
      right: 16,
      bottom: 24,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _showSeekOverlay ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: _overlayDecoration(theme, radius: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_seekOverlayIcon, color: theme.accent, size: 16),
                const SizedBox(width: 8),
                Text(
                  _seekOverlayText,
                  style: TextStyle(
                    color: theme.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFeedbackOverlay(IpodThemeData theme) {
    return Positioned(
      left: 32,
      right: 32,
      top: 60,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _showFeedback ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: _overlayDecoration(theme),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _feedbackIcon,
                  color: _feedbackIconColor ?? theme.accent,
                  size: 26,
                ),
                const SizedBox(height: 8),
                Text(
                  _feedbackText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildConfirmOverlay({
    required IpodThemeData theme,
    required String message,
    required String confirmLabel,
    required VoidCallback onConfirm,
    required VoidCallback onCancel,
    Color iconColor = Colors.redAccent,
  }) {
    final options = ['Cancelar', confirmLabel];
    return Positioned(
      left: 24,
      right: 24,
      top: 30,
      bottom: 30,
      child: Container(
        decoration: _overlayDecoration(theme),
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.warning_amber_rounded, color: iconColor, size: 24),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                ...List.generate(options.length, (i) {
                  final selected = i == _overlayPlaylistIndex;
                  final isDestructive = i == 1;
                  return GestureDetector(
                    onTap: () => isDestructive ? onConfirm() : onCancel(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 12,
                      ),
                      color: selected
                          ? (isDestructive
                              ? Colors.redAccent.withValues(alpha: 0.2)
                              : theme.primary.withValues(alpha: 0.3))
                          : Colors.transparent,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              options[i],
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected
                                    ? (isDestructive
                                        ? Colors.redAccent
                                        : Colors.white)
                                    : theme.accent,
                                fontSize: 10,
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }
}



