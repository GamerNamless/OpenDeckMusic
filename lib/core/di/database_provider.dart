import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/local/isar_service.dart';
import '../../data/repositories/music_repository.dart';
import 'kernel_provider.dart';

/// Single-isolate [IsarService] provider for the Flutter app.
/// Overridable in tests with a temporary Isar directory.
final isarServiceProvider = FutureProvider<IsarService>((ref) async {
  final service = await IsarService.open();
  ref.onDispose(() {
    service.close();
  });
  return service;
});

/// Cross-platform audio cache directory (`<appSupportDir>/cache`).
final cacheDirectoryProvider = FutureProvider<Directory>((ref) async {
  final base = await getApplicationSupportDirectory();
  final cacheDir = Directory('${base.path}${Platform.pathSeparator}cache');
  await cacheDir.create(recursive: true);
  return cacheDir;
});

final musicRepositoryProvider = FutureProvider<MusicRepository>((ref) async {
  final kernel = await ref.watch(kernelProvider.future);
  final isar = await ref.watch(isarServiceProvider.future);
  return MusicRepository(context: kernel.context, isarService: isar);
});
