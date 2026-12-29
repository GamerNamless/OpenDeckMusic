import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';

import '../di/kernel_provider.dart';
import '../logging/app_logger.dart';
import 'update_checker.dart';

/// Immutable snapshot of the system update checker module state.
@immutable
class SystemUpdateState {
  const SystemUpdateState({
    this.isChecking = false,
    this.lastResult,
    this.lastCheckedAt,
    this.autoCheckOnStart = true,
    this.checkIntervalHours = 12,
    this.repositorySlug = 'GamerNamless/OpenDeckMusic',
  });

  final bool isChecking;
  final UpdateCheckResult? lastResult;
  final DateTime? lastCheckedAt;
  final bool autoCheckOnStart;
  final int checkIntervalHours;
  final String repositorySlug;

  bool get hasUpdate => lastResult?.status == UpdateStatus.updateAvailable;

  SystemUpdateState copyWith({
    bool? isChecking,
    UpdateCheckResult? lastResult,
    DateTime? lastCheckedAt,
    bool? autoCheckOnStart,
    int? checkIntervalHours,
    String? repositorySlug,
  }) {
    return SystemUpdateState(
      isChecking: isChecking ?? this.isChecking,
      lastResult: lastResult ?? this.lastResult,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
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
  }) : state = ValueNotifier<SystemUpdateState>(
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

  final ValueNotifier<SystemUpdateState> state;
  bool _disposed = false;
  Future<UpdateCheckResult>? _inFlight;

  Future<UpdateCheckResult> checkForUpdates({bool manual = false}) {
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
    try {
      final checker = UpdateChecker(
        repositorySlug: repositorySlug,
        currentVersion: UpdateChecker.currentAppVersion,
        httpClient: httpClient,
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
      if (!_disposed) {
        final fallback = UpdateCheckResult(
          status: UpdateStatus.error,
          currentVersion: UpdateChecker.currentAppVersion,
          message: 'Ошибка проверки обновлений: $error',
        );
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
      return state.value.lastResult!;
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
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
    );

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<SystemUpdateService>(serviceName, service);
      if (allowBackgroundAutoCheck && autoCheckOnStart) {
        ctx.trackTimer(
          Timer(const Duration(seconds: 2), () {
            unawaited(service.checkForUpdates(manual: false));
          }),
        );
        ctx.trackTimer(
          Timer.periodic(Duration(hours: checkIntervalHours), (_) {
            unawaited(service.checkForUpdates(manual: false));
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
    if (service == null) {
      return const SystemUpdateState(autoCheckOnStart: false);
    }

    _bound = service.state;
    _listener = () {
      if (ref.mounted) {
        state = service.state.value;
      }
    };
    _bound!.addListener(_listener!);
    return service.state.value;
  }

  void _unbind() {
    if (_bound != null && _listener != null) {
      _bound!.removeListener(_listener!);
    }
    _bound = null;
    _listener = null;
  }

  Future<UpdateCheckResult?> checkNow() async {
    final kernel = ref.read(kernelProvider).value;
    final service = kernel?.context.tryGet<SystemUpdateService>(
      SystemUpdatePlugin.serviceName,
    );
    if (service == null) return null;
    return service.checkForUpdates(manual: true);
  }
}

final systemUpdateControllerProvider =
    NotifierProvider<SystemUpdateController, SystemUpdateState>(
      SystemUpdateController.new,
    );
