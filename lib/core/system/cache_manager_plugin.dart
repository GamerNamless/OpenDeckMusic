import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:path_provider/path_provider.dart';

import '../di/database_provider.dart';
import '../di/kernel_provider.dart';
import '../logging/app_logger.dart';
import '../update/system_update_plugin.dart';
import '../update/update_installer.dart';

enum CacheBucketKind {
  tempAndUpdates(
    'Временные файлы и обновления',
    'Старые установщики, .part-файлы и media-temp. Треки не затрагиваются.',
    isSafeByDefault: true,
  ),
  imageCache(
    'Кэш обложек и текстов (.lrc)',
    'Миниатюры, дисковый кэш обложек и тексты песен. Подгрузятся заново при просмотре.',
    isSafeByDefault: true,
  ),
  logsAndReports(
    'Старые логи и отчёты',
    'Диагностические дампы и архивы отчётов. Настройки и база не трогаются.',
    isSafeByDefault: true,
  ),
  offlineAudio(
    'Оффлайн-треки (аудиокэш)',
    'ТОЛЬКО файлы внутри кэша приложения. Лайки, плейлисты и закреплённые защищены. Локальные папки пользователя никогда не трогаются.',
    isSafeByDefault: false,
  );

  const CacheBucketKind(
    this.title,
    this.description, {
    required this.isSafeByDefault,
  });

  final String title;
  final String description;
  final bool isSafeByDefault;
}

@immutable
class CacheBucketReport {
  const CacheBucketReport({
    required this.kind,
    required this.bytes,
    required this.fileCount,
    this.protectedBytes = 0,
    this.protectedFileCount = 0,
  });

  final CacheBucketKind kind;
  final int bytes;
  final int fileCount;
  final int protectedBytes;
  final int protectedFileCount;

  int get cleanableBytes =>
      (bytes - protectedBytes).clamp(0, bytes);
  int get cleanableFileCount =>
      (fileCount - protectedFileCount).clamp(0, fileCount);
}

@immutable
class CacheScanSummary {
  const CacheScanSummary({
    this.buckets = const <CacheBucketKind, CacheBucketReport>{},
    this.scannedAt,
  });

  final Map<CacheBucketKind, CacheBucketReport> buckets;
  final DateTime? scannedAt;

  int get totalBytes => buckets.values.fold(0, (s, b) => s + b.bytes);
  int get safeCleanableBytes => buckets.values
      .where((b) => b.kind.isSafeByDefault)
      .fold(0, (s, b) => s + b.cleanableBytes);
  int get offlineAudioBytes =>
      buckets[CacheBucketKind.offlineAudio]?.bytes ?? 0;
  int get unprotectedAudioBytes =>
      buckets[CacheBucketKind.offlineAudio]?.cleanableBytes ?? 0;
  int get unprotectedAudioCount =>
      buckets[CacheBucketKind.offlineAudio]?.cleanableFileCount ?? 0;
  int get protectedAudioCount =>
      buckets[CacheBucketKind.offlineAudio]?.protectedFileCount ?? 0;
}

@immutable
class CacheCleanupResult {
  const CacheCleanupResult({
    required this.removedFiles,
    required this.freedBytes,
    required this.skippedProtectedFiles,
  });

  final int removedFiles;
  final int freedBytes;
  final int skippedProtectedFiles;
}

@immutable
class CacheManagerState {
  const CacheManagerState({
    this.isScanning = false,
    this.isCleaning = false,
    this.summary = const CacheScanSummary(),
    this.pinnedTrackKeys = const <String>{},
    this.lastMessage,
    this.autoCleanTempOnStart = true,
    this.maxUnprotectedAudioMb = 0,
  });

  final bool isScanning;
  final bool isCleaning;
  final CacheScanSummary summary;
  final Set<String> pinnedTrackKeys;
  final String? lastMessage;
  final bool autoCleanTempOnStart;
  /// `0` = unlimited (NEVER auto-delete cached audio unless user opts in).
  final int maxUnprotectedAudioMb;

  CacheManagerState copyWith({
    bool? isScanning,
    bool? isCleaning,
    CacheScanSummary? summary,
    Set<String>? pinnedTrackKeys,
    String? lastMessage,
    bool clearMessage = false,
    bool? autoCleanTempOnStart,
    int? maxUnprotectedAudioMb,
  }) {
    return CacheManagerState(
      isScanning: isScanning ?? this.isScanning,
      isCleaning: isCleaning ?? this.isCleaning,
      summary: summary ?? this.summary,
      pinnedTrackKeys: pinnedTrackKeys ?? this.pinnedTrackKeys,
      lastMessage: clearMessage ? null : (lastMessage ?? this.lastMessage),
      autoCleanTempOnStart: autoCleanTempOnStart ?? this.autoCleanTempOnStart,
      maxUnprotectedAudioMb:
          maxUnprotectedAudioMb ?? this.maxUnprotectedAudioMb,
    );
  }
}

/// Safe storage inspector and cleaner (`system:cache_manager`).
///
/// Safety guarantees:
/// 1. Only ever deletes files strictly inside app-owned cache/temp directories.
/// 2. User folders from `music_source:local_files` are NEVER scanned for deletion.
/// 3. Cached offline audio tracks are NEVER removed by safe clean or default LRU.
/// 4. Liked tracks, playlist members, and pinned tracks are always protected.
class CacheManagerService {
  CacheManagerService({
    required this.autoCleanTempOnStart,
    required this.maxUnprotectedAudioMb,
    this.logHub,
    this.tempDirProvider,
    this.audioCacheDirProvider,
    this.supportDirProvider,
    this.protectedPathsProvider,
    this.onAudioCacheFilesRemoved,
    this.isUpdateBusy,
    this.clearFlutterImageCache = true,
  }) : state = ValueNotifier<CacheManagerState>(
         CacheManagerState(
           autoCleanTempOnStart: autoCleanTempOnStart,
           maxUnprotectedAudioMb: maxUnprotectedAudioMb,
         ),
       );

  static const serviceName = 'system:cache_manager';
  static const _prefsFileName = 'opendeck_cache_manager.json';

  final bool autoCleanTempOnStart;
  final int maxUnprotectedAudioMb;
  final AppLogHub? logHub;
  final Future<Directory> Function()? tempDirProvider;
  final Future<Directory> Function()? audioCacheDirProvider;
  final Future<Directory> Function()? supportDirProvider;
  final Future<Set<String>> Function(Set<String> pinnedKeys)?
  protectedPathsProvider;
  final Future<void> Function(Set<String> removedPaths)?
  onAudioCacheFilesRemoved;
  /// When true, `opendeck_updates/` is skipped so active downloads are never deleted.
  final bool Function()? isUpdateBusy;
  final bool clearFlutterImageCache;

  final ValueNotifier<CacheManagerState> state;
  bool _disposed = false;
  Future<void>? _prefsLoadFuture;

  bool get isDisposed => _disposed;

  static String _normalizePath(String raw) {
    var normalized = File(raw).absolute.path.replaceAll('\\', '/');
    while (normalized.endsWith('/') && normalized.length > 1) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// Strict directory boundary guard preventing accidental deletion outside
  /// app-owned cache/temp folders (e.g. user's local Music directory).
  static bool isStrictlyInside(String candidatePath, String rootDirPath) {
    final candidate = _normalizePath(candidatePath);
    final root = _normalizePath(rootDirPath);
    return candidate.startsWith('$root/');
  }

  Future<Directory?> _safeTempDir() async {
    try {
      return await (tempDirProvider?.call() ?? getTemporaryDirectory());
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> _safeAudioCacheDir() async {
    try {
      return await (audioCacheDirProvider?.call() ??
          getApplicationCacheDirectory());
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> _safeSupportDir() async {
    try {
      return await (supportDirProvider?.call() ??
          getApplicationSupportDirectory());
    } catch (_) {
      return null;
    }
  }

  Future<void> loadPreferences() {
    return _prefsLoadFuture ??= _loadPreferencesImpl();
  }

  Future<void> _loadPreferencesImpl() async {
    final support = await _safeSupportDir();
    if (support == null || _disposed) return;
    try {
      final file = File(
        '${support.path}${Platform.pathSeparator}$_prefsFileName',
      );
      if (!file.existsSync()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map && !_disposed) {
        final pinnedRaw = decoded['pinnedTrackKeys'];
        final pinned = pinnedRaw is List
            ? Set<String>.unmodifiable(pinnedRaw.whereType<String>())
            : const <String>{};
        state.value = state.value.copyWith(pinnedTrackKeys: pinned);
      }
    } catch (_) {}
  }

  Future<void> togglePinnedTrack(String trackKey) async {
    final next = Set<String>.from(state.value.pinnedTrackKeys);
    if (!next.remove(trackKey)) next.add(trackKey);
    if (!_disposed) {
      state.value = state.value.copyWith(
        pinnedTrackKeys: Set<String>.unmodifiable(next),
      );
    }
    final support = await _safeSupportDir();
    if (support != null) {
      try {
        final file = File(
          '${support.path}${Platform.pathSeparator}$_prefsFileName',
        );
        await file.writeAsString(
          jsonEncode(<String, Object?>{
            'pinnedTrackKeys': next.toList(),
          }),
          flush: true,
        );
      } catch (_) {}
    }
  }

  static List<Directory> _dedupeDirs(List<Directory> dirs) {
    final seen = <String>{};
    final out = <Directory>[];
    for (final d in dirs) {
      if (seen.add(_normalizePath(d.path))) {
        out.add(d);
      }
    }
    return out;
  }

  List<Directory> _tempSubdirs(Directory? tempDir, Directory? cacheDir) {
    final dirs = <Directory>[];
    final updateBusy = isUpdateBusy?.call() ?? false;
    if (tempDir != null) {
      if (!updateBusy) {
        dirs.add(
          Directory('${tempDir.path}${Platform.pathSeparator}opendeck_updates'),
        );
      }
      dirs.add(Directory('${tempDir.path}${Platform.pathSeparator}media-temp'));
    }
    if (cacheDir != null) {
      dirs.add(
        Directory('${cacheDir.path}${Platform.pathSeparator}media-temp'),
      );
    }
    return _dedupeDirs(dirs);
  }

  List<Directory> _imageSubdirs(Directory? cacheDir, Directory? tempDir) {
    final dirs = <Directory>[];
    if (cacheDir != null) {
      dirs.add(Directory('${cacheDir.path}${Platform.pathSeparator}covers'));
      dirs.add(Directory('${cacheDir.path}${Platform.pathSeparator}lyrics'));
      dirs.add(
        Directory('${cacheDir.path}${Platform.pathSeparator}image_cache'),
      );
    }
    if (tempDir != null) {
      dirs.add(
        Directory('${tempDir.path}${Platform.pathSeparator}opendeck_covers'),
      );
    }
    return _dedupeDirs(dirs);
  }

  List<Directory> _logSubdirs(Directory? supportDir, Directory? cacheDir) {
    final dirs = <Directory>[];
    if (supportDir != null) {
      dirs.add(Directory('${supportDir.path}${Platform.pathSeparator}logs'));
      dirs.add(
        Directory('${supportDir.path}${Platform.pathSeparator}diagnostics'),
      );
    }
    if (cacheDir != null) {
      dirs.add(Directory('${cacheDir.path}${Platform.pathSeparator}logs'));
    }
    return _dedupeDirs(dirs);
  }

  static const _audioExtensions = <String>{
    '.mp3',
    '.m4a',
    '.aac',
    '.flac',
    '.ogg',
    '.opus',
    '.wav',
    '.webm',
  };

  bool _isAudioFile(File file) {
    final lower = file.path.toLowerCase();
    return _audioExtensions.any(lower.endsWith);
  }

  List<File> _listFilesSafe(Directory dir) {
    if (!dir.existsSync()) return const <File>[];
    final files = <File>[];
    try {
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File && isStrictlyInside(entity.path, dir.path)) {
          files.add(entity);
        }
      }
    } catch (_) {}
    return files;
  }

  Future<CacheScanSummary> scan({bool clearMessage = true}) async {
    if (_prefsLoadFuture != null) await _prefsLoadFuture;
    if (_disposed) return state.value.summary;
    state.value = state.value.copyWith(
      isScanning: true,
      clearMessage: clearMessage,
    );
    try {
      final tempDir = await _safeTempDir();
      final cacheDir = await _safeAudioCacheDir();
      final supportDir = await _safeSupportDir();

      // 1. Temp & Updates
      var tempBytes = 0;
      var tempCount = 0;
      for (final dir in _tempSubdirs(tempDir, cacheDir)) {
        for (final file in _listFilesSafe(dir)) {
          try {
            tempBytes += file.lengthSync();
            tempCount++;
          } catch (_) {}
        }
      }

      // 2. Image Cache
      var imgBytes = 0;
      var imgCount = 0;
      for (final dir in _imageSubdirs(cacheDir, tempDir)) {
        for (final file in _listFilesSafe(dir)) {
          try {
            imgBytes += file.lengthSync();
            imgCount++;
          } catch (_) {}
        }
      }
      if (clearFlutterImageCache) {
        try {
          imgBytes += PaintingBinding.instance.imageCache.currentSizeBytes;
        } catch (_) {}
      }

      // 3. Logs & Diagnostics
      var logBytes = 0;
      var logCount = 0;
      for (final dir in _logSubdirs(supportDir, cacheDir)) {
        for (final file in _listFilesSafe(dir)) {
          try {
            logBytes += file.lengthSync();
            logCount++;
          } catch (_) {}
        }
      }

      // 4. Offline Audio Cache (ONLY directly inside app audioCacheDir!)
      var audioBytes = 0;
      var audioCount = 0;
      var protectedBytes = 0;
      var protectedCount = 0;
      Set<String> protectedSet = const <String>{};
      try {
        protectedSet =
            (await protectedPathsProvider?.call(state.value.pinnedTrackKeys)) ??
            const <String>{};
      } catch (_) {}
      final normalizedProtected = protectedSet.map(_normalizePath).toSet();

      if (cacheDir != null && cacheDir.existsSync()) {
        for (final entity in cacheDir.listSync(
          recursive: false,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          if (!_isAudioFile(entity)) continue;
          if (!isStrictlyInside(entity.path, cacheDir.path)) continue;
          try {
            final len = entity.lengthSync();
            audioBytes += len;
            audioCount++;
            if (normalizedProtected.contains(_normalizePath(entity.path))) {
              protectedBytes += len;
              protectedCount++;
            }
          } catch (_) {}
        }
      }

      final summary = CacheScanSummary(
        scannedAt: DateTime.now(),
        buckets: <CacheBucketKind, CacheBucketReport>{
          CacheBucketKind.tempAndUpdates: CacheBucketReport(
            kind: CacheBucketKind.tempAndUpdates,
            bytes: tempBytes,
            fileCount: tempCount,
          ),
          CacheBucketKind.imageCache: CacheBucketReport(
            kind: CacheBucketKind.imageCache,
            bytes: imgBytes,
            fileCount: imgCount,
          ),
          CacheBucketKind.logsAndReports: CacheBucketReport(
            kind: CacheBucketKind.logsAndReports,
            bytes: logBytes,
            fileCount: logCount,
          ),
          CacheBucketKind.offlineAudio: CacheBucketReport(
            kind: CacheBucketKind.offlineAudio,
            bytes: audioBytes,
            fileCount: audioCount,
            protectedBytes: protectedBytes,
            protectedFileCount: protectedCount,
          ),
        },
      );
      if (!_disposed) {
        state.value = state.value.copyWith(
          isScanning: false,
          summary: summary,
        );
      }
      return summary;
    } catch (error) {
      if (!_disposed) {
        state.value = state.value.copyWith(
          isScanning: false,
          lastMessage: 'Не удалось просканировать кэш: $error',
        );
      }
      return state.value.summary;
    }
  }

  /// Cleans ONLY the explicitly requested [buckets].
  ///
  /// For [CacheBucketKind.offlineAudio], callers MUST pass
  /// `allowDeleteUnprotectedAudio: true` — otherwise audio files are skipped
  /// unconditionally. Protected files (liked / in playlists / pinned) are
  /// ALWAYS skipped even when `allowDeleteUnprotectedAudio` is `true`.
  Future<CacheCleanupResult> clean({
    required Set<CacheBucketKind> buckets,
    bool allowDeleteUnprotectedAudio = false,
  }) async {
    if (_prefsLoadFuture != null) await _prefsLoadFuture;
    if (_disposed || state.value.isCleaning) {
      return const CacheCleanupResult(
        removedFiles: 0,
        freedBytes: 0,
        skippedProtectedFiles: 0,
      );
    }

    state.value = state.value.copyWith(isCleaning: true, clearMessage: true);
    var removedFiles = 0;
    var freedBytes = 0;
    var skippedProtected = 0;
    final removedAudioPaths = <String>{};

    try {
      final tempDir = await _safeTempDir();
      final cacheDir = await _safeAudioCacheDir();
      final supportDir = await _safeSupportDir();

      void deleteDirContents(Directory rootDir) {
        for (final file in _listFilesSafe(rootDir)) {
          if (!isStrictlyInside(file.path, rootDir.path)) continue;
          try {
            final len = file.lengthSync();
            file.deleteSync();
            removedFiles++;
            freedBytes += len;
          } catch (_) {}
        }
      }

      if (buckets.contains(CacheBucketKind.tempAndUpdates)) {
        for (final dir in _tempSubdirs(tempDir, cacheDir)) {
          deleteDirContents(dir);
        }
      }

      if (buckets.contains(CacheBucketKind.imageCache)) {
        for (final dir in _imageSubdirs(cacheDir, tempDir)) {
          deleteDirContents(dir);
        }
        if (clearFlutterImageCache) {
          try {
            final ic = PaintingBinding.instance.imageCache;
            freedBytes += ic.currentSizeBytes;
            ic.clear();
            ic.clearLiveImages();
          } catch (_) {}
        }
      }

      if (buckets.contains(CacheBucketKind.logsAndReports)) {
        for (final dir in _logSubdirs(supportDir, cacheDir)) {
          deleteDirContents(dir);
        }
      }

      if (buckets.contains(CacheBucketKind.offlineAudio) &&
          allowDeleteUnprotectedAudio &&
          cacheDir != null &&
          cacheDir.existsSync()) {
        // Fail-closed: if the protection list (likes/playlists/pinned) cannot
        // be resolved from Isar, NEVER risk deleting protected offline tracks.
        Set<String>? protectedSet;
        try {
          protectedSet = protectedPathsProvider == null
              ? const <String>{}
              : await protectedPathsProvider!(state.value.pinnedTrackKeys);
        } catch (err) {
          logHub?.warning(
            'CacheManager',
            'Очистка аудиокэша отменена: не удалось проверить защищённые треки ($err)',
          );
          protectedSet = null;
        }
        if (protectedSet != null) {
          final normalizedProtected = protectedSet.map(_normalizePath).toSet();

          for (final entity in cacheDir.listSync(
            recursive: false,
            followLinks: false,
          )) {
            if (entity is! File) continue;
            if (!_isAudioFile(entity)) continue;
            if (!isStrictlyInside(entity.path, cacheDir.path)) continue;
            if (normalizedProtected.contains(_normalizePath(entity.path))) {
              skippedProtected++;
              continue;
            }
            try {
              final len = entity.lengthSync();
              final absPath = entity.absolute.path;
              entity.deleteSync();
              removedAudioPaths.add(absPath);
              removedFiles++;
              freedBytes += len;
            } catch (_) {}
          }

          if (removedAudioPaths.isNotEmpty) {
            await onAudioCacheFilesRemoved?.call(removedAudioPaths);
          }
        }
      }

      final mb = (freedBytes / (1024 * 1024)).toStringAsFixed(1);
      final msg =
          'Очищено файлов: $removedFiles ($mb МБ)'
          '${skippedProtected > 0 ? ' • защищено треков: $skippedProtected' : ''}';
      logHub?.info('CacheManager', msg);

      if (!_disposed) {
        state.value = state.value.copyWith(isCleaning: false, lastMessage: msg);
      }
      await scan(clearMessage: false);
      return CacheCleanupResult(
        removedFiles: removedFiles,
        freedBytes: freedBytes,
        skippedProtectedFiles: skippedProtected,
      );
    } catch (error) {
      if (!_disposed) {
        state.value = state.value.copyWith(
          isCleaning: false,
          lastMessage: 'Ошибка очистки кэша: $error',
        );
      }
      return CacheCleanupResult(
        removedFiles: removedFiles,
        freedBytes: freedBytes,
        skippedProtectedFiles: skippedProtected,
      );
    }
  }

  /// Cleans strictly safe temporary buckets (NEVER touches audio tracks!).
  Future<CacheCleanupResult> cleanSafeOnly() {
    return clean(
      buckets: const <CacheBucketKind>{
        CacheBucketKind.tempAndUpdates,
        CacheBucketKind.imageCache,
        CacheBucketKind.logsAndReports,
      },
      allowDeleteUnprotectedAudio: false,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    state.dispose();
  }
}

/// Kernel module (`system:cache_manager`).
class CacheManagerPlugin implements Plugin {
  CacheManagerPlugin({
    this.logHub,
    this.audioCacheDirProvider,
    this.protectedPathsProvider,
    this.onAudioCacheFilesRemoved,
    this.allowAutoTempClean = false,
  });

  static const pluginId = 'system:cache_manager';
  static const serviceName = CacheManagerService.serviceName;

  final AppLogHub? logHub;
  final Future<Directory> Function()? audioCacheDirProvider;
  final Future<Set<String>> Function(Set<String> pinnedKeys)?
  protectedPathsProvider;
  final Future<void> Function(Set<String> removedPaths)?
  onAudioCacheFilesRemoved;
  final bool allowAutoTempClean;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final autoCleanTemp =
        ctx.configValue<bool>('autoCleanTempOnStart', true) ?? true;
    final maxAudioMb =
        (ctx.configValue<int>('maxUnprotectedAudioMb', 0) ?? 0).clamp(0, 65536);

    final service = CacheManagerService(
      autoCleanTempOnStart: autoCleanTemp,
      maxUnprotectedAudioMb: maxAudioMb,
      logHub: logHub,
      audioCacheDirProvider: audioCacheDirProvider,
      protectedPathsProvider: protectedPathsProvider,
      onAudioCacheFilesRemoved: onAudioCacheFilesRemoved,
      isUpdateBusy: () {
        final installState = ctx
            .tryGet<SystemUpdateService>(SystemUpdatePlugin.serviceName)
            ?.state
            .value
            .installState;
        if (installState == null) return false;
        return installState.isBusy ||
            installState.stage == UpdateInstallStage.needsPermission ||
            installState.stage == UpdateInstallStage.readyToOpen;
      },
    );

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<CacheManagerService>(serviceName, service);
      if (allowAutoTempClean) {
        unawaited(service.loadPreferences());
        if (autoCleanTemp) {
          ctx.trackTimer(
            Timer(const Duration(seconds: 6), () {
              unawaited(
                service.clean(
                  buckets: const <CacheBucketKind>{
                    CacheBucketKind.tempAndUpdates,
                  },
                ),
              );
            }),
          );
        }
      }
    });
  }

  @override
  Future<void> dispose() async {}
}

/// Resolves protected audio cache paths (liked tracks, tracks inside playlists,
/// and explicitly pinned track keys) from Isar. Throws on DB failure so cleanup
/// fails closed instead of treating all offline tracks as unprotected.
final protectedAudioPathsProvider =
    Provider<Future<Set<String>> Function(Set<String>)>((ref) {
      return (Set<String> pinnedKeys) async {
        final protected = <String>{};
        final isar = await ref.read(isarServiceProvider.future);
        final likes = isar
            .getLikesSync(onlyLiked: true)
            .map((l) => l.likeKey)
            .toSet();
        final inPlaylists = <String>{};
        for (final pl in isar.getPlaylistsSync()) {
          inPlaylists.addAll(pl.trackKeys);
        }
        for (final t in isar.getAllTracksSync()) {
          final path = t.localPath;
          if (path == null || path.isEmpty) continue;
          if (likes.contains(t.trackKey) ||
              inPlaylists.contains(t.trackKey) ||
              pinnedKeys.contains(t.trackKey)) {
            protected.add(path);
          }
        }
        return protected;
      };
    });

/// Clears `localPath` metadata in Isar when user explicitly removes unprotected
/// audio files from app cache so Library immediately shows them as online-only.
final onAudioCacheFilesRemovedProvider =
    Provider<Future<void> Function(Set<String>)>((ref) {
      return (Set<String> removedPaths) async {
        try {
          final isar = await ref.read(isarServiceProvider.future);
          final normalizedRemoved = removedPaths
              .map((p) => p.replaceAll('\\', '/').toLowerCase())
              .toSet();
          final toUpdate = isar.getAllTracksSync().where((t) {
            final lp = t.localPath;
            if (lp == null || lp.isEmpty) return false;
            return normalizedRemoved.contains(
              File(lp).absolute.path.replaceAll('\\', '/').toLowerCase(),
            );
          }).toList();
          for (final track in toUpdate) {
            track.localPath = null;
          }
          if (toUpdate.isNotEmpty) {
            await isar.upsertTracks(toUpdate);
          }
        } catch (_) {}
      };
    });

/// Controls whether `system:cache_manager` runs background temp cleanup at launch.
/// Enabled only in `main.dart` (false in headless tests).
final allowAutoTempCleanProvider = Provider<bool>((ref) => false);

class CacheManagerController extends Notifier<CacheManagerState> {
  CacheManagerService? _boundService;
  ValueListenable<CacheManagerState>? _bound;
  VoidCallback? _listener;

  @override
  CacheManagerState build() {
    ref.onDispose(_unbind);
    final service = ref
        .watch(kernelProvider)
        .value
        ?.context
        .tryGet<CacheManagerService>(CacheManagerService.serviceName);
    _unbind();
    if (service == null || service.isDisposed) {
      return const CacheManagerState();
    }
    _boundService = service;
    _bound = service.state;
    _listener = () {
      if (ref.mounted && !service.isDisposed) state = service.state.value;
    };
    _bound!.addListener(_listener!);
    return service.state.value;
  }

  void _unbind() {
    try {
      if (_bound != null &&
          _listener != null &&
          _boundService?.isDisposed != true) {
        _bound!.removeListener(_listener!);
      }
    } catch (_) {
    } finally {
      _boundService = null;
      _bound = null;
      _listener = null;
    }
  }

  CacheManagerService? _service() => ref
      .read(kernelProvider)
      .value
      ?.context
      .tryGet<CacheManagerService>(CacheManagerService.serviceName);

  Future<CacheScanSummary?> scan() async => _service()?.scan();

  Future<CacheCleanupResult?> cleanSafeOnly() async =>
      _service()?.cleanSafeOnly();

  Future<CacheCleanupResult?> cleanSelected(
    Set<CacheBucketKind> buckets, {
    bool allowDeleteUnprotectedAudio = false,
  }) async => _service()?.clean(
    buckets: buckets,
    allowDeleteUnprotectedAudio: allowDeleteUnprotectedAudio,
  );

  Future<void> togglePin(String trackKey) async =>
      _service()?.togglePinnedTrack(trackKey);
}

final cacheManagerControllerProvider =
    NotifierProvider<CacheManagerController, CacheManagerState>(
      CacheManagerController.new,
    );
