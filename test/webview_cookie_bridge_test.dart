import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_music/features/auth/webview_cookie_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(WebViewCookieBridge.channel, null);
  });

  group('WebViewCookieBridge', () {
    test('recognizes Google SAPISID auth cookie variants', () {
      expect(
        WebViewCookieBridge.hasSapisidCookie('SID=abc; SAPISID=secret; HSID=x'),
        isTrue,
      );
      expect(
        WebViewCookieBridge.hasSapisidCookie('__Secure-3PAPISID=secret'),
        isTrue,
      );
      expect(
        WebViewCookieBridge.hasSapisidCookie('SID=x; __Secure-1PAPISID=secret'),
        isTrue,
      );
      expect(
        WebViewCookieBridge.hasSapisidCookie('SAPISIDX=secret; SID=x'),
        isFalse,
      );
      expect(WebViewCookieBridge.hasSapisidCookie(''), isFalse);
    });

    test(
      'requests the HttpOnly cookie jar through the Android channel',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        MethodCall? captured;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(WebViewCookieBridge.channel, (
              call,
            ) async {
              captured = call;
              return 'SAPISID=from-native; SID=abc';
            });

        final cookies = await WebViewCookieBridge.readCookies(
          'https://music.youtube.com/',
        );

        expect(cookies, 'SAPISID=from-native; SID=abc');
        expect(captured?.method, 'getCookies');
        expect(captured?.arguments, {'url': 'https://music.youtube.com/'});
        expect(WebViewCookieBridge.hasSapisidCookie(cookies), isTrue);
      },
    );

    test('fails soft when native bridge is unavailable', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(WebViewCookieBridge.channel, (_) async {
            throw PlatformException(code: 'unavailable');
          });

      expect(
        await WebViewCookieBridge.readCookies('https://music.youtube.com/'),
        isEmpty,
      );
    });

    test('does not call the native bridge on desktop', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      var called = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(WebViewCookieBridge.channel, (_) async {
            called = true;
            return 'SAPISID=should-not-be-used';
          });

      expect(
        await WebViewCookieBridge.readCookies('https://music.youtube.com/'),
        isEmpty,
      );
      expect(called, isFalse);
    });
  });
}
