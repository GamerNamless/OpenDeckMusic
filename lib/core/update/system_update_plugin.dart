import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';

import '../di/kernel_provider.dart';
import '../logging/app_logger.dart';
import '../system/network_proxy_plugin.dart';
import 'update_checker.dart';
import 'update_installer.dart';

/// Immutable snapshot of the system update checker module state.
@immutable
class SystemUpdateState {
  const SystemUpdateState({
    this.isChecking = false,
    this.lastResult,
    this.lastCheckedAt,
    this.installState = const UpdateInstallState(),
    this.autoCheckOnStart = true,
    this.checkIntervalHours = 12,
    this.repositorySlug = 'GamerNamless/OpenDeckMusic',
  });

  final bool isChecking;
  final UpdateCheckResult? lastResult;
  final DateTime? lastCheckedAt;
  final UpdateInstallState installState;
  final bool autoCheckOnStart;
  final int checkIntervalHours;
  final String repositorySlug;

  bool get hasUpdate => lastResult?.status == UpdateStatus.updateAvailable;

  SystemUpdateState copyWith({
    bool? isChecking,
    UpdateCheckResult? lastResult,
    DateTime? lastCheckedAt,
    UpdateInstallState? installState,
    bool? autoCheckOnStart,
    int? checkIntervalHours,
    String? repositorySlug,
  }) {
    return SystemUpdateState(
      isChecking: isChecking ?? this.isChecking,
      lastResult: lastResult ?? this.lastResult,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      installState: installState ?? this.installState,
      autoCheckOnStart: autoCheckOnStart ?? this.autoCheckOnStart,
      checkIntervalHours: checkIntervalHours ?? this.checkIntervalHours,
      repositorySlug: repositorySlug ?? this.repositorySlug,
    );
  }
}

/// Service exposed on [AppContext] by [SystemUpdatePlugin] (`system:update_checker`).
class SystemUpdateService {
  SystemUpdateService({
    required this.repositorySlug,
    required this.autoCheckOnStart,
    required this.checkIntervalHours,
    this.logHub,
    this.httpClient,
    this.context,
    UpdateInstaller? installer,
  }) : installer = installer ?? UpdateInstaller(),
       state = ValueNotifier<SystemUpdateState>(
         SystemUpdateState(
           autoCheckOnStart: autoCheckOnStart,
           checkIntervalHours: checkIntervalHours,
           repositorySlug: repositorySlug,
         ),
       );

  final String repositorySlug;
  final bool autoCheckOnStart;
  final int checkIntervalHours;
  final AppLogHub? logHub;
  final http.Client? httpClient;
  final AppContext? context;
  final UpdateInstaller installer;

  final ValueNotifier<SystemUpdateState> state;
  bool _disposed = false;
  Future<UpdateCheckResult>? _inFlight;
  Future<UpdateInstallState>? _installInFlight;

  bool get isDisposed => _disposed;

  Future<UpdateCheckResult> checkForUpdates({
    bool manual = false,
    bool skipIfFresh = false,
  }) {
    if (skipIfFresh && !manual) {
      final lastAt = state.value.lastCheckedAt;
      if (lastAt != null &&
          DateTime.now().difference(lastAt) <
              Duration(hours: checkIntervalHours) &&
          state.value.lastResult != null) {
        return Future<UpdateCheckResult>.value(state.value.lastResult!);
      }
    }
    if (_inFlight != null) return _inFlight!;
    final future = _runCheck(manual: manual);
    _inFlight = future;
    future.whenComplete(() => _inFlight = null);
    return future;
  }

  Future<UpdateCheckResult> _runCheck({required bool manual}) async {
    if (_disposed) {
      return UpdateCheckResult(
        status: UpdateStatus.offline,
        currentVersion: UpdateChecker.currentAppVersion,
        message: 'Модуль обновлений остановлен.',
      );
    }

    state.value = state.value.copyWith(isChecking: true);
    http.Client? ownedPolicyClient;
    try {
      final policy = context?.tryGet<NetworkPolicyService>(
        NetworkPolicyService.serviceName,
      );
      ownedPolicyClient = httpClient == null
          ? policy?.createPackageHttpClient()
          : null;
      final checker = UpdateChecker(
        repositorySlug: repositorySlug,
        currentVersion: UpdateChecker.currentAppVersion,
        httpClient: httpClient ?? ownedPolicyClient,
      );
      final result = await checker.checkForUpdates();
      if (_disposed) return result;

      state.value = state.value.copyWith(
        isChecking: false,
        lastResult: result,
        lastCheckedAt: DateTime.now(),
      );

      final logMsg =
          result.message ??
          'Проверка обновлений завершена (${result.status.name})';
      if (result.status == UpdateStatus.updateAvailable) {
        logHub?.info(
          'Updates',
          'Доступно обновление ${result.latestVersion}: ${result.downloadUrl ?? result.releasePageUrl ?? ''}',
        );
        context?.emit('system:update:available', result);
      } else if (manual || result.status == UpdateStatus.error) {
        logHub?.info('Updates', logMsg);
      }
      return result;
    } catch (error, stack) {
      final fallback = UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: UpdateChecker.currentAppVersion,
        message: 'Ошибка проверки обновлений: $error',
      );
      if (!_disposed) {
        state.value = state.value.copyWith(
          isChecking: false,
          lastResult: fallback,
          lastCheckedAt: DateTime.now(),
        );
      }
      logHub?.error(
        'Updates',
        'Ошибка проверки обновлений',
        error: error,
        stackTrace: stack,
      );
      return fallback;
    } finally {
      ownedPolicyClient?.close();
    }
  }

  Future<UpdateInstallState> downloadAndInstallUpdate({
    UpdateCheckResult? target,
    bool autoInstall = true,
  }) {
    if (_installInFlight != null) return _installInFlight!;
    final update = target ?? state.value.lastResult;
    if (update == null || update.status != UpdateStatus.updateAvailable) {
      return Future<UpdateInstallState>.value(
        const UpdateInstallState(
          stage: UpdateInstallStage.error,
          errorMessage: 'Нет доступного обновления для скачивания.',
        ),
      );
    }
    final future = installer.downloadAndInstall(
      update,
      autoInstall: autoInstall,
      onProgress: (next) {
        if (!_disposed) {
          state.value = state.value.copyWith(installState: next);
        }
      },
    );
    _installInFlight = future;
    future.whenComplete(() => _installInFlight = null);
    return future;
  }

  Future<UpdateInstallState> retryInstallDownloaded() async {
    final path = state.value.installState.downloadedFilePath;
    final update = state.value.lastResult;
    if (path == null || update == null) {
      return downloadAndInstallUpdate();
    }
    final next = await installer.installDownloadedFile(
      File(path),
      update,
    );
    if (!_disposed) {
      state.value = state.value.copyWith(installState: next);
    }
    return next;
  }

  Future<bool> openInstallPermissionSettings() =>
      installer.openInstallPermissionSettings();

  void cancelUpdateDownload() {
    installer.cancel();
  }

  void resetInstallState() {
    if (!_disposed && !state.value.installState.isBusy) {
      state.value = state.value.copyWith(
        installState: const UpdateInstallState(),
      );
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    installer.cancel();
    state.dispose();
  }
}

/// Kernel system module (`system:update_checker`) providing automatic startup &
/// periodic GitHub release checks with reversible LIFO lifecycle cleanup.
class SystemUpdatePlugin implements Plugin {
  SystemUpdatePlugin({
    this.logHub,
    this.httpClient,
    this.allowBackgroundAutoCheck = false,
  });

  static const pluginId = 'system:update_checker';
  static const serviceName = 'system:update_checker';

  final AppLogHub? logHub;
  final http.Client? httpClient;
  final bool allowBackgroundAutoCheck;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final autoCheckOnStart = ctx.configValue<bool>('autoCheckOnStart', true)!;
    final checkIntervalHours =
        (ctx.configValue<int>('checkIntervalHours', 12) ?? 12).clamp(1, 168);
    final repositorySlug = ctx.configValue<String>(
      'repositorySlug',
      'GamerNamless/OpenDeckMusic',
    )!;

    final service = SystemUpdateService(
      repositorySlug: repositorySlug,
      autoCheckOnStart: autoCheckOnStart,
      checkIntervalHours: checkIntervalHours,
      logHub: logHub,
      httpClient: httpClient,
      context: ctx,
      installer: UpdateInstaller(
        httpClientFactory: httpClient != null
            ? null
            : () =>
                  ctx
                      .tryGet<NetworkPolicyService>(
                        NetworkPolicyService.serviceName,
                      )
                      ?.createPackageHttpClient() ??
                  http.Client(),
      ),
    );

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<SystemUpdateService>(serviceName, service);
      if (allowBackgroundAutoCheck && autoCheckOnStart) {
        ctx.trackTimer(
          Timer(const Duration(seconds: 2), () {
            unawaited(service.checkForUpdates(manual: false, skipIfFresh: true));
          }),
        );
        ctx.trackTimer(
          Timer.periodic(Duration(hours: checkIntervalHours), (_) {
            unawaited(service.checkForUpdates(manual: false, skipIfFresh: false));
          }),
        );
      }
    });
  }

  @override
  Future<void> dispose() async {}
}

/// Optional HTTP client override for [SystemUpdatePlugin] in tests.
final updateHttpClientProvider = Provider<http.Client?>((ref) => null);

/// Enabled in `main.dart` so real app runs background update checks without
/// triggering network requests inside headless widget tests.
final allowAutoUpdateCheckProvider = Provider<bool>((ref) => false);

/// Live state of the mounted `system:update_checker` kernel module.
class SystemUpdateController extends Notifier<SystemUpdateState> {
  SystemUpdateService? _boundService;
  ValueListenable<SystemUpdateState>? _bound;
  VoidCallback? _listener;

  @override
  SystemUpdateState build() {
    ref.onDispose(_unbind);
    final kernelAsync = ref.watch(kernelProvider);
    final service = kernelAsync.value?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    _unbind();
    if (service == null || service.isDisposed) {
      return const SystemUpdateState(autoCheckOnStart: false);
    }

    _boundService = service;
    _bound = service.state;
    _listener = () {
      if (ref.mounted && !service.isDisposed) {
        state = service.state.value;
      }
    };
    _bound!.addListener(_listener!);
    return service.state.value;
  }

  void _unbind() {
    try {
      if (_bound != null &&
          _listener != null &&
          _boundService?.isDisposed != true) {
        _bound!.removeListener(_listener!);
      }
    } catch (_) {
    } finally {
      _boundService = null;
      _bound = null;
      _listener = null;
    }
  }

  Future<UpdateCheckResult?> checkNow() async {
    final kernel = ref.read(kernelProvider).value;
    final service = kernel?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    if (service == null) return null;
    return service.checkForUpdates(manual: true);
  }

  Future<UpdateInstallState?> downloadAndInstall() async {
    final kernel = ref.read(kernelProvider).value;
    final service = kernel?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    if (service == null) return null;
    return service.downloadAndInstallUpdate();
  }

  Future<UpdateInstallState?> retryInstallDownloaded() async {
    final kernel = ref.read(kernelProvider).value;
    final service = kernel?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    if (service == null) return null;
    return service.retryInstallDownloaded();
  }

  Future<void> openInstallPermissionSettings() async {
    final kernel = ref.read(kernelProvider).value;
    final service = kernel?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    await service?.openInstallPermissionSettings();
  }

  void cancelDownload() {
    final kernel = ref.read(kernelProvider).value;
    final service = kernel?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    service?.cancelUpdateDownload();
  }
}

final systemUpdateControllerProvider =
    NotifierProvider<SystemUpdateController, SystemUpdateState>(
      SystemUpdateController.new,
    );
