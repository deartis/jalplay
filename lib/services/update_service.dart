import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class UpdateInfo {
  final String version;
  final String downloadUrl;
  final String releaseNotes;
  final int? assetSize;

  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    this.releaseNotes = '',
    this.assetSize,
  });
}

enum ApkInstallResult {
  launched,
  permissionRequired,
  fileNotFound,
  failed,
}

typedef VersionProvider = Future<String> Function();
typedef ApkInstaller = Future<ApkInstallResult> Function(String filePath);
typedef UpdateTempDirProvider = Future<Directory> Function();

class UpdateService {
  static const String defaultOwner = 'deartis';
  static const String defaultRepo = 'jalplay';
  static const String fallbackVersion = '1.2.0+5';
  static const MethodChannel _channel = MethodChannel('com.jalplay/updater');

  final String owner;
  final String repo;
  final http.Client _client;
  final bool _ownsClient;
  final VersionProvider? _versionProvider;
  final ApkInstaller? _apkInstaller;
  final UpdateTempDirProvider _tempDirProvider;

  UpdateService({
    this.owner = defaultOwner,
    this.repo = defaultRepo,
    http.Client? client,
    VersionProvider? versionProvider,
    ApkInstaller? apkInstaller,
    UpdateTempDirProvider? tempDirProvider,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _versionProvider = versionProvider,
        _apkInstaller = apkInstaller,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory;

  Future<String> getCurrentVersion() async {
    if (_versionProvider != null) {
      return _versionProvider();
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('getAppVersion');
      if (raw is Map) {
        final name = raw['versionName']?.toString().trim() ?? '';
        final code = raw['versionCode'];
        if (name.isNotEmpty) {
          return code != null ? '$name+$code' : name;
        }
      }
    } catch (_) {
      // Fallback when running on non-Android or tests
    }
    return fallbackVersion;
  }

  /// Compares two semantic version strings (with optional `v` prefix and `+build`).
  /// Returns > 0 if [latest] is newer than [current], 0 if equal, < 0 if older.
  static int compareVersions(String latest, String current) {
    final a = _parseVersion(latest);
    final b = _parseVersion(current);
    for (int i = 0; i < 3; i++) {
      if (a.parts[i] != b.parts[i]) {
        return a.parts[i].compareTo(b.parts[i]);
      }
    }
    if (a.build != null && b.build != null && a.build != b.build) {
      return a.build!.compareTo(b.build!);
    }
    return 0;
  }

  static ({List<int> parts, int? build}) _parseVersion(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    int? build;
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx >= 0) {
      build = int.tryParse(cleaned.substring(plusIdx + 1).trim());
      cleaned = cleaned.substring(0, plusIdx);
    }
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx >= 0) {
      cleaned = cleaned.substring(0, dashIdx);
    }
    final segments = cleaned.split('.');
    final parts = List<int>.generate(
      3,
      (i) => i < segments.length ? (int.tryParse(segments[i]) ?? 0) : 0,
    );
    return (parts: parts, build: build);
  }

  Future<UpdateInfo?> checkForUpdate() async {
    final currentVersion = await getCurrentVersion();
    final url = Uri.parse(
      'https://api.github.com/repos/$owner/$repo/releases/latest',
    );
    final response = await _client.get(
      url,
      headers: const {
        HttpHeaders.acceptHeader: 'application/vnd.github+json',
        HttpHeaders.userAgentHeader: 'JALPlay-Updater',
      },
    ).timeout(const Duration(seconds: 10));

    if (response.statusCode != 200) {
      throw Exception('GitHub Releases retornou HTTP ${response.statusCode}');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final tagName = (data['tag_name'] as String? ?? '').trim();
    if (tagName.isEmpty) return null;

    if (compareVersions(tagName, currentVersion) <= 0) {
      return null;
    }

    final assets = (data['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((a) {
          final name = (a['name'] as String? ?? '').toLowerCase();
          final dl = (a['browser_download_url'] as String? ?? '');
          return name.endsWith('.apk') && dl.isNotEmpty;
        })
        .toList();

    if (assets.isEmpty) return null;

    // Prefer release APK if multiple APKs exist in the release assets.
    final preferred = assets.firstWhere(
      (a) => (a['name'] as String? ?? '').toLowerCase().contains('release'),
      orElse: () => assets.first,
    );

    return UpdateInfo(
      version: tagName,
      downloadUrl: preferred['browser_download_url'] as String,
      releaseNotes: (data['body'] as String? ?? '').trim(),
      assetSize: preferred['size'] as int?,
    );
  }

  Future<Directory> _updatesDirectory() async {
    final base = await _tempDirProvider();
    final dir = Directory(p.join(base.path, 'updates'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> downloadUpdate(
    UpdateInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    await cleanupDownloadedApks();
    final dir = await _updatesDirectory();
    final safeVersion = info.version.replaceAll(RegExp(r'[^a-zA-Z0-9._+-]'), '_');
    final filePath = p.join(dir.path, 'jalplay_$safeVersion.apk');
    final file = File(filePath);

    final request = http.Request('GET', Uri.parse(info.downloadUrl));
    request.headers[HttpHeaders.userAgentHeader] = 'JALPlay-Updater';

    final response = await _client.send(request);
    if (response.statusCode != 200) {
      throw Exception('Erro ao baixar APK (HTTP ${response.statusCode})');
    }

    final totalBytes = response.contentLength ?? info.assetSize ?? 0;
    var receivedBytes = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0 && onProgress != null) {
          onProgress((receivedBytes / totalBytes).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
    } catch (_) {
      await sink.close();
      if (await file.exists()) {
        await file.delete();
      }
      rethrow;
    }
    await sink.close();
    onProgress?.call(1.0);
    return file;
  }

  Future<ApkInstallResult> installApk(String filePath) async {
    if (_apkInstaller != null) {
      return _apkInstaller(filePath);
    }
    try {
      final result = await _channel.invokeMethod<String>(
        'installApk',
        {'path': filePath},
      );
      return switch (result) {
        'launched' => ApkInstallResult.launched,
        'permission_required' => ApkInstallResult.permissionRequired,
        'file_not_found' => ApkInstallResult.fileNotFound,
        _ => ApkInstallResult.failed,
      };
    } catch (e) {
      debugPrint('JALPlay: installApk error: $e');
      return ApkInstallResult.failed;
    }
  }

  /// Removes all previously downloaded APK files from the updates cache directory.
  Future<void> cleanupDownloadedApks() async {
    try {
      final base = await _tempDirProvider();
      final dir = Directory(p.join(base.path, 'updates'));
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is File && p.extension(entity.path).toLowerCase() == '.apk') {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('JALPlay: cleanupDownloadedApks error: $e');
    }
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
