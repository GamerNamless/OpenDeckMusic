import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../data/local/isar_models/cached_track.dart';
import '../../data/local/isar_service.dart';
import '../audio/offline_cache_policy.dart';

enum DownloadStage { resolving, downloading, analyzingBpm, saving, completed }

class DownloadProgress {
  const DownloadProgress({
    required this.stage,
    this.receivedBytes = 0,
    this.totalBytes,
  });

  final DownloadStage stage;
  final int receivedBytes;
  final int? totalBytes;

  double? get fraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (receivedBytes / total).clamp(0.0, 1.0);
  }
}

class TrackDownloadException implements Exception {
  TrackDownloadException(this.message);

  final String message;

  @override
  String toString() => 'TrackDownloadException: $message';
}

/// Offline caching + automatic Rust BPM analysis use case (Section 4.5).
///
/// Pipeline:
/// 1. Resolve audio stream URL from [Track] or its [MusicSource] plugin.
/// 2. Stream bytes atomically to `<cacheDir>/<source>_<sourceId>.<ext>.part`,
///    then rename to `<cacheDir>/<source>_<sourceId>.<ext>`.
/// 3. Invoke Rust `BpmAnalyzerService.analyzeFileBpmAsync()` (`symphonia` + `rustfft`)
///    in a background [Isolate].
/// 4. Persist [CachedTrack] with `localPath` and `bpm` into [IsarService].
class DownloadTrackUseCase {
  DownloadTrackUseCase({
    required this._context,
    required IsarService isarService,
    required this._cacheDirectory,
    this._httpClient,
  }) : _isar = isarService;

  final AppContext _context;
  final IsarService _isar;
  final Directory _cacheDirectory;
  final http.Client? _httpClient;

  Future<Track> execute(
    Track track, {
    void Function(DownloadProgress progress)? onProgress,
  }) async {
    onProgress?.call(const DownloadProgress(stage: DownloadStage.resolving));

    await _cacheDirectory.create(recursive: true);

    // Idempotency: never download the same track twice. The real file on disk
    // is the source of truth, not just a localPath stored in metadata.
    final existingPath = await _findExistingOfflineFile(track);
    if (existingPath != null) {
      final record = await _isar.getTrack(track.source, track.sourceId);
      final cachedTrack = track.copyWith(
        localPath: existingPath,
        bpm: record?.bpm ?? track.bpm,
        playbackSource: LocalFileSource(existingPath),
      );
      await _isar.upsertTrack(CachedTrack.fromEntity(cachedTrack));
      onProgress?.call(const DownloadProgress(stage: DownloadStage.completed));
      return cachedTrack;
    }

    final playbackSource = await _resolvePlaybackSource(track);

    late final File targetFile;
    switch (playbackSource) {
      case LocalFileSource(:final filePath):
        final existing = File(filePath);
        if (!existing.existsSync()) {
          throw TrackDownloadException('Локальный файл не найден: $filePath');
        }
        targetFile = existing;
      case DirectStreamSource(:final url, :final headers):
        targetFile = await _downloadAtomic(
          track: track,
          uri: url,
          headers: headers,
          onProgress: onProgress,
        );
      case PreviewStreamSource(:final previewUrl):
        targetFile = await _downloadAtomic(
          track: track,
          uri: previewUrl,
          headers: const <String, String>{},
          onProgress: onProgress,
        );
      case ExternalConnectSource(:final externalUri):
        throw TrackDownloadException(
          'Оффлайн-кэширование недоступно для Spotify Connect ($externalUri) из-за DRM.',
        );
      case UnavailablePlaybackSource(:final reason):
        throw TrackDownloadException('Поток недоступен для загрузки: $reason');
    }

    // Run Rust Symphonia + RustFFT BPM analysis in background isolate.
    onProgress?.call(const DownloadProgress(stage: DownloadStage.analyzingBpm));
    double? detectedBpm = track.bpm;
    final bpmService = _context.tryGet<BpmAnalyzerService>('dsp:bpm');
    if (bpmService != null) {
      try {
        final rawBpm = await bpmService.analyzeFileBpmAsync(targetFile.path);
        if (rawBpm.isFinite && rawBpm > 0) {
          detectedBpm = double.parse(rawBpm.toStringAsFixed(1));
        }
      } catch (_) {
        // Keep existing BPM (or null) if file codec/duration cannot produce BPM.
      }
    }

    onProgress?.call(const DownloadProgress(stage: DownloadStage.saving));
    final cachedTrack = track.copyWith(
      localPath: targetFile.path,
      bpm: detectedBpm,
      playbackSource: LocalFileSource(targetFile.path),
    );
    await _isar.upsertTrack(CachedTrack.fromEntity(cachedTrack));

    onProgress?.call(const DownloadProgress(stage: DownloadStage.completed));
    return cachedTrack;
  }

  Future<String?> _findExistingOfflineFile(Track track) async {
    final record = await _isar.getTrack(track.source, track.sourceId);
    final storedPath = record?.localPath;
    if (storedPath != null) {
      if (OfflineCachePolicy.isValidAudioFile(storedPath)) return storedPath;
      // The metadata said "offline" but the file is gone/corrupt. Self-heal
      // the record so the UI stops showing the offline tag and download works.
      record!.localPath = null;
      await _isar.upsertTrack(record);
    }
    if (OfflineCachePolicy.isValidAudioFile(track.localPath)) {
      return track.localPath;
    }

    // Crash recovery: a completed file can exist without its Isar record.
    final prefix = '${_sanitize(track.source)}_${_sanitize(track.sourceId)}.';
    try {
      if (await _cacheDirectory.exists()) {
        await for (final entity in _cacheDirectory.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.endsWith('.part')) continue;
          if (name.startsWith(prefix) &&
              OfflineCachePolicy.isValidFile(entity)) {
            return entity.path;
          }
        }
      }
    } catch (_) {
      // Fall through to a normal download if the cache folder is unreadable.
    }
    return null;
  }

  Future<PlaybackSource> _resolvePlaybackSource(Track track) async {
    final existingLocal = track.localPath;
    if (OfflineCachePolicy.isValidAudioFile(existingLocal)) {
      return LocalFileSource(existingLocal!);
    }
    if (track.playbackSource != null) {
      return track.playbackSource!;
    }
    final source = MusicSourceCatalog(_context).findById(track.source);
    if (source == null) {
      return UnavailablePlaybackSource('Источник "${track.source}" не найден.');
    }
    return source.resolvePlayback(track.sourceId);
  }

  Future<File> _downloadAtomic({
    required Track track,
    required Uri uri,
    required Map<String, String> headers,
    void Function(DownloadProgress progress)? onProgress,
  }) async {
    final ownsClient = _httpClient == null;
    final clientFactory = _context.tryGet<http.Client Function()>(
      'system:http_client_factory',
    );
    final client = _httpClient ?? clientFactory?.call() ?? http.Client();
    File? tempFile;

    try {
      final request = http.Request('GET', uri)..headers.addAll(headers);
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw TrackDownloadException(
          'Сервер вернул HTTP ${response.statusCode} при загрузке аудио.',
        );
      }

      final ct = (response.headers['content-type'] ?? '').toLowerCase();
      if (ct.contains('xml') || ct.contains('html') || ct.contains('json')) {
        throw TrackDownloadException(
          'Сервер вернул метаданные ($ct) вместо аудиопотока.',
        );
      }

      final ext = _inferExtension(
        uri: uri,
        contentType: response.headers['content-type'],
      );
      final safeName =
          '${_sanitize(track.source)}_${_sanitize(track.sourceId)}';
      final sep = Platform.pathSeparator;
      final finalPath = '${_cacheDirectory.path}$sep$safeName.$ext';
      tempFile = File('$finalPath.part');

      final sink = tempFile.openWrite();
      var received = 0;
      var checkedHeader = false;
      final total = response.contentLength;

      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 45),
        )) {
          if (!checkedHeader && chunk.isNotEmpty) {
            int? firstNonWs;
            for (final b in chunk) {
              if (b != 0x20 && b != 0x0A && b != 0x0D && b != 0x09) {
                firstNonWs = b;
                break;
              }
            }
            if (firstNonWs != null) {
              checkedHeader = true;
              // Reject XML (<download-info> / <html>) or JSON error bodies saved as audio.
              if (firstNonWs == 0x3C || firstNonWs == 0x7B) {
                throw TrackDownloadException(
                  'Получен текстовый/XML-ответ вместо аудиоданных.',
                );
              }
            }
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(
            DownloadProgress(
              stage: DownloadStage.downloading,
              receivedBytes: received,
              totalBytes: total,
            ),
          );
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (received == 0) {
        throw TrackDownloadException('Загружен пустой аудиофайл.');
      }
      if (total != null && total > 0 && received < total) {
        throw TrackDownloadException(
          'Загрузка аудио оборвалась ($received из $total байт).',
        );
      }

      final target = File(finalPath);
      if (target.existsSync()) {
        await target.delete();
      }
      return await tempFile.rename(finalPath);
    } catch (error) {
      if (tempFile != null && tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      if (error is TrackDownloadException) rethrow;
      throw TrackDownloadException('Ошибка загрузки: $error');
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  static String _sanitize(String raw) {
    final clean = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return clean.isEmpty ? 'item' : clean;
  }

  static String _inferExtension({required Uri uri, String? contentType}) {
    final ct = contentType?.toLowerCase() ?? '';
    if (ct.contains('audio/wav') || ct.contains('audio/x-wav')) return 'wav';
    if (ct.contains('audio/mpeg') || ct.contains('audio/mp3')) return 'mp3';
    if (ct.contains('audio/flac')) return 'flac';
    if (ct.contains('audio/webm')) return 'webm';
    if (ct.contains('audio/opus')) return 'opus';
    if (ct.contains('audio/ogg')) return 'ogg';
    if (ct.contains('audio/mp4') || ct.contains('audio/aac')) return 'm4a';

    final path = uri.path.toLowerCase();
    for (final ext in const [
      'm4a',
      'mp3',
      'flac',
      'ogg',
      'opus',
      'webm',
      'wav',
      'aac',
    ]) {
      if (path.endsWith('.$ext')) return ext;
    }
    return 'm4a';
  }
}
