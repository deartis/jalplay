import 'dart:io';
import 'package:flutter/foundation.dart';
import '../services/update_service.dart';

enum UpdateStatus {
  idle,
  checking,
  available,
  downloading,
  installing,
  permissionRequired,
  error,
}

class UpdateProvider extends ChangeNotifier {
  final UpdateService _service;

  UpdateStatus _status = UpdateStatus.idle;
  UpdateInfo? _availableUpdate;
  double _downloadProgress = 0.0;
  String? _downloadedApkPath;
  String? _errorMessage;
  String _currentVersion = UpdateService.fallbackVersion;
  bool _pendingCleanupOnResume = false;
  bool _initialized = false;
  DateTime? _lastSuccessfulCheck;
  static const Duration _resumeCheckCooldown = Duration(seconds: 60);

  UpdateProvider({UpdateService? service})
      : _service = service ?? UpdateService();

  UpdateStatus get status => _status;
  UpdateInfo? get availableUpdate => _availableUpdate;
  double get downloadProgress => _downloadProgress;
  String? get downloadedApkPath => _downloadedApkPath;
  String? get errorMessage => _errorMessage;
  String get currentVersion => _currentVersion;

  bool get shouldShowBanner =>
      _availableUpdate != null &&
      (_status == UpdateStatus.available ||
          _status == UpdateStatus.downloading ||
          _status == UpdateStatus.installing ||
          _status == UpdateStatus.permissionRequired ||
          _status == UpdateStatus.error);

  /// Cleans up any leftover APKs from previous updates and silently checks for
  /// a newer release.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _service.cleanupDownloadedApks();
    _currentVersion = await _service.getCurrentVersion();
    notifyListeners();
    await checkForUpdate(silent: true);
  }

  Future<void> checkForUpdate({bool silent = false}) async {
    if (_status == UpdateStatus.downloading ||
        _status == UpdateStatus.installing) {
      return;
    }
    if (!silent) {
      _status = UpdateStatus.checking;
      _errorMessage = null;
      notifyListeners();
    }
    try {
      final info = await _service.checkForUpdate();
      _lastSuccessfulCheck = DateTime.now();
      _availableUpdate = info;
      _status = info != null ? UpdateStatus.available : UpdateStatus.idle;
      _errorMessage = null;
    } catch (e) {
      if (!silent) {
        _status = UpdateStatus.error;
        _errorMessage = 'Sem conexão para verificar atualizações';
      } else {
        _status = _availableUpdate != null
            ? UpdateStatus.available
            : UpdateStatus.idle;
      }
    }
    notifyListeners();
  }

  /// Downloads the APK (if not already downloaded) and launches the Android
  /// package installer.
  Future<void> startUpdate() async {
    final info = _availableUpdate;
    if (info == null) return;
    if (_status == UpdateStatus.downloading) return;

    _errorMessage = null;

    // If we already downloaded the APK and only needed install permission,
    // launch the installer directly without re-downloading.
    if (_downloadedApkPath != null && File(_downloadedApkPath!).existsSync()) {
      await _launchInstaller(_downloadedApkPath!);
      return;
    }

    _status = UpdateStatus.downloading;
    _downloadProgress = 0.0;
    notifyListeners();

    try {
      final file = await _service.downloadUpdate(
        info,
        onProgress: (p) {
          if ((p - _downloadProgress).abs() >= 0.01 || p >= 1.0) {
            _downloadProgress = p;
            notifyListeners();
          }
        },
      );
      _downloadedApkPath = file.path;
      await _launchInstaller(file.path);
    } catch (_) {
      _status = UpdateStatus.error;
      _errorMessage = 'Falha ao baixar atualização';
      await _service.cleanupDownloadedApks();
      _downloadedApkPath = null;
      notifyListeners();
    }
  }

  Future<void> _launchInstaller(String filePath) async {
    _status = UpdateStatus.installing;
    notifyListeners();

    final result = await _service.installApk(filePath);
    switch (result) {
      case ApkInstallResult.launched:
        _pendingCleanupOnResume = true;
        notifyListeners();
      case ApkInstallResult.permissionRequired:
        _status = UpdateStatus.permissionRequired;
        _pendingCleanupOnResume = false;
        notifyListeners();
      case ApkInstallResult.fileNotFound:
      case ApkInstallResult.failed:
        _status = UpdateStatus.error;
        _errorMessage = 'Não foi possível abrir o instalador';
        await _service.cleanupDownloadedApks();
        _downloadedApkPath = null;
        notifyListeners();
    }
  }

  /// Called when the app returns to the foreground after launching the system
  /// installer, the "Install unknown apps" permission screen, or normal resume.
  Future<void> onAppResumed() async {
    if (_status == UpdateStatus.permissionRequired &&
        _downloadedApkPath != null &&
        File(_downloadedApkPath!).existsSync()) {
      await _launchInstaller(_downloadedApkPath!);
      return;
    }

    if (_pendingCleanupOnResume) {
      _pendingCleanupOnResume = false;
      await _service.cleanupDownloadedApks();
      _downloadedApkPath = null;
      if (_availableUpdate != null) {
        _status = UpdateStatus.available;
        _downloadProgress = 0.0;
        notifyListeners();
      }
      return;
    }

    // Periodically re-check when returning to the app if no update is shown yet.
    if (_status == UpdateStatus.idle) {
      final now = DateTime.now();
      if (_lastSuccessfulCheck == null ||
          now.difference(_lastSuccessfulCheck!) >= _resumeCheckCooldown) {
        await checkForUpdate(silent: true);
      }
    }
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }
}
