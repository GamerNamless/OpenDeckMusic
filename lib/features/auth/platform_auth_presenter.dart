import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'loopback_oauth_server.dart';
import 'webview_cookie_bridge.dart';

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
    var obscure = true;
    try {
      final submitted = await showDialog<String?>(
        context: _context,
        builder: (dialogCtx) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('Подключение: ${request.sourceId}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.captureCookies
                      ? '1. Войдите в YouTube Music в открывшемся браузере.\n'
                            '2. Нажмите F12 → Network → откройте любой запрос browse → '
                            'Request Headers → скопируйте заголовок Cookie (с SAPISID=...).\n'
                            '3. Вставьте ниже — SAPISIDHASH вычислится автоматически.'
                      : '1. Войдите в аккаунт в открывшемся браузере.\n'
                            '2. Скопируйте итоговый URL с #access_token=... или сам OAuth-токен (например y0_...).\n'
                            '3. Вставьте ниже — приложение сразу проверит токен и сохранит его в защищённом хранилище ОС.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  obscureText: obscure,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: request.captureCookies
                        ? 'Заголовок Cookie (SAPISID=...) или Bearer-токен'
                        : 'URL с #access_token=... или OAuth-токен (y0_...)',
                    border: const OutlineInputBorder(),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Вставить из буфера',
                          onPressed: () async {
                            final clip = await Clipboard.getData('text/plain');
                            if (clip?.text != null) {
                              controller.text = clip!.text!.trim();
                            }
                          },
                          icon: const Icon(Icons.paste_rounded, size: 18),
                        ),
                        IconButton(
                          tooltip: obscure ? 'Показать' : 'Скрыть',
                          onPressed: () =>
                              setDialogState(() => obscure = !obscure),
                          icon: Icon(
                            obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ],
                    ),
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
  bool _capturingCookies = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (nav) {
            // For cookie-capture auth the redirect prefix is the site root
            // (music.youtube.com/), so intercepting it would close the login
            // page immediately. Let the user finish login and read cookies
            // when a real authenticated page is loaded.
            if (!widget.request.captureCookies && _matchesRedirect(nav.url)) {
              _completeWithUri(Uri.parse(nav.url));
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (url) async {
            if (!mounted || _completed) return;
            if (widget.request.captureCookies) {
              await _captureSiteCookies(url);
            } else if (_matchesRedirect(url)) {
              _completeWithUri(Uri.parse(url));
            }
          },
        ),
      )
      ..loadRequest(widget.request.authorizationUrl);
  }

  bool _matchesRedirect(String url) =>
      url.startsWith(widget.request.redirectUriPrefix);

  Future<void> _captureSiteCookies(String url) async {
    if (_capturingCookies || _completed) return;
    _capturingCookies = true;
    try {
      var cookies = await WebViewCookieBridge.readCookies(url);
      if (!WebViewCookieBridge.hasSapisidCookie(cookies)) {
        // iOS and other platforms without the native bridge: best-effort
        // fallback for cookies that Google exposes to JavaScript.
        try {
          final raw = await _controller.runJavaScriptReturningResult(
            'document.cookie',
          );
          final jsCookies = _decodeJsStringResult(raw);
          if (WebViewCookieBridge.hasSapisidCookie(jsCookies)) {
            cookies = jsCookies;
          }
        } catch (_) {}
      }
      if (mounted &&
          !_completed &&
          WebViewCookieBridge.hasSapisidCookie(cookies)) {
        _complete(AuthResult(cookies: cookies));
      }
    } finally {
      _capturingCookies = false;
    }
  }

  static String _decodeJsStringResult(Object? raw) {
    if (raw is! String) return raw?.toString().trim() ?? '';
    final trimmed = raw.trim();
    if (trimmed.length >= 2 &&
        trimmed.startsWith('"') &&
        trimmed.endsWith('"')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is String) return decoded.trim();
      } catch (_) {}
    }
    return trimmed;
  }

  void _completeWithUri(Uri uri) => _complete(AuthResult(callbackUri: uri));

  Future<void> _enterCredentialManually() async {
    if (_completed) return;
    final controller = TextEditingController();
    final captureCookies = widget.request.captureCookies;
    final submitted = await showDialog<String?>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(
          captureCookies ? 'Cookie для YouTube Music' : 'Вход вручную',
        ),
        content: TextField(
          controller: controller,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          maxLines: 1,
          decoration: InputDecoration(
            labelText: captureCookies
                ? 'Строка Cookie с SAPISID=...'
                : 'URL с токеном или сам токен',
            border: const OutlineInputBorder(),
          ),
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
    controller.dispose();
    if (!mounted || submitted == null || submitted.isEmpty) return;

    if (captureCookies) {
      _complete(AuthResult(cookies: submitted));
      return;
    }
    final uri = Uri.tryParse(submitted);
    if (uri != null && uri.hasScheme) {
      _complete(AuthResult(callbackUri: uri));
    } else {
      _complete(AuthResult(manualToken: submitted));
    }
  }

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
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: OutlinedButton.icon(
            key: const Key('auth-webview-manual-btn'),
            onPressed: _enterCredentialManually,
            icon: const Icon(Icons.keyboard_alt_outlined),
            label: Text(
              widget.request.captureCookies
                  ? 'Вставить Cookie вручную'
                  : 'Ввести токен вручную',
            ),
          ),
        ),
      ),
    );
  }
}
