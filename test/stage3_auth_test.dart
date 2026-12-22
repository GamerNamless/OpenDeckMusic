import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music/app.dart';
import 'package:opendeck_music/core/di/kernel_provider.dart';
import 'package:opendeck_music/features/auth/auth_screen.dart';
import 'package:opendeck_music/features/auth/loopback_oauth_server.dart';
import 'package:opendeck_music/features/auth/secure_token_vault.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _MapSecureStore implements SecureKeyValueStore {
  final Map<String, String> data = <String, String>{};

  @override
  Future<String?> read({required String key}) async => data[key];

  @override
  Future<void> write({required String key, required String value}) async {
    data[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    data.remove(key);
  }
}

class _TestAuthPresenter implements AuthPresenter {
  @override
  Future<AuthResult?> presentAuth(AuthRequest request) async {
    if (request.sourceId == 'yandex') {
      return AuthResult(
        callbackUri: Uri.parse(
          'https://music.yandex.ru/#access_token=secret_ym_token_999',
        ),
      );
    }
    if (request.sourceId == 'youtube') {
      return const AuthResult(cookies: 'SAPISID=test_cookie_value');
    }
    return const AuthResult(manualToken: 'secret_sp_token_999');
  }
}

Future<String> _loadDesktopProfile(String assetPath) async {
  return File(assetPath).readAsStringSync();
}

void main() {
  group('Stage 3: SecureTokenVault & LoopbackOAuthServer', () {
    test('SecureTokenVault namespaces keys and round-trips AuthSession',
        () async {
      final backing = _MapSecureStore();
      final vault = SecureTokenVault(store: backing);

      await vault.saveSession(
        'yandex',
        const AuthSession(accessToken: 'tok_abc', accountId: '777'),
      );

      expect(backing.data.containsKey('opendeck.auth.v1.yandex'), isTrue);

      final loaded = await vault.readSession('yandex');
      expect(loaded?.accessToken, 'tok_abc');
      expect(loaded?.accountId, '777');

      await vault.deleteSession('yandex');
      expect(await vault.readSession('yandex'), isNull);
    });

    test('LoopbackOAuthServer captures localhost callback and closes port cleanly',
        () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await LoopbackOAuthServer.start();
        final callbackFuture = server.waitForCallback(
          timeout: const Duration(seconds: 5),
        );

        final response = await http.get(
          server.redirectUri.replace(
            queryParameters: {'code': 'pkce_code_42', 'state': 'st_99'},
          ),
        );
        expect(response.statusCode, 200);

        final received = await callbackFuture;
        expect(received, isNotNull);
        expect(received!.queryParameters['code'], 'pkce_code_42');
        expect(received.queryParameters['state'], 'st_99');
      }, _RealHttpOverrides());
    });
  });

  group('Stage 3: AuthScreen widget tests', () {
    testWidgets('connects and disconnects services via AuthPresenter without leaking tokens',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final vault = InMemoryTokenVault();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileYamlLoaderProvider.overrideWithValue(_loadDesktopProfile),
            tokenVaultProvider.overrideWithValue(vault),
            playerServiceOverrideProvider.overrideWithValue(FakePlayerService()),
            authPresenterFactoryProvider.overrideWithValue(
              (_) => _TestAuthPresenter(),
            ),
          ],
          child: const OpenDeckMusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Open Auth screen from Settings.
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-open-auth')));
      await tester.pumpAndSettle();

      expect(find.text('Подключение сервисов'), findsOneWidget);
      expect(find.byKey(const Key('auth-card-yandex')), findsOneWidget);
      expect(find.byKey(const Key('auth-card-youtube')), findsOneWidget);
      expect(find.byKey(const Key('auth-card-spotify')), findsOneWidget);

      // Initially disconnected.
      expect(
        tester.widget<Text>(find.byKey(const Key('auth-status-youtube'))).data,
        'Не подключён',
      );

      // Connect YouTube Music -> status becomes 'Подключён' and token saved in vault.
      final ytAction = find.byKey(const Key('auth-action-youtube'));
      await tester.ensureVisible(ytAction);
      await tester.pumpAndSettle();
      await tester.tap(ytAction);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('auth-status-youtube'))).data,
        'Подключён',
      );
      expect((await vault.readSession('youtube'))?.cookies, 'SAPISID=test_cookie_value');
      // Security: raw cookies/tokens must never render in UI text.
      expect(find.textContaining('SAPISID'), findsNothing);

      // Disconnect YouTube Music -> clears vault & updates status back.
      await tester.tap(find.byKey(const Key('auth-action-youtube')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('auth-status-youtube'))).data,
        'Не подключён',
      );
      expect(await vault.readSession('youtube'), isNull);

      // Cleanly tear down widget tree so periodic timers dispose.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
