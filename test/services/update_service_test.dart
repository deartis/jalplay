import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jalplay/providers/player_provider.dart';
import 'package:jalplay/providers/update_provider.dart';
import 'package:jalplay/services/audio_handler.dart';
import 'package:jalplay/services/update_service.dart';
import 'package:jalplay/widgets/update_banner.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

class _MinimalFakeAudioPlayer extends Fake implements ja.AudioPlayer {
  @override
  Stream<ja.PlaybackEvent> get playbackEventStream => const Stream.empty();
  @override
  Stream<ja.PlayerState> get playerStateStream => const Stream.empty();
  @override
  Stream<int?> get currentIndexStream => const Stream.empty();
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  Stream<double> get volumeStream => const Stream.empty();
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

String _releaseJson(String tag, {String assetName = 'jalplay-release.apk'}) {
  return jsonEncode({
    'tag_name': tag,
    'body': 'Correções e melhorias',
    'assets': [
      {
        'name': 'jalplay-debug.apk',
        'browser_download_url': 'https://example.com/jalplay-debug.apk',
        'size': 16,
      },
      {
        'name': assetName,
        'browser_download_url': 'https://example.com/$assetName',
        'size': 16,
      },
    ],
  });
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('jalplay_update_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('UpdateService', () {
    test('compareVersions handles v prefix, semver, and +build numbers', () {
      expect(UpdateService.compareVersions('v1.0.1', '1.0.0+1'), greaterThan(0));
      expect(UpdateService.compareVersions('v1.0.0+2', '1.0.0+1'), greaterThan(0));
      expect(UpdateService.compareVersions('v1.0.0+1', '1.0.0+1'), equals(0));
      expect(UpdateService.compareVersions('v0.9.9', '1.0.0+1'), lessThan(0));
      expect(UpdateService.compareVersions('v2.0.0', '1.9.9+99'), greaterThan(0));
    });

    test('checkForUpdate parses release JSON and prefers release APK', () async {
      final client = MockClient((request) async {
        expect(request.url.path, contains('/repos/deartis/jalplay/releases/latest'));
        return http.Response(_releaseJson('v1.1.0+2'), 200);
      });

      final service = UpdateService(
        client: client,
        versionProvider: () async => '1.0.0+1',
        tempDirProvider: () async => tempDir,
      );

      final info = await service.checkForUpdate();
      expect(info, isNotNull);
      expect(info!.version, equals('v1.1.0+2'));
      expect(info.downloadUrl, endsWith('jalplay-release.apk'));
    });

    test('checkForUpdate returns null when already up to date', () async {
      final client = MockClient((_) async {
        return http.Response(_releaseJson('v1.0.0+1'), 200);
      });

      final service = UpdateService(
        client: client,
        versionProvider: () async => '1.0.0+1',
        tempDirProvider: () async => tempDir,
      );

      expect(await service.checkForUpdate(), isNull);
    });

    test('downloadUpdate streams APK, reports progress, and cleanup deletes it',
        () async {
      final apkBytes = List<int>.filled(64, 0x50);
      final client = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream.fromIterable([apkBytes.sublist(0, 32), apkBytes.sublist(32)]),
          200,
          contentLength: apkBytes.length,
        );
      });

      final service = UpdateService(
        client: client,
        tempDirProvider: () async => tempDir,
      );

      final progressEvents = <double>[];
      final file = await service.downloadUpdate(
        const UpdateInfo(
          version: 'v1.1.0',
          downloadUrl: 'https://example.com/jalplay-release.apk',
          assetSize: 64,
        ),
        onProgress: progressEvents.add,
      );

      expect(file.existsSync(), isTrue);
      expect(file.lengthSync(), equals(64));
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last, equals(1.0));

      await service.cleanupDownloadedApks();
      expect(file.existsSync(), isFalse);
    });
  });

  group('UpdateProvider', () {
    test('init cleans up stale APKs, startUpdate installs, and onAppResumed deletes APK',
        () async {
      final updatesDir = Directory(p.join(tempDir.path, 'updates'))
        ..createSync(recursive: true);
      final staleApk = File(p.join(updatesDir.path, 'old.apk'))
        ..writeAsBytesSync([1, 2, 3]);

      final apkBytes = List<int>.filled(32, 0x41);
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.contains('/releases/latest')) {
          final body = utf8.encode(_releaseJson('v1.2.0'));
          return http.StreamedResponse(
            Stream.value(body),
            200,
            contentLength: body.length,
          );
        }
        return http.StreamedResponse(
          Stream.value(apkBytes),
          200,
          contentLength: apkBytes.length,
        );
      });

      String? installedPath;
      final service = UpdateService(
        client: client,
        versionProvider: () async => '1.0.0+1',
        tempDirProvider: () async => tempDir,
        apkInstaller: (path) async {
          installedPath = path;
          return ApkInstallResult.launched;
        },
      );

      final provider = UpdateProvider(service: service);
      await provider.init();

      // Stale APK cleaned up on startup
      expect(staleApk.existsSync(), isFalse);
      expect(provider.status, equals(UpdateStatus.available));
      expect(provider.shouldShowBanner, isTrue);

      await provider.startUpdate();
      expect(installedPath, isNotNull);
      expect(File(installedPath!).existsSync(), isTrue);
      expect(provider.status, equals(UpdateStatus.installing));

      // Returning to app after installer cleans up downloaded APK
      await provider.onAppResumed();
      expect(File(installedPath!).existsSync(), isFalse);
      expect(provider.downloadedApkPath, isNull);

      provider.dispose();
    });

    test('permissionRequired keeps APK and retries install on resume', () async {
      final apkBytes = List<int>.filled(16, 0x42);
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.contains('/releases/latest')) {
          final body = utf8.encode(_releaseJson('v1.2.0'));
          return http.StreamedResponse(
            Stream.value(body),
            200,
            contentLength: body.length,
          );
        }
        return http.StreamedResponse(
          Stream.value(apkBytes),
          200,
          contentLength: apkBytes.length,
        );
      });

      var installCalls = 0;
      final service = UpdateService(
        client: client,
        versionProvider: () async => '1.0.0+1',
        tempDirProvider: () async => tempDir,
        apkInstaller: (_) async {
          installCalls++;
          return installCalls == 1
              ? ApkInstallResult.permissionRequired
              : ApkInstallResult.launched;
        },
      );

      final provider = UpdateProvider(service: service);
      await provider.init();
      await provider.startUpdate();

      expect(provider.status, equals(UpdateStatus.permissionRequired));
      expect(provider.downloadedApkPath, isNotNull);
      expect(File(provider.downloadedApkPath!).existsSync(), isTrue);

      // User grants permission and returns -> installer launches without re-downloading
      await provider.onAppResumed();
      expect(installCalls, equals(2));
      expect(provider.status, equals(UpdateStatus.installing));

      // Next resume after install cleans up APK
      await provider.onAppResumed();
      expect(provider.downloadedApkPath, isNull);

      provider.dispose();
    });
  });

  testWidgets('UpdateBanner stays hidden when idle and triggers update on tap',
      (tester) async {
    final apkBytes = List<int>.filled(16, 0x43);
    final client = MockClient.streaming((request, _) async {
      if (request.url.path.contains('/releases/latest')) {
        final body = utf8.encode(_releaseJson('v1.3.0'));
        return http.StreamedResponse(
          Stream.value(body),
          200,
          contentLength: body.length,
        );
      }
      return http.StreamedResponse(
        Stream.value(apkBytes),
        200,
        contentLength: apkBytes.length,
      );
    });

    var installed = false;
    final updateProvider = UpdateProvider(
      service: UpdateService(
        client: client,
        versionProvider: () async => '1.0.0+1',
        tempDirProvider: () async => tempDir,
        apkInstaller: (_) async {
          installed = true;
          return ApkInstallResult.launched;
        },
      ),
    );
    final handler = JalPlayAudioHandler(
      player: _MinimalFakeAudioPlayer(),
      enableAudioSession: false,
    );
    final playerProvider = PlayerProvider(handler);
    addTearDown(() async {
      updateProvider.dispose();
      playerProvider.dispose();
      await handler.disposePlayer();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerProvider>.value(value: playerProvider),
          ChangeNotifierProvider<UpdateProvider>.value(value: updateProvider),
        ],
        child: const MaterialApp(
          home: Scaffold(body: UpdateBanner()),
        ),
      ),
    );

    // Hidden initially when idle
    expect(find.byKey(const Key('persistent_update_banner')), findsNothing);

    await tester.runAsync(() => updateProvider.init());
    await tester.pump();

    // Persistent banner appears with version and ATUALIZAR button
    expect(find.byKey(const Key('persistent_update_banner')), findsOneWidget);
    expect(find.text('Atualização v1.3.0 disponível'), findsOneWidget);
    expect(find.text('ATUALIZAR'), findsOneWidget);

    await tester.runAsync(() async {
      await updateProvider.startUpdate();
    });
    await tester.pump();

    expect(installed, isTrue);
    expect(find.text('Abrindo instalador...'), findsOneWidget);
  });
}
