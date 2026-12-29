import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'update_checker.dart';

enum UpdateInstallStage {
  idle,
  downloading,
  verifying,
  installing,
  needsPermission,
  readyToOpen,
  error,
}

@immutable
class UpdateInstallState {
  const UpdateInstallState({
    this.stage = UpdateInstallStage.idle,
    this.version,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.downloadedFilePath,
    this.message,
    this.errorMessage,
  });

  final UpdateInstallStage stage;
  final String? version;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String? downloadedFilePath;
  final String? message;
  final String? errorMessage;

  bool get isBusy =>
      stage == UpdateInstallStage.downloading ||
      stage == UpdateInstallStage.verifying ||
      stage == UpdateInstallStage.installing;

  double? get fraction {
    if (totalBytes <= 0) return null;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  UpdateInstallState copyWith({
    UpdateInstallStage? stage,
    String? version,
    int? receivedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    String? downloadedFilePath,
    bool clearDownloadedFile = false,
    String? message,
    bool clearMessage = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return UpdateInstallState(
      stage: stage ?? this.stage,
      version: version ?? this.version,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      downloadedFilePath: clearDownloadedFile
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      message: clearMessage ? null : (message ?? this.message),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class _CancelledException implements Exception {
  const _CancelledException();
}

class _DigestCaptureSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// Downloads release artifacts inside the app with streaming SHA-256 checking,
/// real-time speed/progress updates, cancellation, and native platform install
/// (Android APK FileProvider installer, Windows portable ZIP self-updater,
/// EXE/MSIX launcher, macOS/Linux OS opener).
class UpdateInstaller {
  UpdateInstaller({
    this.httpClientFactory,
    this.updatesDirectoryProvider,
    this.installHandler,
    this.exitApp,
  });

  static const MethodChannel _androidChannel = MethodChannel(
    'opendeck/app_updater',
  );

  final http.Client Function()? httpClientFactory;
  final Future<Directory> Function()? updatesDirectoryProvider;
  final Future<UpdateInstallState> Function(
    File file,
    UpdateCheckResult update,
  )?
  installHandler;
  final Future<void> Function()? exitApp;

  http.Client? _activeClient;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    try {
      _activeClient?.close();
    } catch (_) {}
  }

  Future<bool> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _androidChannel.invokeMethod<bool>(
        'openUnknownSourcesSettings',
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<Directory> _resolveUpdatesDir() async {
    final base = updatesDirectoryProvider != null
        ? await updatesDirectoryProvider!()
        : Directory(
            '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}opendeck_updates',
          );
    if (!base.existsSync()) {
      await base.create(recursive: true);
    }
    return base;
  }

  static String _sanitizeFileName(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._+-]'), '_');
    return cleaned.isEmpty ? 'opendeck_update.bin' : cleaned;
  }

  static String _formatError(Object error) {
    if (error is SocketException) {
      return 'Нет подключения к сети. Проверьте интернет и попробуйте снова.';
    }
    if (error is TimeoutException) {
      return 'Истекло время ожидания загрузки обновления.';
    }
    if (error is http.ClientException) {
      return 'Ошибка сети при скачивании: ${error.message}';
    }
    return error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
  }

  /// Downloads [update] artifact to cache, validates payload & optional SHA-256,
  /// and invokes the native installer without opening an external browser.
  Future<UpdateInstallState> downloadAndInstall(
    UpdateCheckResult update, {
    required void Function(UpdateInstallState state) onProgress,
    bool autoInstall = true,
  }) async {
    final uri = update.downloadUrl;
    final versionLabel = update.latestVersion?.toString() ?? 'новой версии';
    if (uri == null || !update.hasDirectBinaryAsset) {
      final err = UpdateInstallState(
        stage: UpdateInstallStage.error,
        version: versionLabel,
        errorMessage:
            'Для этой платформы не найден прямой файл обновления в релизе.',
      );
      onProgress(err);
      return err;
    }

    _cancelled = false;
    final rawName =
        update.assetName ??
        (uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'update.bin');
    final fileName = _sanitizeFileName(rawName);
    final updatesDir = await _resolveUpdatesDir();
    final targetFile = File(
      '${updatesDir.path}${Platform.pathSeparator}$fileName',
    );
    final partFile = File('${targetFile.path}.part');

    final initialTotal = update.assetSizeBytes ?? 0;
    onProgress(
      UpdateInstallState(
        stage: UpdateInstallStage.downloading,
        version: versionLabel,
        totalBytes: initialTotal,
        message: 'Подготовка загрузки $fileName…',
      ),
    );

    final client = httpClientFactory?.call() ?? http.Client();
    _activeClient = client;
    IOSink? sink;

    try {
      if (partFile.existsSync()) {
        await partFile.delete();
      }
      final request = http.Request('GET', uri)
        ..headers['User-Agent'] = 'OpenDeckMusic-InAppUpdater'
        ..headers['Accept'] = 'application/octet-stream, */*';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 25));

      if (_cancelled) throw const _CancelledException();

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Сервер вернул HTTP ${response.statusCode} при скачивании обновления.',
        );
      }

      final contentType = (response.headers['content-type'] ?? '')
          .toLowerCase();
      if (contentType.contains('text/html') ||
          contentType.contains('application/json')) {
        throw Exception(
          'Сервер вернул веб-страницу вместо файла обновления ($contentType).',
        );
      }

      final totalBytes =
          response.contentLength != null && response.contentLength! > 0
          ? response.contentLength!
          : initialTotal;

      sink = partFile.openWrite();
      final digestSink = _DigestCaptureSink();
      final hashSink = sha256.startChunkedConversion(digestSink);

      var received = 0;
      final sw = Stopwatch()..start();
      var lastEmitMs = 0;
      var lastBytes = 0;
      var speed = 0.0;

      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 45),
      )) {
        if (_cancelled) throw const _CancelledException();
        sink.add(chunk);
        hashSink.add(chunk);
        received += chunk.length;

        final nowMs = sw.elapsedMilliseconds;
        if (nowMs - lastEmitMs >= 100) {
          final deltaMs = nowMs - lastEmitMs;
          if (deltaMs > 0) {
            final instantSpeed = (received - lastBytes) * 1000.0 / deltaMs;
            speed = speed == 0.0
                ? instantSpeed
                : (speed * 0.65 + instantSpeed * 0.35);
          }
          lastEmitMs = nowMs;
          lastBytes = received;
          onProgress(
            UpdateInstallState(
              stage: UpdateInstallStage.downloading,
              version: versionLabel,
              receivedBytes: received,
              totalBytes: totalBytes,
              bytesPerSecond: speed,
              message: 'Скачивание обновления…',
            ),
          );
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;
      hashSink.close();

      if (_cancelled) throw const _CancelledException();
      if (received <= 0) {
        throw Exception('Загружен пустой файл обновления.');
      }
      if (response.contentLength != null &&
          response.contentLength! > 0 &&
          received < response.contentLength!) {
        throw Exception(
          'Загрузка обновления оборвалась ($received из ${response.contentLength} байт).',
        );
      }

      onProgress(
        UpdateInstallState(
          stage: UpdateInstallStage.verifying,
          version: versionLabel,
          receivedBytes: received,
          totalBytes: totalBytes > 0 ? totalBytes : received,
          message: 'Проверка целостности файла…',
        ),
      );

      final actualSha256 = digestSink.value?.toString().toLowerCase();
      final expectedSha256 = update.expectedSha256?.toLowerCase();
      if (expectedSha256 != null &&
          expectedSha256.isNotEmpty &&
          actualSha256 != expectedSha256) {
        try {
          if (partFile.existsSync()) await partFile.delete();
        } catch (_) {}
        throw Exception(
          'Контрольная сумма SHA-256 не совпала. Попробуйте скачать ещё раз.',
        );
      }

      if (targetFile.existsSync()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);

      if (!autoInstall) {
        final done = UpdateInstallState(
          stage: UpdateInstallStage.readyToOpen,
          version: versionLabel,
          receivedBytes: received,
          totalBytes: received,
          downloadedFilePath: targetFile.path,
          message: 'Файл обновления загружен и проверен.',
        );
        onProgress(done);
        return done;
      }

      onProgress(
        UpdateInstallState(
          stage: UpdateInstallStage.installing,
          version: versionLabel,
          receivedBytes: received,
          totalBytes: received,
          downloadedFilePath: targetFile.path,
          message: 'Подготовка установки…',
        ),
      );

      final installed = await installDownloadedFile(targetFile, update);
      onProgress(installed);
      return installed;
    } on _CancelledException {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (partFile.existsSync()) await partFile.delete();
      } catch (_) {}
      const cancelledState = UpdateInstallState(
        stage: UpdateInstallStage.idle,
        message: 'Загрузка отменена.',
      );
      onProgress(cancelledState);
      return cancelledState;
    } catch (error) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (partFile.existsSync()) await partFile.delete();
      } catch (_) {}
      if (_cancelled) {
        const cancelledState = UpdateInstallState(
          stage: UpdateInstallStage.idle,
          message: 'Загрузка отменена.',
        );
        onProgress(cancelledState);
        return cancelledState;
      }
      final errState = UpdateInstallState(
        stage: UpdateInstallStage.error,
        version: versionLabel,
        errorMessage: _formatError(error),
      );
      onProgress(errState);
      return errState;
    } finally {
      if (identical(_activeClient, client)) {
        _activeClient = null;
      }
      client.close();
    }
  }

  Future<UpdateInstallState> installDownloadedFile(
    File file,
    UpdateCheckResult update,
  ) async {
    final versionLabel = update.latestVersion?.toString() ?? 'новой версии';
    if (installHandler != null) {
      return installHandler!(file, update);
    }

    if (!file.existsSync()) {
      return UpdateInstallState(
        stage: UpdateInstallStage.error,
        version: versionLabel,
        errorMessage: 'Скачанный файл обновления не найден.',
      );
    }

    if (Platform.isAndroid) {
      return _installAndroidApk(file, versionLabel);
    }
    if (Platform.isWindows) {
      return _installWindows(file, versionLabel);
    }
    return _openUnixPackage(file, versionLabel);
  }

  Future<UpdateInstallState> _installAndroidApk(
    File file,
    String versionLabel,
  ) async {
    try {
      final allowed =
          await _androidChannel.invokeMethod<bool>(
            'canRequestPackageInstalls',
          ) ??
          true;
      if (!allowed) {
        return UpdateInstallState(
          stage: UpdateInstallStage.needsPermission,
          version: versionLabel,
          downloadedFilePath: file.path,
          message:
              'Разрешите OpenDeck Music установку обновлений из этого источника, затем нажмите «Установить APK».',
        );
      }

      await _androidChannel.invokeMethod<bool>('installApk', <String, String>{
        'path': file.path,
      });

      return UpdateInstallState(
        stage: UpdateInstallStage.readyToOpen,
        version: versionLabel,
        downloadedFilePath: file.path,
        message: 'Открыт системный установщик Android для версии $versionLabel.',
      );
    } on PlatformException catch (e) {
      if (e.code == 'NEEDS_PERMISSION') {
        return UpdateInstallState(
          stage: UpdateInstallStage.needsPermission,
          version: versionLabel,
          downloadedFilePath: file.path,
          message:
              'Требуется разрешение на установку приложений из OpenDeck Music.',
        );
      }
      return UpdateInstallState(
        stage: UpdateInstallStage.error,
        version: versionLabel,
        downloadedFilePath: file.path,
        errorMessage: 'Не удалось запустить установщик APK: ${e.message ?? e.code}',
      );
    }
  }

  Future<UpdateInstallState> _installWindows(
    File file,
    String versionLabel,
  ) async {
    final lower = file.path.toLowerCase();
    if (lower.endsWith('.zip')) {
      return _applyWindowsPortableZip(file, versionLabel);
    }

    try {
      if (lower.endsWith('.msix')) {
        await Process.start(
          'cmd',
          <String>['/c', 'start', '', file.path],
          mode: ProcessStartMode.detached,
        );
      } else {
        await Process.start(
          file.path,
          const <String>[],
          mode: ProcessStartMode.detached,
        );
      }
      return UpdateInstallState(
        stage: UpdateInstallStage.readyToOpen,
        version: versionLabel,
        downloadedFilePath: file.path,
        message: 'Установщик $versionLabel запущен.',
      );
    } catch (error) {
      return UpdateInstallState(
        stage: UpdateInstallStage.error,
        version: versionLabel,
        downloadedFilePath: file.path,
        errorMessage: 'Не удалось запустить установщик: $error',
      );
    }
  }

  Future<UpdateInstallState> _applyWindowsPortableZip(
    File zipFile,
    String versionLabel,
  ) async {
    final exeFile = File(Platform.resolvedExecutable);
    final appDir = exeFile.parent;
    final exeName = exeFile.uri.pathSegments.last;

    // Verify we can write into the current application directory before
    // extracting and launching the self-update helper.
    try {
      final probe = File(
        '${appDir.path}${Platform.pathSeparator}.opendeck_write_probe',
      );
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
    } catch (_) {
      return UpdateInstallState(
        stage: UpdateInstallStage.readyToOpen,
        version: versionLabel,
        downloadedFilePath: zipFile.path,
        message:
            'Папка приложения защищена от записи. Архив скачан: ${zipFile.path}',
      );
    }

    final stagingRoot = Directory(
      '${zipFile.parent.path}${Platform.pathSeparator}staging_${DateTime.now().millisecondsSinceEpoch}',
    );
    final payloadDir = Directory(
      '${stagingRoot.path}${Platform.pathSeparator}payload',
    );
    String extractedRootPath;
    try {
      await payloadDir.create(recursive: true);

      extractedRootPath = await Isolate.run<String>(() async {
        final bytes = await zipFile.readAsBytes();
        final archive = ZipDecoder().decodeBytes(bytes, verify: true);
        final rootPrefix = payloadDir.absolute.path;
        for (final entry in archive) {
          if (entry.isSymbolicLink) continue;
          final safeRel = entry.name.replaceAll('\\', '/');
          final segments = safeRel.split('/');
          if (safeRel.startsWith('/') ||
              safeRel.contains(':') ||
              segments.any((s) => s == '..')) {
            continue;
          }
          final outPath =
              '$rootPrefix${Platform.pathSeparator}${safeRel.replaceAll('/', Platform.pathSeparator)}';
          if (entry.isFile) {
            final outFile = File(outPath);
            await outFile.parent.create(recursive: true);
            await outFile.writeAsBytes(entry.content as List<int>, flush: true);
          } else {
            await Directory(outPath).create(recursive: true);
          }
        }

        // If archive wraps everything inside a single folder (e.g. OpenDeckMusic-x64/),
        // unwrap it so files copy directly onto the app directory.
        final children = payloadDir.listSync();
        if (children.length == 1 && children.first is Directory) {
          return (children.first as Directory).path;
        }
        return payloadDir.path;
      });

      final expectedExe = File(
        '$extractedRootPath${Platform.pathSeparator}$exeName',
      );
      if (!expectedExe.existsSync()) {
        throw FormatException(
          'В архиве обновления не найден исполняемый файл $exeName.',
        );
      }
    } catch (error) {
      try {
        if (stagingRoot.existsSync()) {
          await stagingRoot.delete(recursive: true);
        }
      } catch (_) {}
      return UpdateInstallState(
        stage: UpdateInstallStage.error,
        version: versionLabel,
        downloadedFilePath: zipFile.path,
        errorMessage: 'Не удалось распаковать архив обновления: $error',
      );
    }

    String psQuote(String s) => "'${s.replaceAll("'", "''")}'";
    final scriptLines = <String>[
      r'$ErrorActionPreference = "Stop"',
      '\$targetPid = $pid',
      '\$sourceDir = ${psQuote(extractedRootPath)}',
      '\$appDir = ${psQuote(appDir.path)}',
      '\$exeName = ${psQuote(exeName)}',
      '\$stagingRoot = ${psQuote(stagingRoot.path)}',
      r'$logFile = Join-Path $env:TEMP "opendeck_self_update.log"',
      r'function Log($msg) { Add-Content -LiteralPath $logFile -Value ("[" + (Get-Date -Format "s") + "] " + $msg) -Encoding UTF8 }',
      r'Log "Waiting for PID $targetPid to exit..."',
      r'for ($i = 0; $i -lt 120; $i++) {',
      r'  if (-not (Get-Process -Id $targetPid -ErrorAction SilentlyContinue)) { break }',
      r'  Start-Sleep -Milliseconds 250',
      r'}',
      r'Start-Sleep -Milliseconds 350',
      r'$copied = $false',
      r'for ($attempt = 1; $attempt -le 12; $attempt++) {',
      r'  try {',
      r'    Get-ChildItem -LiteralPath $sourceDir -Force | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $appDir -Recurse -Force }',
      r'    $copied = $true',
      r'    break',
      r'  } catch {',
      r'    Log "Copy attempt $attempt failed: $_"',
      r'    Start-Sleep -Milliseconds 400',
      r'  }',
      r'}',
      r'if ($copied) {',
      r'  Log "Files updated successfully. Launching $exeName"',
      r'  $exePath = Join-Path $appDir $exeName',
      r'  if (Test-Path -LiteralPath $exePath) {',
      r'    Start-Process -FilePath $exePath -WorkingDirectory $appDir',
      r'  }',
      r'} else {',
      r'  Log "Failed to apply update after retries."',
      r'}',
      r'Start-Sleep -Milliseconds 800',
      r'Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue',
    ];

    final scriptFile = File(
      '${stagingRoot.path}${Platform.pathSeparator}apply_update.ps1',
    );
    final bom = const <int>[0xEF, 0xBB, 0xBF];
    final body = utf8.encode('${scriptLines.join('\r\n')}\r\n');
    await scriptFile.writeAsBytes(<int>[...bom, ...body], flush: true);

    await Process.start(
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptFile.path,
      ],
      mode: ProcessStartMode.detached,
    );

    final state = UpdateInstallState(
      stage: UpdateInstallStage.installing,
      version: versionLabel,
      downloadedFilePath: zipFile.path,
      message: 'Применяю обновление $versionLabel и перезапускаю OpenDeck…',
    );

    // Give PowerShell helper a brief moment to initialize before closing app.
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (exitApp != null) {
        unawaited(exitApp!());
      } else {
        exit(0);
      }
    });

    return state;
  }

  Future<UpdateInstallState> _openUnixPackage(
    File file,
    String versionLabel,
  ) async {
    try {
      if (Platform.isLinux && file.path.toLowerCase().endsWith('.appimage')) {
        await Process.run('chmod', <String>['+x', file.path]);
      }
      if (Platform.isMacOS) {
        await Process.start(
          'open',
          <String>[file.path],
          mode: ProcessStartMode.detached,
        );
      } else if (Platform.isLinux) {
        await Process.start(
          'xdg-open',
          <String>[file.path],
          mode: ProcessStartMode.detached,
        );
      }
      return UpdateInstallState(
        stage: UpdateInstallStage.readyToOpen,
        version: versionLabel,
        downloadedFilePath: file.path,
        message: 'Открыт файл обновления $versionLabel.',
      );
    } catch (error) {
      return UpdateInstallState(
        stage: UpdateInstallStage.readyToOpen,
        version: versionLabel,
        downloadedFilePath: file.path,
        message: 'Обновление скачано: ${file.path} ($error)',
      );
    }
  }
}
