import 'dart:async';
import 'dart:io';

/// Ephemeral RFC 8252 localhost OAuth loopback receiver (`http://127.0.0.1:<port>/callback`)
/// used on Windows, macOS, and Linux for PKCE authorization redirects.
class LoopbackOAuthServer {
  LoopbackOAuthServer._(this._server);

  final HttpServer _server;
  bool _closed = false;

  int get port => _server.port;

  Uri get redirectUri => Uri.parse('http://127.0.0.1:${_server.port}/callback');

  static const int defaultPreferredPort = 43821;

  static Future<LoopbackOAuthServer> start({
    int preferredPort = defaultPreferredPort,
  }) async {
    try {
      final server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        preferredPort,
      );
      return LoopbackOAuthServer._(server);
    } on SocketException {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      return LoopbackOAuthServer._(server);
    }
  }

  /// Waits for a single OAuth callback request on `/callback` and always closes
  /// the listening socket afterwards (zero leaked ports).
  Future<Uri?> waitForCallback({
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final completer = Completer<Uri?>();
    late final StreamSubscription<HttpRequest> sub;

    sub = _server.listen(
      (HttpRequest request) async {
        if (request.uri.path != '/callback') {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('Not Found');
          await request.response.close();
          return;
        }

        final callbackUri = Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: _server.port,
          path: request.uri.path,
          query: request.uri.query,
        );

        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(
            '<!doctype html><html><head><meta charset="utf-8">'
            '<title>OpenDeck Music</title>'
            '<style>body{font-family:system-ui,sans-serif;background:#0E0F12;'
            'color:#F5F6F8;display:flex;align-items:center;justify-content:center;'
            'height:100vh;margin:0}main{text-align:center;padding:32px;'
            'background:#16181D;border:1px solid #282C36;border-radius:16px}</style>'
            '</head><body><main><h2>Авторизация завершена</h2>'
            '<p>Можно закрыть эту вкладку и вернуться в OpenDeck Music.</p>'
            '</main></body></html>',
          );
        await request.response.close();

        if (!completer.isCompleted) {
          completer.complete(callbackUri);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );

    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } finally {
      await sub.cancel();
      await close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server.close(force: true);
  }
}
