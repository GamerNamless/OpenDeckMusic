import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Hidden-playlist persistence file; null means in-memory only (tests).
final hiddenPlaylistsFileProvider = FutureProvider<File?>((ref) async => null);

/// Locally hidden playlists. Hiding never touches the remote service or
/// deletes any tracks — it only removes the card from the user's collection.
class HiddenPlaylistsNotifier extends Notifier<Set<String>> {
  bool _hydrated = false;

  @override
  Set<String> build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_load());
    }
    return const <String>{};
  }

  Future<File?> _file() async {
    try {
      return await ref.read(hiddenPlaylistsFileProvider.future);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    try {
      final file = await _file();
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List && ref.mounted) {
        state = Set<String>.unmodifiable(decoded.whereType<String>());
      }
    } catch (_) {
      // Corrupt/old file — continue with an empty hidden set.
    }
  }

  void _persist(Set<String> next) {
    try {
      final file = _fileSync();
      if (file == null) return;
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(next.toList()), flush: true);
    } catch (_) {
      // Hidden state remains available in memory if disk is unavailable.
    }
  }

  File? _fileSync() {
    try {
      return ref.read(hiddenPlaylistsFileProvider).value;
    } catch (_) {
      return null;
    }
  }

  void hide(String playlistKey) {
    final next = <String>{...state, playlistKey};
    state = Set<String>.unmodifiable(next);
    _persist(next);
  }

  void show(String playlistKey) {
    final next = <String>{...state}..remove(playlistKey);
    state = Set<String>.unmodifiable(next);
    _persist(next);
  }

  void unhideAll() {
    state = const <String>{};
    _persist(const <String>{});
  }
}

final hiddenPlaylistsProvider =
    NotifierProvider<HiddenPlaylistsNotifier, Set<String>>(
      HiddenPlaylistsNotifier.new,
    );
