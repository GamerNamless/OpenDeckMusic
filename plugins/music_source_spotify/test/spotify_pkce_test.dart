import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';
import 'package:test/test.dart';

class _FakeAuthPresenter implements AuthPresenter {
  _FakeAuthPresenter(this._handler);

  final Future<AuthResult?> Function(AuthRequest request) _handler;

  @override
  Future<AuthResult?> presentAuth(AuthRequest request) => _handler(request);
}

void main() {
  group('Spotify OAuth 2.0 PKCE (RFC 7636)', () {
    test('PkcePair generates RFC 7636 compliant verifier and S256 challenge', () {
      final pair = PkcePair.generate();
      expect(pair.codeVerifier.length, inInclusiveRange(43, 128));
      expect(pair.codeVerifier.contains('='), isFalse);
      expect(pair.codeChallenge.contains('='), isFalse);
      expect(
        pair.codeChallenge,
        equals(PkcePair.computeChallenge(pair.codeVerifier)),
      );
      expect(pair.state.length, greaterThanOrEqualTo(24));

      // RFC 7636 Appendix B test vector verification.
      const rfcVerifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
      const rfcExpectedChallenge =
          'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM';
      expect(PkcePair.computeChallenge(rfcVerifier), rfcExpectedChallenge);
    });

    test('completes full PKCE code exchange without client_secret and supports token refresh',
        () async {
      final vault = InMemoryTokenVault();
      Map<String, String>? tokenRequestBody;
      Map<String, String>? refreshRequestBody;

      final client = MockClient((request) async {
        if (request.url.path == '/api/token') {
          final body = request.bodyFields;
          if (body['grant_type'] == 'authorization_code') {
            tokenRequestBody = body;
            return http.Response(
              jsonEncode({
                'access_token': 'sp_access_123',
                'refresh_token': 'sp_refresh_456',
                'expires_in': 3600,
              }),
              200,
            );
          }
          if (body['grant_type'] == 'refresh_token') {
            refreshRequestBody = body;
            return http.Response(
              jsonEncode({
                'access_token': 'sp_access_refreshed',
                'expires_in': 3600,
              }),
              200,
            );
          }
        }
        return http.Response('{}', 404);
      });

      final source = SpotifyMusicSource(
        httpClient: client,
        tokenVault: vault,
        clientId: 'my-public-client-id',
      );

      final pkce = PkcePair.generate();
      Uri? capturedAuthUri;
      final presenter = _FakeAuthPresenter((request) async {
        capturedAuthUri = request.authorizationUrl;
        return AuthResult(
          callbackUri: Uri.parse(
            'http://127.0.0.1:43210/callback?code=auth_code_xyz&state=${pkce.state}',
          ),
          resolvedRedirectUri: 'http://127.0.0.1:43210/callback',
        );
      });

      await source.authenticate(presenter, pkceOverride: pkce);

      // Verify /authorize request used S256 PKCE without client_secret.
      expect(capturedAuthUri, isNotNull);
      expect(capturedAuthUri!.queryParameters['code_challenge_method'], 'S256');
      expect(
        capturedAuthUri!.queryParameters['code_challenge'],
        pkce.codeChallenge,
      );
      expect(capturedAuthUri!.queryParameters.containsKey('client_secret'), isFalse);

      // Verify /api/token request used code_verifier and NO client_secret.
      expect(tokenRequestBody, isNotNull);
      expect(tokenRequestBody!['grant_type'], 'authorization_code');
      expect(tokenRequestBody!['client_id'], 'my-public-client-id');
      expect(tokenRequestBody!['code'], 'auth_code_xyz');
      expect(tokenRequestBody!['code_verifier'], pkce.codeVerifier);
      expect(tokenRequestBody!['redirect_uri'], 'http://127.0.0.1:43210/callback');
      expect(tokenRequestBody!.containsKey('client_secret'), isFalse);

      expect(await source.isAuthenticated(), isTrue);
      final saved = await vault.readSession('spotify');
      expect(saved?.accessToken, 'sp_access_123');
      expect(saved?.refreshToken, 'sp_refresh_456');

      // Verify PKCE refresh_token flow.
      final refreshed = await source.refreshAccessToken();
      expect(refreshed, isTrue);
      expect(refreshRequestBody!['refresh_token'], 'sp_refresh_456');
      expect(refreshRequestBody!.containsKey('client_secret'), isFalse);
      expect((await vault.readSession('spotify'))?.accessToken, 'sp_access_refreshed');
    });

    test('rejects callback with mismatched CSRF state', () async {
      final source = SpotifyMusicSource(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        tokenVault: InMemoryTokenVault(),
      );
      final pkce = PkcePair.generate();
      final presenter = _FakeAuthPresenter(
        (_) async => AuthResult(
          callbackUri: Uri.parse(
            'http://127.0.0.1:43210/callback?code=abc&state=tampered_state',
          ),
        ),
      );

      await expectLater(
        source.authenticate(presenter, pkceOverride: pkce),
        throwsA(isA<StateError>()),
      );
      expect(await source.isAuthenticated(), isFalse);
    });
  });
}
