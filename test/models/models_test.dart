import 'package:flutter_test/flutter_test.dart';
import 'package:jalplay/models/playlist.dart';
import 'package:jalplay/models/song.dart';

void main() {
  group('Song', () {
    test('formats duration in mm:ss with zero padding and rounding', () {
      const zero = Song(
        id: 1,
        title: 'Intro',
        artist: 'Artist',
        album: 'Album',
        duration: 0,
      );
      const exact = Song(
        id: 2,
        title: 'Track',
        artist: 'Artist',
        album: 'Album',
        duration: 125000,
      );
      const roundedUp = Song(
        id: 3,
        title: 'Track 2',
        artist: 'Artist',
        album: 'Album',
        duration: 59900,
      );

      expect(zero.durationFormatted, equals('00:00'));
      expect(exact.durationFormatted, equals('02:05'));
      expect(roundedUp.durationFormatted, equals('01:00'));
    });

    test('exposes genre default and derives folderPath and folderName', () {
      const nested = Song(
        id: 1,
        title: 'Track',
        artist: 'Artist',
        album: 'Album',
        genre: 'Rock',
        duration: 1000,
        data: '/storage/emulated/0/Music/Rock/track.mp3',
      );
      const missingData = Song(
        id: 2,
        title: 'Untitled',
        artist: 'Artist',
        album: 'Album',
        duration: 1000,
      );

      expect(nested.genre, equals('Rock'));
      expect(nested.folderPath, equals('/storage/emulated/0/Music/Rock'));
      expect(nested.folderName, equals('Rock'));

      expect(missingData.genre, equals('Sem Gênero'));
      expect(missingData.folderPath, isEmpty);
      expect(missingData.folderName, equals('Pasta Desconhecida'));
    });
  });

  group('Playlist', () {
    test('encodes and decodes list preserving song order', () {
      const playlists = [
        Playlist(name: 'Favoritas', songIds: [10, 3, 7]),
        Playlist(name: 'Corrida', songIds: [42]),
      ];

      final encoded = Playlist.encodeList(playlists);
      final decoded = Playlist.decodeList(encoded);

      expect(decoded.length, equals(2));
      expect(decoded[0].name, equals('Favoritas'));
      expect(decoded[0].songIds, equals([10, 3, 7]));
      expect(decoded[1].name, equals('Corrida'));
      expect(decoded[1].songIds, equals([42]));
    });

    test('copyWith updates only specified fields', () {
      const original = Playlist(name: 'Rock', songIds: [1, 2]);
      final renamed = original.copyWith(name: 'Indie');
      final withSongs = original.copyWith(songIds: [1, 2, 3]);

      expect(renamed.name, equals('Indie'));
      expect(renamed.songIds, equals([1, 2]));
      expect(withSongs.name, equals('Rock'));
      expect(withSongs.songIds, equals([1, 2, 3]));
    });
  });
}
