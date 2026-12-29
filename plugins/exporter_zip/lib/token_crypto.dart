import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Pure-Dart authenticated encryption (PBKDF2-HMAC-SHA256 + SHA-256-CTR +
/// Encrypt-then-MAC HMAC-SHA256) for opt-in encrypted OAuth token backups.
class TokenBackupCrypto {
  const TokenBackupCrypto._();

  static const int _schemaVersion = 1;
  static const int _pbkdf2Iterations = 25000;

  static Map<String, dynamic> encryptSessions({
    required Map<String, Map<String, dynamic>> sessions,
    required String passphrase,
    Random? random,
  }) {
    if (passphrase.isEmpty) {
      throw ArgumentError.value(
        passphrase,
        'passphrase',
        'Passphrase must not be empty when encrypting tokens.',
      );
    }

    final rng = random ?? Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );
    final nonce = Uint8List.fromList(
      List<int>.generate(16, (_) => rng.nextInt(256)),
    );

    final keyMaterial = _pbkdf2Sha256(
      utf8.encode(passphrase),
      salt,
      _pbkdf2Iterations,
      64,
    );
    final encKey = keyMaterial.sublist(0, 32);
    final macKey = keyMaterial.sublist(32, 64);

    final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(sessions)));
    final ciphertext = _ctrXor(encKey, nonce, plaintext);
    final mac = _computeMac(macKey, salt, nonce, ciphertext);

    return <String, dynamic>{
      'version': _schemaVersion,
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': _pbkdf2Iterations,
      'cipher': 'sha256-ctr-hmac-sha256',
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(ciphertext),
      'mac': base64Encode(mac),
    };
  }

  static Map<String, Map<String, dynamic>> decryptSessions({
    required Map<String, dynamic> envelope,
    required String passphrase,
  }) {
    if (passphrase.isEmpty) {
      throw const FormatException('Требуется пароль для расшифровки токенов.');
    }

    final version = envelope['version'];
    if (version != _schemaVersion) {
      throw FormatException('Неподдерживаемая версия шифрования: $version');
    }

    final rawIterations = envelope['iterations'];
    final iterations = rawIterations == null
        ? _pbkdf2Iterations
        : (rawIterations is num ? rawIterations.toInt() : -1);
    if (iterations < 10000 || iterations > 500000) {
      throw FormatException(
        'Недопустимое число итераций KDF в блоке токенов: $rawIterations',
      );
    }

    Uint8List decodeRequiredField(String key) {
      final raw = envelope[key];
      if (raw is! String || raw.isEmpty) {
        throw FormatException('Отсутствует обязательное поле "$key" в блоке токенов.');
      }
      try {
        return base64Decode(raw);
      } catch (_) {
        throw FormatException('Повреждены данные base64 в поле "$key".');
      }
    }

    final salt = decodeRequiredField('salt');
    final nonce = decodeRequiredField('nonce');
    final ciphertext = decodeRequiredField('ciphertext');
    final expectedMac = decodeRequiredField('mac');
    if (salt.length < 8 || nonce.length < 8 || expectedMac.length != 32) {
      throw const FormatException('Повреждённая структура криптографического блока токенов.');
    }

    final keyMaterial = _pbkdf2Sha256(
      utf8.encode(passphrase),
      salt,
      iterations,
      64,
    );
    final encKey = keyMaterial.sublist(0, 32);
    final macKey = keyMaterial.sublist(32, 64);

    final actualMac = _computeMac(macKey, salt, nonce, ciphertext);
    if (!_constantTimeEquals(actualMac, expectedMac)) {
      throw const FormatException(
        'Неверный пароль или повреждённый блок токенов.',
      );
    }

    final plaintext = _ctrXor(encKey, nonce, ciphertext);
    final decoded = jsonDecode(utf8.decode(plaintext));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Некорректный формат расшифрованных токенов.');
    }

    final result = <String, Map<String, dynamic>>{};
    for (final entry in decoded.entries) {
      if (entry.value is Map<String, dynamic>) {
        result[entry.key] = entry.value as Map<String, dynamic>;
      }
    }
    return result;
  }

  static Uint8List _computeMac(
    List<int> macKey,
    List<int> salt,
    List<int> nonce,
    List<int> ciphertext,
  ) {
    final hmac = Hmac(sha256, macKey);
    final payload = BytesBuilder(copy: false)
      ..add(salt)
      ..add(nonce)
      ..add(ciphertext);
    return Uint8List.fromList(hmac.convert(payload.toBytes()).bytes);
  }

  static Uint8List _ctrXor(
    List<int> key,
    List<int> nonce,
    List<int> input,
  ) {
    final out = Uint8List(input.length);
    final hmac = Hmac(sha256, key);
    var offset = 0;
    var counter = 0;

    while (offset < input.length) {
      final blockInput = Uint8List(nonce.length + 4);
      blockInput.setRange(0, nonce.length, nonce);
      blockInput[nonce.length] = (counter >> 24) & 0xFF;
      blockInput[nonce.length + 1] = (counter >> 16) & 0xFF;
      blockInput[nonce.length + 2] = (counter >> 8) & 0xFF;
      blockInput[nonce.length + 3] = counter & 0xFF;

      final keystream = hmac.convert(blockInput).bytes;
      for (var i = 0; i < keystream.length && offset < input.length; i++) {
        out[offset] = input[offset] ^ keystream[i];
        offset++;
      }
      counter++;
    }
    return out;
  }

  static Uint8List _pbkdf2Sha256(
    List<int> password,
    List<int> salt,
    int iterations,
    int dkLen,
  ) {
    final hmac = Hmac(sha256, password);
    const hLen = 32;
    final blocks = (dkLen + hLen - 1) ~/ hLen;
    final out = BytesBuilder(copy: false);

    for (var block = 1; block <= blocks; block++) {
      final saltBlock = Uint8List(salt.length + 4);
      saltBlock.setRange(0, salt.length, salt);
      saltBlock[salt.length] = (block >> 24) & 0xFF;
      saltBlock[salt.length + 1] = (block >> 16) & 0xFF;
      saltBlock[salt.length + 2] = (block >> 8) & 0xFF;
      saltBlock[salt.length + 3] = block & 0xFF;

      var u = Uint8List.fromList(hmac.convert(saltBlock).bytes);
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < hLen; j++) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
    }

    return Uint8List.fromList(out.toBytes().sublist(0, dkLen));
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
