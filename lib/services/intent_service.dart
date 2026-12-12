import 'dart:async';
import 'package:flutter/services.dart';

class ExternalAudioRequest {
  final String uri;
  final String? title;

  const ExternalAudioRequest({
    required this.uri,
    this.title,
  });
}

class IntentService {
  static final IntentService _instance = IntentService._internal();
  factory IntentService() => _instance;

  static const MethodChannel _channel = MethodChannel('com.jalplay/intent');
  final StreamController<ExternalAudioRequest> _controller =
      StreamController<ExternalAudioRequest>.broadcast();
  bool _handlerRegistered = false;

  IntentService._internal();

  Stream<ExternalAudioRequest> get onAudioStream {
    _ensureHandlerRegistered();
    return _controller.stream;
  }

  void _ensureHandlerRegistered() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onAudioUri') {
        final req = _parsePayload(call.arguments);
        if (req != null) {
          _controller.add(req);
        }
      }
    });
  }

  Future<ExternalAudioRequest?> getInitialAudio() async {
    _ensureHandlerRegistered();
    try {
      final result = await _channel.invokeMethod<dynamic>('getInitialAudioUri');
      return _parsePayload(result);
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static ExternalAudioRequest? _parsePayload(dynamic raw) {
    if (raw is Map) {
      final uri = raw['uri']?.toString();
      if (uri == null || uri.trim().isEmpty) return null;
      final title = raw['title']?.toString();
      return ExternalAudioRequest(
        uri: uri,
        title: (title != null && title.trim().isNotEmpty) ? title.trim() : null,
      );
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return ExternalAudioRequest(uri: raw.trim());
    }
    return null;
  }
}
