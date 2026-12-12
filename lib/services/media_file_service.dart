import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class MediaFileService {
  static const MethodChannel _channel = MethodChannel('com.jalplay/media_files');

  Future<bool> deleteSong(int songId) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'deleteSong',
        {'id': songId},
      );
      return result ?? false;
    } catch (e) {
      debugPrint('JALPlay: deleteSong error: $e');
      return false;
    }
  }

  Future<bool> renameSong(int songId, String newTitle) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'renameSong',
        {'id': songId, 'newTitle': newTitle},
      );
      return result ?? false;
    } catch (e) {
      debugPrint('JALPlay: renameSong error: $e');
      return false;
    }
  }
}
