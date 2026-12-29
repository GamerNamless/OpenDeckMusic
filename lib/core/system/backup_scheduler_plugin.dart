import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/equalizer_plugin.dart';
import '../di/database_provider.dart';
import '../di/kernel_provider.dart';
import '../logging/app_logger.dart';
import '../plugins/plugin_catalog.dart';
import '../theme/app_theme.dart';

@immutable
class BackupSchedulerState {
  const BackupSchedulerState({
    this.enabled = false,
    this.intervalDays = 7,
    this.keepCopies = 5,
    this.targetDirectory,
    this.lastBackupAt,
    this.lastBackupPath,
    this.isRunning = false,
    this.lastError,
  });

  final bool enabled;
  final int intervalDays;
  final int keepCopies;
  final String? targetDirectory;
  final DateTime? lastBackupAt;
  final String? lastBackupPath;
  final bool isRunning;
  final String? lastError;

  BackupSchedulerState copyWith({
    bool? enabled,
    int? intervalDays,
    int? keepCopies,
    String? targetDirectory,
    DateTime? lastBackupAt,
    String? lastBackupPath,
    bool? isRunning,
    String? lastError,
    bool clearError = false,
  }) {
    return BackupSchedulerState(
      enabled: enabled ?? this.enabled,
      intervalDays: intervalDays ?? this.intervalDays,
      keepCopies: keepCopies ?? this.keepCopies,
      targetDirectory: targetDirectory ?? this.targetDirectory,
      lastBackupAt: lastBackupAt ?? this.lastBackupAt,
      lastBackupPath: lastBackupPath ?? this.lastBackupPath,
      isRunning: isRunning ?? this.isRunning,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Lightweight scheduled metadata snapshot module (`system:backup_scheduler`).
/// Exports playlists, likes, track metadata, tags, and appearance settings to
/// JSON (zero audio bloat, zero unencrypted tokens) with automatic rotation.
class BackupSchedulerService {
  BackupSchedulerService({
    required this.enabled,
    required this.intervalDays,
    required this.keepCopies,
    this.targetDirectory,
    this.logHub,
    this.snapshotBuilder,
    this.backupDirProvider,
  }) : state = ValueNotifier<BackupSchedulerState>(
         BackupSchedulerState(
           enabled: enabled,
           intervalDays: intervalDays,
           keepCopies: keepCopies,
           targetDirectory: targetDirectory,
         ),
       );

  static const serviceName = 'system:backup_scheduler';

  final bool enabled;
  final int intervalDays;
  final int keepCopies;
  final String? targetDirectory;
  final AppLogHub? logHub;
  final Future<Map<String, Object?>> Function()? snapshotBuilder;
  final Future<Directory> Function()? backupDirProvider;

  final ValueNotifier<BackupSchedulerState> state;
  bool _disposed = false;
  bool _inFlight = false;

  bool get isDisposed => _disposed;

  Future<Directory> _resolveDir() async {
    if (targetDirectory != null && targetDirectory!.trim().isNotEmpty) {
      final custom = Directory(targetDirectory!.trim());
      if (!custom.existsSync()) await custom.create(recursive: true);
      return custom;
    }
    if (backupDirProvider != null) {
      final d = await backupDirProvider!();
      if (!d.existsSync()) await d.create(recursive: true);
      return d;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(
      '${docs.path}${Platform.pathSeparator}OpenDeckBackups',
    );
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<File?> createSnapshotNow({bool skipIfFresh = false}) async {
    if (_disposed || _inFlight || state.value.isRunning) return null;
    _inFlight = true;
    try {
      final dir = await _resolveDir();
      if (_disposed) return null;
      final existing = _listSnapshots(dir);
      if (skipIfFresh && existing.isNotEmpty) {
        final newestStat = existing.first.statSync();
        if (DateTime.now().difference(newestStat.modified) <
            Duration(days: intervalDays)) {
          if (!_disposed) {
            state.value = state.value.copyWith(
              lastBackupAt: newestStat.modified,
              lastBackupPath: existing.first.path,
            );
          }
          return null;
        }
      }

      if (!_disposed) {
        state.value = state.value.copyWith(isRunning: true, clearError: true);
      }

      final payload =
          (await snapshotBuilder?.call()) ??
          <String, Object?>{
            'format': 'opendeck_meta_backup_v1',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
          };
      if (_disposed) return null;

      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final outFile = File(
        '${dir.path}${Platform.pathSeparator}opendeck_backup_$stamp.json',
      );
      await outFile.writeAsString(jsonEncode(payload), flush: true);

      // Rotate old snapshots keeping newest `keepCopies`.
      final allAfter = _listSnapshots(dir);
      for (var i = keepCopies; i < allAfter.length; i++) {
        try {
          allAfter[i].deleteSync();
        } catch (_) {}
      }

      logHub?.info('Backup', 'Автоснимок сохранён: ${outFile.path}');
      if (!_disposed) {
        state.value = state.value.copyWith(
          isRunning: false,
          lastBackupAt: DateTime.now(),
          lastBackupPath: outFile.path,
        );
      }
      return outFile;
    } catch (error) {
      if (!_disposed) {
        state.value = state.value.copyWith(
          isRunning: false,
          lastError: 'Ошибка авто-бэкапа: $error',
        );
      }
      logHub?.warning('Backup', 'Ошибка авто-бэкапа: $error');
      return null;
    } finally {
      _inFlight = false;
    }
  }

  List<File> _listSnapshots(Directory dir) {
    if (!dir.existsSync()) return const <File>[];
    final files = dir
        .listSync(followLinks: false)
        .whereType<File>()
        .where((f) {
          final name = f.uri.pathSegments.last.toLowerCase();
          return name.startsWith('opendeck_backup_') && name.endsWith('.json');
        })
        .toList();
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return files;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    state.dispose();
  }
}

class BackupSchedulerPlugin implements Plugin {
  BackupSchedulerPlugin({
    this.logHub,
    this.snapshotBuilder,
    this.allowScheduledRuns = false,
  });

  static const pluginId = 'system:backup_scheduler';
  static const serviceName = BackupSchedulerService.serviceName;

  final AppLogHub? logHub;
  final Future<Map<String, Object?>> Function()? snapshotBuilder;
  final bool allowScheduledRuns;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final enabled = ctx.configValue<bool>('enabled', false) ?? false;
    final intervalDays = (ctx.configValue<int>('intervalDays', 7) ?? 7).clamp(
      1,
      90,
    );
    final keepCopies = (ctx.configValue<int>('keepCopies', 5) ?? 5).clamp(
      1,
      30,
    );
    final targetDir = ctx.configValue<String>('targetDirectory', '');

    final service = BackupSchedulerService(
      enabled: enabled,
      intervalDays: intervalDays,
      keepCopies: keepCopies,
      targetDirectory: (targetDir != null && targetDir.trim().isNotEmpty)
          ? targetDir.trim()
          : null,
      logHub: logHub,
      snapshotBuilder: snapshotBuilder,
    );

    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<BackupSchedulerService>(serviceName, service);
      if (allowScheduledRuns && enabled) {
        ctx.trackTimer(
          Timer(const Duration(seconds: 12), () {
            unawaited(service.createSnapshotNow(skipIfFresh: true));
          }),
        );
        ctx.trackTimer(
          Timer.periodic(const Duration(hours: 6), (_) {
            unawaited(service.createSnapshotNow(skipIfFresh: true));
          }),
        );
      }
    });
  }

  @override
  Future<void> dispose() async {}
}

final allowAutoBackupProvider = Provider<bool>((ref) => false);

final backupSnapshotBuilderProvider =
    Provider<Future<Map<String, Object?>> Function()>((ref) {
      return () async {
        final appearance = ref.read(appearanceProvider);
        final styles = ref
            .read(savedStylesProvider)
            .where((s) => !s.isBuiltIn)
            .map((s) => s.toJson())
            .toList();
        final visibility = ref.read(pluginVisibilityProvider).toJson();
        final equalizer = ref.read(equalizerControllerProvider).toJson();
        final isar = await ref.read(isarServiceProvider.future);
        final tracks = await isar.exportTracksJson();
        final playlists = await isar.exportPlaylistsJson();
        final likes = await isar.exportLikesJson();

        return <String, Object?>{
          'format': 'opendeck_meta_backup_v1',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'appearance': appearance.toJson(),
          'customStyles': styles,
          'pluginVisibility': visibility,
          'equalizer': equalizer,
          'tracks': tracks,
          'playlists': playlists,
          'likes': likes,
        };
      };
    });

class BackupSchedulerController extends Notifier<BackupSchedulerState> {
  BackupSchedulerService? _boundService;
  ValueListenable<BackupSchedulerState>? _bound;
  VoidCallback? _listener;

  @override
  BackupSchedulerState build() {
    ref.onDispose(_unbind);
    final service = ref
        .watch(kernelProvider)
        .value
        ?.context
        .tryGet<BackupSchedulerService>(BackupSchedulerService.serviceName);
    _unbind();
    if (service == null || service.isDisposed) {
      return const BackupSchedulerState();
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

  Future<File?> createSnapshotNow() async {
    final service = ref
        .read(kernelProvider)
        .value
        ?.context
        .tryGet<BackupSchedulerService>(BackupSchedulerService.serviceName);
    return service?.createSnapshotNow();
  }
}

final backupSchedulerControllerProvider =
    NotifierProvider<BackupSchedulerController, BackupSchedulerState>(
      BackupSchedulerController.new,
    );
