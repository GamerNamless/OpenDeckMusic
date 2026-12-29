import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:opendeck_kernel/kernel.dart';

import '../di/kernel_provider.dart';

@immutable
class NetworkPolicyState {
  const NetworkPolicyState({
    this.proxyUrl = '',
    this.dataSaver = false,
    this.retryAttempts = 3,
  });

  final String proxyUrl;
  final bool dataSaver;
  final int retryAttempts;

  bool get hasProxy => proxyUrl.trim().isNotEmpty;
}

/// Network policy & proxy module (`system:network_proxy`).
class NetworkPolicyService {
  NetworkPolicyService({
    required this.proxyUrl,
    required this.dataSaver,
    required this.retryAttempts,
  }) : state = ValueNotifier<NetworkPolicyState>(
         NetworkPolicyState(
           proxyUrl: proxyUrl,
           dataSaver: dataSaver,
           retryAttempts: retryAttempts,
         ),
       );

  static const serviceName = 'system:network_proxy';

  final String proxyUrl;
  final bool dataSaver;
  final int retryAttempts;
  final ValueNotifier<NetworkPolicyState> state;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Parses & normalizes a user-supplied HTTP/HTTPS proxy string such as
  /// `http://127.0.0.1:8080/`, `HTTP://user:pass@proxy.local:3128`, or
  /// `127.0.0.1:8080`. Returns `null` when empty or malformed.
  static ({String host, int port, String? username, String? password})?
  parseProxyEndpoint(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final withScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed)
        ? trimmed
        : 'http://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.trim().isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final port = uri.hasPort ? uri.port : (scheme == 'https' ? 443 : 8080);
    if (port <= 0 || port > 65535) return null;

    String? username;
    String? password;
    if (uri.userInfo.isNotEmpty) {
      final colon = uri.userInfo.indexOf(':');
      if (colon >= 0) {
        username = Uri.decodeComponent(uri.userInfo.substring(0, colon));
        password = Uri.decodeComponent(uri.userInfo.substring(colon + 1));
      } else {
        username = Uri.decodeComponent(uri.userInfo);
        password = '';
      }
    }
    return (
      host: uri.host.trim(),
      port: port,
      username: username,
      password: password,
    );
  }

  /// Creates an [HttpClient] configured with the user's proxy if valid.
  HttpClient createHttpClient() {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 8);
    final parsed = parseProxyEndpoint(proxyUrl);
    if (parsed != null) {
      final hostForDirective = parsed.host.contains(':')
          ? '[${parsed.host}]'
          : parsed.host;
      if (parsed.username != null) {
        client.addProxyCredentials(
          parsed.host,
          parsed.port,
          '',
          HttpClientBasicCredentials(parsed.username!, parsed.password ?? ''),
        );
      }
      client.findProxy = (_) =>
          'PROXY $hostForDirective:${parsed.port}; DIRECT';
    }
    return client;
  }

  /// Creates a `package:http` [http.Client] honoring the configured proxy.
  http.Client createPackageHttpClient() => IOClient(createHttpClient());

  /// Executes an HTTP GET with bounded retries and short backoff.
  Future<http.Response> getWithRetry(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final client = createPackageHttpClient();
    try {
      Object? lastError;
      for (var attempt = 0; attempt < retryAttempts; attempt++) {
        try {
          return await client.get(uri, headers: headers).timeout(timeout);
        } catch (err) {
          lastError = err;
          if (attempt + 1 < retryAttempts) {
            await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
          }
        }
      }
      throw lastError ?? StateError('Network request failed');
    } finally {
      client.close();
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    state.dispose();
  }
}

class NetworkPolicyPlugin implements Plugin {
  const NetworkPolicyPlugin();

  static const pluginId = 'system:network_proxy';
  static const serviceName = NetworkPolicyService.serviceName;
  static const httpClientFactoryServiceName = 'system:http_client_factory';

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final proxyUrl = ctx.configValue<String>('proxyUrl', '') ?? '';
    final dataSaver = ctx.configValue<bool>('dataSaver', false) ?? false;
    final retryAttempts =
        (ctx.configValue<int>('retryAttempts', 3) ?? 3).clamp(1, 5);

    final service = NetworkPolicyService(
      proxyUrl: proxyUrl,
      dataSaver: dataSaver,
      retryAttempts: retryAttempts,
    );
    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<NetworkPolicyService>(serviceName, service);
      ctx.provide<http.Client Function()>(
        httpClientFactoryServiceName,
        service.createPackageHttpClient,
      );
    });
  }

  @override
  Future<void> dispose() async {}
}

class NetworkPolicyController extends Notifier<NetworkPolicyState> {
  NetworkPolicyService? _boundService;
  ValueListenable<NetworkPolicyState>? _bound;
  VoidCallback? _listener;

  @override
  NetworkPolicyState build() {
    ref.onDispose(_unbind);
    final service = ref
        .watch(kernelProvider)
        .value
        ?.context
        .tryGet<NetworkPolicyService>(NetworkPolicyService.serviceName);
    _unbind();
    if (service == null || service.isDisposed) {
      return const NetworkPolicyState();
    }
    _boundService = service;
    _bound = service.state;
    _listener = () {
      if (ref.mounted && !service.isDisposed) state = service.state.value;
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
}

final networkPolicyControllerProvider =
    NotifierProvider<NetworkPolicyController, NetworkPolicyState>(
      NetworkPolicyController.new,
    );
