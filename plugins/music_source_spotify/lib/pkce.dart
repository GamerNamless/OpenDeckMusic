import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// RFC 7636 Proof Key for Code Exchange (PKCE) parameters using SHA-256 (`S256`).
class PkcePair {
  const PkcePair({
    required this.codeVerifier,
    required this.codeChallenge,
    required this.state,
  });

  static const String codeChallengeMethod = 'S256';

  final String codeVerifier;
  final String codeChallenge;
  final String state;

  /// Generates a cryptographically secure verifier (64 random bytes -> 86 URL-safe
  /// chars), its SHA-256 challenge, and a CSRF `state` token.
  static PkcePair generate([Random? random]) {
    final rng = random ?? Random.secure();
    final verifierBytes = List<int>.generate(64, (_) => rng.nextInt(256));
    final stateBytes = List<int>.generate(24, (_) => rng.nextInt(256));

    final verifier = _base64UrlNoPad(verifierBytes);
    final challenge = computeChallenge(verifier);
    final state = _base64UrlNoPad(stateBytes);

    return PkcePair(
      codeVerifier: verifier,
      codeChallenge: challenge,
      state: state,
    );
  }

  /// Computes RFC 7636 `BASE64URL-ENCODE(SHA256(ASCII(code_verifier)))`.
  static String computeChallenge(String verifier) {
    final digest = sha256.convert(ascii.encode(verifier));
    return _base64UrlNoPad(digest.bytes);
  }

  static String _base64UrlNoPad(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');
}
