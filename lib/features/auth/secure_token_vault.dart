import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

/// Thin key-value adapter over [FlutterSecureStorage] for testability.
abstract interface class SecureKeyValueStore {
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});
}

class FlutterSecureStorageAdapter implements SecureKeyValueStore {
  FlutterSecureStorageAdapter([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

/// Production [TokenVault] backed exclusively by OS secure storage
/// (Keychain / Keystore / Windows Credential Manager / libsecret).
///
/// Security invariants (Section 10):
/// - Never writes tokens to SharedPreferences or plain JSON caches.
/// - Never logs token values or Authorization headers.
class SecureTokenVault implements TokenVault {
  SecureTokenVault({SecureKeyValueStore? store})
    : _store = store ?? FlutterSecureStorageAdapter();

  static const keyPrefix = 'opendeck.auth.v1.';

  final SecureKeyValueStore _store;

  String _storageKey(String sourceId) => '$keyPrefix$sourceId';

  @override
  Future<AuthSession?> readSession(String sourceId) async {
    final raw = await _store.read(key: _storageKey(sourceId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AuthSession.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveSession(String sourceId, AuthSession session) async {
    final encoded = jsonEncode(session.toJson());
    await _store.write(key: _storageKey(sourceId), value: encoded);
  }

  @override
  Future<void> deleteSession(String sourceId) {
    return _store.delete(key: _storageKey(sourceId));
  }
}
