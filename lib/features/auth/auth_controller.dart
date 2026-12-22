import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';

/// UI-safe view model of a mounted [MusicSource] plugin's connection state.
/// Intentionally contains zero credentials or token strings.
@immutable
class AuthServiceStatus {
  const AuthServiceStatus({
    required this.sourceId,
    required this.displayName,
    required this.capabilities,
    required this.isConnected,
    required this.isLocalOnly,
    this.isBusy = false,
    this.errorMessage,
  });

  final String sourceId;
  final String displayName;
  final Set<PluginCapability> capabilities;
  final bool isConnected;
  final bool isLocalOnly;
  final bool isBusy;
  final String? errorMessage;

  AuthServiceStatus copyWith({
    bool? isConnected,
    bool? isBusy,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuthServiceStatus(
      sourceId: sourceId,
      displayName: displayName,
      capabilities: capabilities,
      isConnected: isConnected ?? this.isConnected,
      isLocalOnly: isLocalOnly,
      isBusy: isBusy ?? this.isBusy,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages authentication lifecycle across ALL dynamically mounted [MusicSource]
/// plugins without hardcoding any specific streaming service.
class AuthController extends AsyncNotifier<List<AuthServiceStatus>> {
  @override
  Future<List<AuthServiceStatus>> build() async {
    final kernel = await ref.watch(kernelProvider.future);
    return _readStatuses(kernel.context);
  }

  Future<List<AuthServiceStatus>> _readStatuses(
    dynamic appContext,
  ) async {
    final catalog = MusicSourceCatalog(appContext);
    final statuses = <AuthServiceStatus>[];

    for (final source in catalog.sources) {
      var connected = false;
      try {
        connected = await source.isAuthenticated();
      } catch (_) {
        connected = false;
      }

      statuses.add(
        AuthServiceStatus(
          sourceId: source.id,
          displayName: source.displayName,
          capabilities: source.capabilities,
          isConnected: connected,
          isLocalOnly: source.capabilities.contains(
            PluginCapability.localFiles,
          ),
        ),
      );
    }

    return List<AuthServiceStatus>.unmodifiable(statuses);
  }

  Future<void> refresh() async {
    final kernel = await ref.read(kernelProvider.future);
    state = AsyncData(await _readStatuses(kernel.context));
  }

  Future<void> connect(String sourceId, AuthPresenter presenter) async {
    final kernel = await ref.read(kernelProvider.future);
    final source = MusicSourceCatalog(kernel.context).findById(sourceId);
    if (source == null) return;

    _patchStatus(sourceId, (item) => item.copyWith(isBusy: true, clearError: true));
    try {
      await source.authenticate(presenter);
      final connected = await source.isAuthenticated();
      _patchStatus(
        sourceId,
        (item) => item.copyWith(
          isConnected: connected,
          isBusy: false,
          clearError: true,
        ),
      );
    } catch (error, stack) {
      final sanitized = _sanitizeError(error);
      ref.read(appLogHubProvider).error(
        'Auth',
        'Ошибка подключения "$sourceId": $sanitized',
        stackTrace: stack,
      );
      _patchStatus(
        sourceId,
        (item) => item.copyWith(
          isBusy: false,
          errorMessage: sanitized,
        ),
      );
    }
  }

  Future<void> disconnect(String sourceId) async {
    final kernel = await ref.read(kernelProvider.future);
    final source = MusicSourceCatalog(kernel.context).findById(sourceId);
    if (source == null) return;

    _patchStatus(sourceId, (item) => item.copyWith(isBusy: true, clearError: true));
    try {
      await source.logout();
      final connected = await source.isAuthenticated();
      _patchStatus(
        sourceId,
        (item) => item.copyWith(
          isConnected: connected,
          isBusy: false,
          clearError: true,
        ),
      );
    } catch (error, stack) {
      final sanitized = _sanitizeError(error);
      ref.read(appLogHubProvider).error(
        'Auth',
        'Ошибка подключения "$sourceId": $sanitized',
        stackTrace: stack,
      );
      _patchStatus(
        sourceId,
        (item) => item.copyWith(
          isBusy: false,
          errorMessage: sanitized,
        ),
      );
    }
  }

  void _patchStatus(
    String sourceId,
    AuthServiceStatus Function(AuthServiceStatus) update,
  ) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData(
      List<AuthServiceStatus>.unmodifiable([
        for (final item in current)
          if (item.sourceId == sourceId) update(item) else item,
      ]),
    );
  }

  static String _sanitizeError(Object error) {
    final raw = error.toString();
    // Ensure accidental token fragments in URLs are never surfaced to UI/logs.
    return raw.replaceAll(
      RegExp(r'(access_token|refresh_token|code|cookie)=[^&\s]+', caseSensitive: false),
      r'$1=[REDACTED]',
    );
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, List<AuthServiceStatus>>(
      AuthController.new,
    );
