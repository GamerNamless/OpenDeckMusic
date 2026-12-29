import 'dart:io';

/// Data bundle passed into [ExporterService.exportZip].
class LibraryBackupPayload {
  const LibraryBackupPayload({
    required this.services,
    required this.tracks,
    required this.playlists,
    required this.likes,
    this.cacheFiles = const <String, File>{},
    this.encryptedTokensEnvelope,
    this.settings,
  });

  final List<String> services;
  final List<Map<String, dynamic>> tracks;
  final List<Map<String, dynamic>> playlists;
  final List<Map<String, dynamic>> likes;

  /// Map of archive basename (e.g. `yandex_12345.m4a`) -> local file on disk.
  final Map<String, File> cacheFiles;

  /// Optional encrypted token envelope (`tokens.enc.json`), only populated when
  /// the user explicitly opted in with a passphrase.
  final Map<String, dynamic>? encryptedTokensEnvelope;

  /// Optional appearance, custom styles & app preferences (`settings.json`).
  final Map<String, dynamic>? settings;
}

/// Decoded contents returned by [ExporterService.importZip].
class ImportedLibraryBundle {
  const ImportedLibraryBundle({
    required this.manifest,
    required this.tracks,
    required this.playlists,
    required this.likes,
    required this.restoredAudioFiles,
    this.encryptedTokensEnvelope,
    this.settings,
  });

  final Map<String, dynamic> manifest;
  final List<Map<String, dynamic>> tracks;
  final List<Map<String, dynamic>> playlists;
  final List<Map<String, dynamic>> likes;
  final List<File> restoredAudioFiles;
  final Map<String, dynamic>? encryptedTokensEnvelope;
  final Map<String, dynamic>? settings;
}

/// Contract registered on `AppContext` by `exporter:*` plugins.
abstract interface class ExporterService {
  static const serviceName = 'exporter:service';

  Future<File> exportZip({
    required Directory outputDir,
    required LibraryBackupPayload payload,
    String? fileName,
  });

  Future<ImportedLibraryBundle> importZip({
    required File zipFile,
    required Directory targetCacheDir,
  });
}
