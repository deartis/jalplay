import 'package:on_audio_query/on_audio_query.dart';
import 'package:path/path.dart' as p;

class Song {
  final int id;
  final String title;
  final String artist;
  final String album;
  final String genre;
  final int duration; // milliseconds
  final String? data; // file path
  final int? albumId;

  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    this.genre = 'Sem Gênero',
    required this.duration,
    this.data,
    this.albumId,
  });

  factory Song.fromSongModel(SongModel model) {
    final rawGenre = model.genre?.trim();
    return Song(
      id: model.id,
      title: model.title,
      artist: model.artist ?? 'Artista Desconhecido',
      album: model.album ?? 'Álbum Desconhecido',
      genre: (rawGenre == null || rawGenre.isEmpty) ? 'Sem Gênero' : rawGenre,
      duration: model.duration ?? 0,
      data: model.data,
      albumId: model.albumId,
    );
  }

  String get folderPath {
    final path = data?.trim();
    if (path == null || path.isEmpty) return '';
    return p.dirname(p.normalize(path));
  }

  String get folderName {
    final dir = folderPath;
    if (dir.isEmpty) return 'Pasta Desconhecida';
    final name = p.basename(dir);
    return name.isEmpty ? dir : name;
  }

  String get durationFormatted {
    final totalSeconds = (duration / 1000).round();
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  Song copyWith({
    String? title,
    String? artist,
    String? album,
    String? genre,
    int? duration,
    String? data,
    int? albumId,
  }) {
    return Song(
      id: id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      genre: genre ?? this.genre,
      duration: duration ?? this.duration,
      data: data ?? this.data,
      albumId: albumId ?? this.albumId,
    );
  }

  @override
  String toString() => 'Song($title - $artist)';
}
