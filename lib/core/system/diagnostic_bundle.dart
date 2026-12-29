import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import '../di/kernel_provider.dart';
import '../logging/app_logger.dart';
import '../update/update_checker.dart';

/// Builds a token-free diagnostic ZIP bundle (logs + plugin versions + OS info)
/// safe for attaching to GitHub issues or sharing for troubleshooting.
Future<File> exportDiagnosticBundle({
  required List<AppLogEntry> logs,
  required KernelRuntimeState? kernel,
}) async {
  final dir = await getApplicationDocumentsDirectory();
  final stamp = DateTime.now()
      .toUtc()
      .toIso8601String()
      .replaceAll(':', '-')
      .replaceAll('.', '-');
  final archive = Archive();

  final meta = <String, Object?>{
    'appVersion': UpdateChecker.currentAppVersion.toString(),
    'os': Platform.operatingSystem,
    'osVersion': Platform.operatingSystemVersion,
    'createdAt': DateTime.now().toUtc().toIso8601String(),
    'profile': kernel?.profile.name,
    'mountedPlugins': kernel?.mountedPluginIds ?? const <String>[],
    'services': kernel?.providedServices.toList() ?? const <String>[],
  };
  final metaBytes = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(meta),
  );
  archive.addFile(ArchiveFile('system_info.json', metaBytes.length, metaBytes));

  final logText = AppLogHub.redactSecrets(
    logs.map((e) => e.formatLine()).join('\n'),
  );
  final logBytes = utf8.encode(logText);
  archive.addFile(ArchiveFile('app_logs.log', logBytes.length, logBytes));

  final encoded = ZipEncoder().encode(archive);
  await dir.create(recursive: true);
  final outFile = File(
    '${dir.path}${Platform.pathSeparator}opendeck_diagnostics_$stamp.zip',
  );
  await outFile.writeAsBytes(encoded, flush: true);
  return outFile;
}
