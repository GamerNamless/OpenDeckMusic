import 'dart:io';

/// Single source of truth for whether a track can really be played offline.
///
/// A non-null `localPath` or Isar record is only metadata. The file must exist,
/// contain real audio bytes (not an XML/JSON error page saved by an older
/// build), and be large enough to be playable.
abstract final class OfflineCachePolicy {
  static bool isValidAudioFile(String? path) {
    if (path == null || path.trim().isEmpty) return false;
    try {
      final file = File(path);
      if (!file.existsSync()) return false;
      if (file.lengthSync() < 128) return false;
      final raf = file.openSync();
      try {
        final head = raf.readSync(64);
        for (final byte in head) {
          // Ignore leading whitespace/BOM before sniffing the first token.
          if (byte == 0x20 ||
              byte == 0x0A ||
              byte == 0x0D ||
              byte == 0x09 ||
              byte == 0xEF ||
              byte == 0xBB ||
              byte == 0xBF) {
            continue;
          }
          return byte != 0x3C && byte != 0x7B && byte != 0x5B;
        }
        return false;
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  static bool isValidFile(File file) => isValidAudioFile(file.path);
}
