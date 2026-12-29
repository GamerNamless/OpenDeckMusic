import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:path_provider/path_provider.dart';

import '../di/kernel_provider.dart';
import '../system/network_proxy_plugin.dart';

@immutable
class LyricLine {
  const LyricLine({required this.timestamp, required this.text});

  final Duration timestamp;
  final String text;
}

@immutable
class LyricsResult {
  const LyricsResult({
    required this.lines,
    required this.sourceLabel,
    this.isSynced = false,
  });

  final List<LyricLine> lines;
  final String sourceLabel;
  final bool isSynced;

  bool get isEmpty => lines.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'sourceLabel': sourceLabel,
    'isSynced': isSynced,
    'lines': [
      for (final l in lines)
        <String, Object?>{
          'ms': l.timestamp.inMilliseconds,
          'text': l.text,
        },
    ],
  };

  static LyricsResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawLines = raw['lines'];
    if (rawLines is! List) return null;
    final lines = <LyricLine>[];
    for (final item in rawLines) {
      if (item is Map && item['text'] is String) {
        lines.add(
          LyricLine(
            timestamp: Duration(milliseconds: (item['ms'] as int?) ?? 0),
            text: item['text'] as String,
          ),
        );
      }
    }
    if (lines.isEmpty) return null;
    return LyricsResult(
      lines: lines,
      sourceLabel: (raw['sourceLabel'] as String?) ?? 'Кэш .lrc',
      isSynced: (raw['isSynced'] as bool?) ?? false,
    );
  }

  /// Finds the index of the active synced lyric line for [position].
  int activeIndexAt(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;
    var active = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].timestamp <= position) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }
}

/// Pure-Dart LRC parser supporting `[mm:ss.xx]`, `[mm:ss.xxx]`, and multi-tag lines.
List<LyricLine> parseLrc(String raw) {
  final tagRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');
  final lines = <LyricLine>[];

  for (final rawLine in const LineSplitter().convert(raw)) {
    final matches = tagRegex.allMatches(rawLine).toList();
    if (matches.isEmpty) continue;
    final text = rawLine.replaceAll(tagRegex, '').trim();
    if (text.isEmpty) continue;
    for (final m in matches) {
      final mins = int.tryParse(m.group(1)!) ?? 0;
      final secs = int.tryParse(m.group(2)!) ?? 0;
      final fracRaw = m.group(3) ?? '0';
      final ms = fracRaw.length == 1
          ? (int.tryParse(fracRaw) ?? 0) * 100
          : fracRaw.length == 2
          ? (int.tryParse(fracRaw) ?? 0) * 10
          : (int.tryParse(fracRaw) ?? 0);
      lines.add(
        LyricLine(
          timestamp: Duration(minutes: mins, seconds: secs, milliseconds: ms),
          text: text,
        ),
      );
    }
  }

  lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
  return lines;
}

/// Lyrics resolution service (`integration:lyrics`):
/// 1. Sidecar `.lrc` file right next to `track.localPath` (100% offline).
/// 2. Persistent disk cache under `<cacheDir>/lyrics/` (instant offline recall).
/// 3. LRCLIB public API using `system:network_proxy` when available.
class LyricsService {
  LyricsService({
    this.httpClient,
    this.cacheDirProvider,
    this.networkPolicyResolver,
  });

  static const serviceName = 'integration:lyrics';

  final http.Client? httpClient;
  final Future<Directory?> Function()? cacheDirProvider;
  final NetworkPolicyService? Function()? networkPolicyResolver;
  final Map<String, LyricsResult?> _cache = <String, LyricsResult?>{};

  Future<File?> _diskCacheFile(String trackKey) async {
    try {
      final base = cacheDirProvider != null
          ? await cacheDirProvider!()
          : await getApplicationCacheDirectory();
      if (base == null) return null;
      final dir = Directory('${base.path}${Platform.pathSeparator}lyrics');
      if (!dir.existsSync()) await dir.create(recursive: true);
      final hash = sha1.convert(utf8.encode(trackKey)).toString();
      return File('${dir.path}${Platform.pathSeparator}$hash.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveToDisk(String trackKey, LyricsResult result) async {
    final file = await _diskCacheFile(trackKey);
    if (file == null) return;
    try {
      await file.writeAsString(jsonEncode(result.toJson()), flush: true);
    } catch (_) {}
  }

  Future<LyricsResult?> _readFromDisk(String trackKey) async {
    final file = await _diskCacheFile(trackKey);
    if (file == null || !file.existsSync()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      return LyricsResult.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<LyricsResult?> loadLyrics(Track track) async {
    if (_cache.containsKey(track.key)) {
      return _cache[track.key];
    }

    // 1. Offline local `.lrc` sidecar file next to audio file.
    final localPath = track.localPath;
    if (localPath != null && localPath.isNotEmpty) {
      final dot = localPath.lastIndexOf('.');
      final lastSep = math.max(
        localPath.lastIndexOf('/'),
        localPath.lastIndexOf('\\'),
      );
      if (dot > lastSep + 1) {
        final lrcFile = File('${localPath.substring(0, dot)}.lrc');
        if (lrcFile.existsSync()) {
          try {
            final content = await lrcFile.readAsString();
            final parsed = parseLrc(content);
            if (parsed.isNotEmpty) {
              final res = LyricsResult(
                lines: parsed,
                sourceLabel: 'Локальный .lrc',
                isSynced: true,
              );
              _cache[track.key] = res;
              return res;
            }
          } catch (_) {}
        }
      }
    }

    // 2. Persistent disk cache (`<cacheDir>/lyrics/`).
    final cachedDisk = await _readFromDisk(track.key);
    if (cachedDisk != null) {
      _cache[track.key] = cachedDisk;
      return cachedDisk;
    }

    // 3. Public LRCLIB API (exact `/api/get`, then `/api/search` fallback).
    final policy = networkPolicyResolver?.call();
    final ownsClient = httpClient == null;
    final client =
        httpClient ?? policy?.createPackageHttpClient() ?? http.Client();
    var definitiveNotFound = false;
    try {
      const headers = <String, String>{
        'User-Agent':
            'OpenDeckMusic/2.0.1 (https://github.com/GamerNamless/OpenDeckMusic)',
      };
      final query = <String, String>{
        'artist_name': track.artist,
        'track_name': track.title,
        if (track.album != null && track.album!.isNotEmpty)
          'album_name': track.album!,
        if (track.durationMs != null && track.durationMs! > 0)
          'duration': (track.durationMs! / 1000).round().toString(),
      };
      final uri = Uri.https('lrclib.net', '/api/get', query);
      final resp = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 7));

      if (resp.statusCode == 200) {
        final data = jsonDecode(
          utf8.decode(resp.bodyBytes, allowMalformed: true),
        );
        final parsed = _extractLyricsFromLrcLibMap(data);
        if (parsed != null) {
          _cache[track.key] = parsed;
          unawaited(_saveToDisk(track.key, parsed));
          return parsed;
        }
        definitiveNotFound = true;
      } else if (resp.statusCode == 404) {
        // Fallback to `/api/search` when exact album/duration did not match.
        final searchUri = Uri.https('lrclib.net', '/api/search', <String, String>{
          'artist_name': track.artist,
          'track_name': track.title,
        });
        final searchResp = await client
            .get(searchUri, headers: headers)
            .timeout(const Duration(seconds: 7));
        if (searchResp.statusCode == 200) {
          final decoded = jsonDecode(
            utf8.decode(searchResp.bodyBytes, allowMalformed: true),
          );
          if (decoded is List) {
            LyricsResult? plainFallback;
            for (final item in decoded) {
              final res = _extractLyricsFromLrcLibMap(item);
              if (res == null) continue;
              if (res.isSynced) {
                _cache[track.key] = res;
                unawaited(_saveToDisk(track.key, res));
                return res;
              }
              plainFallback ??= res;
            }
            if (plainFallback != null) {
              _cache[track.key] = plainFallback;
              unawaited(_saveToDisk(track.key, plainFallback));
              return plainFallback;
            }
          }
          definitiveNotFound = true;
        } else if (searchResp.statusCode == 404) {
          definitiveNotFound = true;
        }
      }
    } catch (_) {
      // Graceful offline/error fallback — do not permanently cache transient failures.
      return null;
    } finally {
      if (ownsClient) client.close();
    }

    // Only negative-cache definitive 404 / empty-200 responses, never 429/5xx.
    if (definitiveNotFound) {
      _cache[track.key] = null;
    }
    return null;
  }

  static LyricsResult? _extractLyricsFromLrcLibMap(Object? data) {
    if (data is! Map) return null;
    final synced = data['syncedLyrics'] as String?;
    if (synced != null && synced.trim().isNotEmpty) {
      final parsed = parseLrc(synced);
      if (parsed.isNotEmpty) {
        return LyricsResult(
          lines: parsed,
          sourceLabel: 'LRCLIB (синхр.)',
          isSynced: true,
        );
      }
    }
    final plain = data['plainLyrics'] as String?;
    if (plain != null && plain.trim().isNotEmpty) {
      final plainLines = const LineSplitter()
          .convert(plain)
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .map((l) => LyricLine(timestamp: Duration.zero, text: l))
          .toList();
      if (plainLines.isNotEmpty) {
        return LyricsResult(
          lines: plainLines,
          sourceLabel: 'LRCLIB (текст)',
          isSynced: false,
        );
      }
    }
    return null;
  }
}

class LyricsPlugin implements Plugin {
  LyricsPlugin({this.httpClient});

  static const pluginId = 'integration:lyrics';
  static const serviceName = LyricsService.serviceName;

  final http.Client? httpClient;

  @override
  String get id => pluginId;

  @override
  String get version => '1.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final service = LyricsService(
      httpClient: httpClient,
      networkPolicyResolver: () =>
          ctx.tryGet<NetworkPolicyService>(NetworkPolicyService.serviceName),
    );
    ctx.effect(() {
      ctx.provide<LyricsService>(serviceName, service);
    });
  }

  @override
  Future<void> dispose() async {}
}

final lyricsHttpClientProvider = Provider<http.Client?>((ref) => null);

final trackLyricsProvider = FutureProvider.autoDispose.family<LyricsResult?, Track>(
  (ref, track) async {
    final service = ref.watch(
      kernelProvider.select(
        (k) => k.value?.context.tryGet<LyricsService>(LyricsService.serviceName),
      ),
    );
    if (service == null) return null;
    return service.loadLyrics(track);
  },
);
