import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:opendeck_kernel/kernel.dart';

import 'exporter_service.dart';

export 'exporter_service.dart';
export 'token_crypto.dart';

/// Cross-platform ZIP backup engine following Section 4.6 layout:
/// ```
/// music_backup_<timestamp>.zip
/// ├── manifest.json
/// ├── tracks.json
/// ├── playlists.json
/// ├── likes.json
/// ├── tokens.enc.json      (optional, encrypted only when explicitly opted-in)
/// └── cache/<audio files>
/// ```
class ZipExporterService implements ExporterService {
  static const int formatVersion = 1;

  @override
  Future<File> exportZip({
    required Directory outputDir,
    required LibraryBackupPayload payload,
    String? fileName,
  }) async {
    await outputDir.create(recursive: true);

    final archive = Archive();
    final now = DateTime.now().toUtc();

    final manifest = <String, dynamic>{
      'version': formatVersion,
      'app': 'OpenDeck Music',
      'exportedAt': now.toIso8601String(),
      'platform': Platform.operatingSystem,
      'services': payload.services,
      'includeEncryptedTokens': payload.encryptedTokensEnvelope != null,
      'includeSettings': payload.settings != null,
      'counts': <String, int>{
        'tracks': payload.tracks.length,
        'playlists': payload.playlists.length,
        'likes': payload.likes.length,
        'cacheFiles': payload.cacheFiles.length,
      },
    };

    _addJsonFile(archive, 'manifest.json', manifest);
    _addJsonFile(archive, 'tracks.json', payload.tracks);
    _addJsonFile(archive, 'playlists.json', payload.playlists);
    _addJsonFile(archive, 'likes.json', payload.likes);

    if (payload.settings != null) {
      _addJsonFile(archive, 'settings.json', payload.settings!);
    }

    if (payload.encryptedTokensEnvelope != null) {
      _addJsonFile(
        archive,
        'tokens.enc.json',
        payload.encryptedTokensEnvelope!,
      );
    }

    for (final entry in payload.cacheFiles.entries) {
      final safeBase = _safeBasename(entry.key);
      if (safeBase == null || !entry.value.existsSync()) continue;
      final bytes = await entry.value.readAsBytes();
      archive.addFile(ArchiveFile('cache/$safeBase', bytes.length, bytes));
    }

    final zipBytes = await Isolate.run(() => ZipEncoder().encode(archive));
    final stamp = now
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final defaultName = 'music_backup_$stamp.zip';
    final name = fileName == null ? defaultName : _safeBasename(fileName);
    if (name == null ||
        (fileName != null &&
            (fileName.contains('/') ||
                fileName.contains('\\') ||
                fileName.contains('..') ||
                fileName.contains(':')))) {
      throw FormatException(
        'Некорректное имя файла резервной копии: $fileName',
      );
    }
    final sep = Platform.pathSeparator;
    final outFile = File('${outputDir.path}$sep$name');
    await outFile.writeAsBytes(zipBytes, flush: true);
    return outFile;
  }

  /// Cap total uncompressed archive bytes to mitigate zip-bomb archives.
  static const int _maxTotalUncompressedBytes = 2 * 1024 * 1024 * 1024; // 2 GiB

  @override
  Future<ImportedLibraryBundle> importZip({
    required File zipFile,
    required Directory targetCacheDir,
  }) async {
    if (!zipFile.existsSync()) {
      throw FileSystemException('Архив резервной копии не найден', zipFile.path);
    }

    final bytes = await zipFile.readAsBytes();
    // Perform decompression, Zip-Slip/symlink/size validation, and JSON parsing
    // completely inside the worker isolate BEFORE writing anything to disk.
    final parsed = await Isolate.run(() => _decodeAndValidateZip(bytes));

    final restoredFiles = <File>[];
    if (parsed.cacheFiles.isNotEmpty) {
      await targetCacheDir.create(recursive: true);
      final sep = Platform.pathSeparator;
      for (final entry in parsed.cacheFiles.entries) {
        final target = File('${targetCacheDir.path}$sep${entry.key}');
        await target.writeAsBytes(entry.value, flush: true);
        restoredFiles.add(target);
      }
    }

    return ImportedLibraryBundle(
      manifest: parsed.manifest,
      tracks: parsed.tracks,
      playlists: parsed.playlists,
      likes: parsed.likes,
      restoredAudioFiles: List<File>.unmodifiable(restoredFiles),
      encryptedTokensEnvelope: parsed.encryptedTokens,
      settings: parsed.settings,
    );
  }

  static ({
    Map<String, dynamic> manifest,
    List<Map<String, dynamic>> tracks,
    List<Map<String, dynamic>> playlists,
    List<Map<String, dynamic>> likes,
    Map<String, dynamic>? encryptedTokens,
    Map<String, dynamic>? settings,
    Map<String, Uint8List> cacheFiles,
  })
  _decodeAndValidateZip(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);

    Map<String, dynamic>? manifest;
    List<Map<String, dynamic>> tracks = const [];
    List<Map<String, dynamic>> playlists = const [];
    List<Map<String, dynamic>> likes = const [];
    Map<String, dynamic>? encryptedTokens;
    Map<String, dynamic>? settingsMap;
    final cacheFiles = <String, Uint8List>{};
    var totalUncompressed = 0;

    for (final entry in archive.files) {
      if (entry.isSymbolicLink) {
        throw FormatException(
          'Отклонена символическая ссылка внутри ZIP-архива: ${entry.name}',
        );
      }
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/');
      final segments = normalized.split('/');

      // Block Zip-Slip path traversal, drive prefixes, and control chars.
      if (normalized.startsWith('/') ||
          normalized.contains(':') ||
          _hasControlChars(normalized) ||
          segments.any((s) => s == '..')) {
        throw FormatException(
          'Отклонён небезопасный путь внутри ZIP-архива: ${entry.name}',
        );
      }

      if (entry.size < 0 ||
          totalUncompressed + entry.size > _maxTotalUncompressedBytes) {
        throw const FormatException(
          'Архив превышает допустимый распакованный размер (2 ГБ).',
        );
      }

      final contentBytes = entry.content;
      totalUncompressed += contentBytes.length;
      if (totalUncompressed > _maxTotalUncompressedBytes) {
        throw const FormatException(
          'Архив превышает допустимый распакованный размер (2 ГБ).',
        );
      }

      if (normalized == 'manifest.json') {
        final decoded = jsonDecode(
          utf8.decode(contentBytes, allowMalformed: true),
        );
        if (decoded is Map<String, dynamic>) manifest = decoded;
      } else if (normalized == 'tracks.json') {
        tracks = _decodeJsonMapList(contentBytes);
      } else if (normalized == 'playlists.json') {
        playlists = _decodeJsonMapList(contentBytes);
      } else if (normalized == 'likes.json') {
        likes = _decodeJsonMapList(contentBytes);
      } else if (normalized == 'tokens.enc.json') {
        final decoded = jsonDecode(
          utf8.decode(contentBytes, allowMalformed: true),
        );
        if (decoded is Map<String, dynamic>) encryptedTokens = decoded;
      } else if (normalized == 'settings.json') {
        final decoded = jsonDecode(
          utf8.decode(contentBytes, allowMalformed: true),
        );
        if (decoded is Map<String, dynamic>) settingsMap = decoded;
      } else if (normalized.startsWith('cache/')) {
        final relative = normalized.substring('cache/'.length);
        // Only allow flat basenames directly under `cache/`.
        if (relative.isEmpty || relative.contains('/')) {
          throw FormatException(
            'Некорректный путь аудиофайла в cache/: ${entry.name}',
          );
        }
        final safeBase = _safeBasename(relative);
        if (safeBase == null) {
          throw FormatException(
            'Недопустимое имя аудиофайла в cache/: ${entry.name}',
          );
        }
        cacheFiles[safeBase] = contentBytes;
      }
    }

    if (manifest == null) {
      throw const FormatException(
        'В ZIP-архиве отсутствует обязательный файл manifest.json.',
      );
    }

    return (
      manifest: manifest,
      tracks: tracks,
      playlists: playlists,
      likes: likes,
      encryptedTokens: encryptedTokens,
      settings: settingsMap,
      cacheFiles: cacheFiles,
    );
  }

  static void _addJsonFile(Archive archive, String path, Object data) {
    final encoded = utf8.encode(const JsonEncoder.withIndent('  ').convert(data));
    archive.addFile(ArchiveFile(path, encoded.length, encoded));
  }

  static List<Map<String, dynamic>> _decodeJsonMapList(List<int> bytes) {
    final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
    if (decoded is! List) return const [];
    return decoded.whereType<Map<String, dynamic>>().toList();
  }

  static bool _hasControlChars(String value) {
    for (final code in value.codeUnits) {
      if (code <= 0x1F || code == 0x7F) return true;
    }
    return false;
  }

  static final RegExp _windowsReservedNameRe = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
    caseSensitive: false,
  );

  static String? _safeBasename(String raw) {
    final normalized = raw.replaceAll('\\', '/');
    final base = normalized.split('/').last.trim();
    if (base.isEmpty ||
        base == '.' ||
        base == '..' ||
        base.contains(':') ||
        _hasControlChars(base) ||
        _windowsReservedNameRe.hasMatch(base)) {
      return null;
    }
    return base;
  }
}

/// Plugin `exporter:zip` providing [ExporterService] through [AppContext].
class ZipExporterPlugin implements Plugin {
  static const pluginId = 'exporter:zip';

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    ctx.provide<ExporterService>(
      ExporterService.serviceName,
      ZipExporterService(),
    );
  }

  @override
  Future<void> dispose() async {}
}
