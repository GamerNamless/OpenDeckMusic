import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Reads the Android WebView cookie jar through a small native bridge.
///
/// `document.cookie` in JavaScript cannot see `HttpOnly` cookies, which is
/// exactly how Google protects the SAPISID/PSID cookies needed by YouTube
/// Music. `CookieManager.getCookie(url)` returns those cookies too.
class WebViewCookieBridge {
  const WebViewCookieBridge._();

  static const MethodChannel channel = MethodChannel(
    'opendeck/webview_cookies',
  );

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String> readCookies(String url) async {
    if (!isSupported) return '';
    try {
      final value = await channel.invokeMethod<String>('getCookies', {
        'url': url,
      });
      return (value ?? '').trim();
    } on MissingPluginException {
      return '';
    } on PlatformException {
      return '';
    }
  }

  static bool hasSapisidCookie(String cookies) {
    return RegExp(
      r'(?:^|;\s*)(?:__Secure-3PAPISID|SAPISID|__Secure-1PAPISID)=([^;\s]+)',
    ).hasMatch(cookies);
  }
}
