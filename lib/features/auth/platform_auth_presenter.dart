import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'loopback_oauth_server.dart';

/// Platform-adaptive [AuthPresenter]:
/// - Android / iOS: embedded [WebViewWidget] intercepting redirect URI / cookies.
/// - Windows / macOS / Linux: system browser + RFC 8252 localhost loopback server
///   (for Spotify PKCE) or browser + secure paste dialog (for Yandex / YouTube cookies).
class PlatformAuthPresenter implements AuthPresenter {
  PlatformAuthPresenter(this._context);

  final BuildContext _context;

  bool get _supportsEmbeddedWebView =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<AuthResult?> presentAuth(AuthRequest request) {
    if (_supportsEmbeddedWebView) {
      return Navigator.of(_context).push<AuthResult?>(
        MaterialPageRoute<AuthResult?>(
          builder: (_) => _MobileOAuthWebViewPage(request: request),
        ),
      );
    }
    return _presentDesktopAuth(request);
  }

  Future<AuthResult?> _presentDesktopAuth(AuthRequest request) async {
    if (request.redirectUriPrefix.startsWith('http://127.0.0.1')) {
      final server = await LoopbackOAuthServer.start();
      final resolvedRedirect = server.redirectUri.toString();
      final updatedParams = Map<String, String>.from(
        request.authorizationUrl.queryParameters,
      )..['redirect_uri'] = resolvedRedirect;
      final launchUri = request.authorizationUrl.replace(
        queryParameters: updatedParams,
      );

      await launchUrl(launchUri, mode: LaunchMode.externalApplication);

      final callbackFuture = server.waitForCallback();
      if (!_context.mounted) {
        await server.close();
        return null;
      }

      Uri? callbackUri;
      final dialogClosed = Completer<void>();
      unawaited(
        showDialog<void>(
          context: _context,
          barrierDismissible: false,
          builder: (dialogCtx) => AlertDialog(
            title: const Text('Ожидание авторизации в браузере'),
            content: const Text(
              'Завершите вход в открывшемся окне браузера — приложение '
              'автоматически получит OAuth-код через локальный callback.',
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await server.close();
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                },
                child: const Text('Отмена'),
              ),
            ],
          ),
        ).whenComplete(() {
          if (!dialogClosed.isCompleted) dialogClosed.complete();
        }),
      );

      try {
        callbackUri = await callbackFuture;
      } finally {
        if (!dialogClosed.isCompleted && _context.mounted) {
          Navigator.of(_context, rootNavigator: true).pop();
        }
      }

      if (callbackUri == null) return null;
      return AuthResult(
        callbackUri: callbackUri,
        resolvedRedirectUri: resolvedRedirect,
      );
    }

    // Desktop browser + paste fallback for services without localhost callback
    // (Yandex OAuth token fragment / YouTube Music session cookies).
    await launchUrl(
      request.authorizationUrl,
      mode: LaunchMode.externalApplication,
    );
    if (!_context.mounted) return null;

    final controller = TextEditingController();
    try {
      final submitted = await showDialog<String?>(
        context: _context,
        builder: (dialogCtx) => AlertDialog(
          title: Text('Подключение: ${request.sourceId}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                request.captureCookies
                    ? 'Войдите в YouTube Music в браузере и вставьте cookie '
                          'или OAuth-токен (данные сохранятся в защищённом хранилище ОС).'
                    : 'Войдите в браузере и вставьте итоговый URL редиректа '
                          'или OAuth-токен (данные сохранятся в защищённом хранилище ОС).',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: request.captureCookies
                      ? 'Cookie / токен'
                      : 'URL редиректа или OAuth-токен',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogCtx).pop(controller.text.trim()),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      );

      if (submitted == null || submitted.isEmpty) return null;
      if (request.captureCookies) {
        return AuthResult(cookies: submitted);
      }
      final maybeUri = Uri.tryParse(submitted);
      if (maybeUri != null && maybeUri.hasScheme) {
        return AuthResult(callbackUri: maybeUri);
      }
      return AuthResult(manualToken: submitted);
    } finally {
      controller.dispose();
    }
  }
}

class _MobileOAuthWebViewPage extends StatefulWidget {
  const _MobileOAuthWebViewPage({required this.request});

  final AuthRequest request;

  @override
  State<_MobileOAuthWebViewPage> createState() =>
      _MobileOAuthWebViewPageState();
}

class _MobileOAuthWebViewPageState extends State<_MobileOAuthWebViewPage> {
  late final WebViewController _controller;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (nav) {
            if (_matchesRedirect(nav.url)) {
              _completeWithUri(Uri.parse(nav.url));
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (url) async {
            if (widget.request.captureCookies && _matchesRedirect(url)) {
              final raw = await _controller.runJavaScriptReturningResult(
                'document.cookie',
              );
              final cookies = raw.toString().replaceAll('"', '').trim();
              if (cookies.isNotEmpty && cookies.contains('SAPISID')) {
                _complete(AuthResult(cookies: cookies));
              }
            }
          },
        ),
      )
      ..loadRequest(widget.request.authorizationUrl);
  }

  bool _matchesRedirect(String url) =>
      url.startsWith(widget.request.redirectUriPrefix);

  void _completeWithUri(Uri uri) => _complete(AuthResult(callbackUri: uri));

  void _complete(AuthResult result) {
    if (_completed || !mounted) return;
    _completed = true;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Вход: ${widget.request.sourceId}')),
      body: WebViewWidget(controller: _controller),
    );
  }
}
