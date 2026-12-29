import 'dart:io';

import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_exporter_zip/exporter_zip.dart';

import '../../data/local/isar_service.dart';

class ImportLibrarySummary {
  const ImportLibrarySummary({
    required this.tracksImported,
    required this.playlistsImported,
    required this.likesImported,
    required this.audioFilesRestored,
    required this.tokensRestored,
    this.settings,
  });

  final int tracksImported;
  final int playlistsImported;
  final int likesImported;
  final int audioFilesRestored;
  final int tokensRestored;
  final Map<String, dynamic>? settings;
}

/// Unpacks a portable OpenDeck Music ZIP backup on a new device, restores cached
/// audio files into [targetCacheDirectory], rewrites `localPath` for the current
/// OS/device, merges JSON records into Isar without duplicates, and optionally
/// decrypts backed-up OAuth sessions into [TokenVault].
class ImportLibraryUseCase {
  ImportLibraryUseCase({
    required this._context,
    required this._isar,
  });

  final AppContext _context;
  final IsarService _isar;

  Future<ImportLibrarySummary> execute({
    required File zipFile,
    required Directory targetCacheDirectory,
    String? passphrase,
  }) async {
    final exporter = _context.get<ExporterService>(ExporterService.serviceName);

    final bundle = await exporter.importZip(
      zipFile: zipFile,
      targetCacheDir: targetCacheDirectory,
    );

    // Validate & decrypt encrypted tokens BEFORE mutating Isar so an invalid
    // passphrase fails atomically without leaving partial database changes.
    Map<String, Map<String, dynamic>>? decryptedTokens;
    final tokenEnvelope = bundle.encryptedTokensEnvelope;
    if (tokenEnvelope != null &&
        passphrase != null &&
        passphrase.trim().isNotEmpty) {
      decryptedTokens = TokenBackupCrypto.decryptSessions(
        envelope: tokenEnvelope,
        passphrase: passphrase,
      );
    }

    await _isar.importJsonBundle(
      tracks: bundle.tracks,
      playlists: bundle.playlists,
      likes: bundle.likes,
      newCacheDir: targetCacheDirectory.path,
      requireExistingLocalFile: true,
    );

    var tokensRestored = 0;
    if (decryptedTokens != null) {
      final vault = _context.tryGet<TokenVault>(TokenVault.serviceName);
      if (vault != null) {
        for (final entry in decryptedTokens.entries) {
          await vault.saveSession(entry.key, AuthSession.fromJson(entry.value));
          tokensRestored++;
        }
      }
    }

    return ImportLibrarySummary(
      tracksImported: bundle.tracks.length,
      playlistsImported: bundle.playlists.length,
      likesImported: bundle.likes.length,
      audioFilesRestored: bundle.restoredAudioFiles.length,
      tokensRestored: tokensRestored,
      settings: bundle.settings,
    );
  }
}
