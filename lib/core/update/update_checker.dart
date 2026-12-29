import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Semantic version + optional build number (`major.minor.patch+build`).
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.buildNumber = 0,
  });

  final int major;
  final int minor;
  final int patch;
  final int buildNumber;

  static AppVersion? tryParse(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final buildSplit = cleaned.split('+');
    final core = buildSplit.first.split('-').first;
    final parts = core.split('.');
    if (parts.length < 2) return null;

    final major = int.tryParse(parts[0]);
    final minor = int.tryParse(parts[1]);
    final patch = parts.length >= 3 ? int.tryParse(parts[2]) : 0;
    final build = buildSplit.length >= 2 ? int.tryParse(buildSplit[1]) ?? 0 : 0;
    if (major == null || minor == null || patch == null) return null;

    return AppVersion(
      major: major,
      minor: minor,
      patch: patch,
      buildNumber: build,
    );
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    return buildNumber.compareTo(other.buildNumber);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  String toString() => buildNumber > 0
      ? '$major.$minor.$patch+$buildNumber'
      : '$major.$minor.$patch';
}

enum UpdateStatus { upToDate, updateAvailable, offline, error }

@immutable
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.latestVersion,
    this.releaseNotes,
    this.downloadUrl,
    this.releasePageUrl,
    this.assetName,
    this.assetSizeBytes,
    this.expectedSha256,
    this.message,
  });

  final UpdateStatus status;
  final AppVersion currentVersion;
  final AppVersion? latestVersion;
  final String? releaseNotes;
  final Uri? downloadUrl;
  final Uri? releasePageUrl;
  final String? assetName;
  final int? assetSizeBytes;
  final String? expectedSha256;
  final String? message;

  bool get hasDirectBinaryAsset {
    final name = (assetName ?? downloadUrl?.pathSegments.lastOrNull ?? '')
        .toLowerCase();
    return name.endsWith('.apk') ||
        name.endsWith('.zip') ||
        name.endsWith('.exe') ||
        name.endsWith('.msix') ||
        name.endsWith('.dmg') ||
        name.endsWith('.appimage') ||
        name.endsWith('.deb') ||
        name.endsWith('.tar.gz');
  }
}

class _SelectedAsset {
  const _SelectedAsset({
    required this.uri,
    this.name,
    this.sizeBytes,
    this.sha256,
  });

  final Uri uri;
  final String? name;
  final int? sizeBytes;
  final String? sha256;
}

/// Non-blocking asynchronous update checker backed by GitHub Releases API
/// with timeout and offline fallback (Section 8.3).
class UpdateChecker {
  UpdateChecker({
    required this.repositorySlug,
    required this.currentVersion,
    this._httpClient,
    TargetPlatform? platformOverride,
    this.timeout = const Duration(seconds: 5),
    this.iosAppStoreUrl,
  }) : _platform = platformOverride ?? defaultTargetPlatform;

  static const currentAppVersion = AppVersion(
    major: 2,
    minor: 0,
    patch: 1,
    buildNumber: 30,
  );

  final String repositorySlug;
  final AppVersion currentVersion;
  final http.Client? _httpClient;
  final TargetPlatform _platform;
  final Duration timeout;
  final Uri? iosAppStoreUrl;

  Future<UpdateCheckResult> checkForUpdates() async {
    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    final apiUri = Uri.https(
      'api.github.com',
      '/repos/$repositorySlug/releases/latest',
    );

    try {
      final response = await client
          .get(
            apiUri,
            headers: const <String, String>{
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'OpenDeckMusic-UpdateChecker',
            },
          )
          .timeout(timeout);

      if (response.statusCode == 404) {
        return UpdateCheckResult(
          status: UpdateStatus.upToDate,
          currentVersion: currentVersion,
          message: 'Опубликованных релизов пока нет.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return UpdateCheckResult(
          status: UpdateStatus.error,
          currentVersion: currentVersion,
          message: 'GitHub API вернул HTTP ${response.statusCode}.',
        );
      }

      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) {
        return UpdateCheckResult(
          status: UpdateStatus.error,
          currentVersion: currentVersion,
          message: 'Некорректный формат ответа GitHub API.',
        );
      }
      final json = decoded;
      final tagName = (json['tag_name'] as String?) ?? '';
      final latest = AppVersion.tryParse(tagName);
      if (latest == null) {
        return UpdateCheckResult(
          status: UpdateStatus.error,
          currentVersion: currentVersion,
          message: 'Некорректная версия релиза: $tagName',
        );
      }

      final htmlUrlStr = json['html_url'] as String?;
      final releasePage = htmlUrlStr != null ? Uri.tryParse(htmlUrlStr) : null;
      final notes = json['body'] as String?;

      if (latest > currentVersion) {
        final selected = _pickPlatformAsset(
          json['assets'] as List? ?? const [],
          releasePage,
        );
        final msg = _platform == TargetPlatform.iOS
            ? 'Доступна версия $latest в App Store.'
            : 'Доступна новая версия $latest.';
        return UpdateCheckResult(
          status: UpdateStatus.updateAvailable,
          currentVersion: currentVersion,
          latestVersion: latest,
          releaseNotes: notes,
          downloadUrl: selected?.uri,
          releasePageUrl: releasePage,
          assetName: selected?.name,
          assetSizeBytes: selected?.sizeBytes,
          expectedSha256: selected?.sha256,
          message: msg,
        );
      }

      return UpdateCheckResult(
        status: UpdateStatus.upToDate,
        currentVersion: currentVersion,
        latestVersion: latest,
        releasePageUrl: releasePage,
        message: 'Установлена актуальная версия ($currentVersion).',
      );
    } on TimeoutException {
      return UpdateCheckResult(
        status: UpdateStatus.offline,
        currentVersion: currentVersion,
        message: 'Нет сети или истёк таймаут проверки обновлений.',
      );
    } on SocketException {
      return UpdateCheckResult(
        status: UpdateStatus.offline,
        currentVersion: currentVersion,
        message: 'Нет подключения к сети.',
      );
    } on http.ClientException {
      return UpdateCheckResult(
        status: UpdateStatus.offline,
        currentVersion: currentVersion,
        message: 'Не удалось связаться с сервером обновлений.',
      );
    } catch (error) {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersion,
        message: 'Ошибка проверки обновлений: $error',
      );
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  _SelectedAsset? _pickPlatformAsset(List<dynamic> assets, Uri? fallback) {
    if (_platform == TargetPlatform.iOS) {
      final iosUri = iosAppStoreUrl ?? fallback;
      return iosUri != null ? _SelectedAsset(uri: iosUri) : null;
    }

    final preferredExtensions = switch (_platform) {
      TargetPlatform.android => const ['.apk'],
      TargetPlatform.windows => const ['.msix', '.exe', '.zip'],
      TargetPlatform.macOS => const ['.dmg', '.zip'],
      TargetPlatform.linux => const ['.appimage', '.tar.gz', '.deb'],
      _ => const <String>[],
    };
    final platformPattern = switch (_platform) {
      TargetPlatform.android => RegExp(r'(?:^|[^a-z0-9])android(?:$|[^a-z0-9])'),
      TargetPlatform.windows => RegExp(
        r'(?:^|[^a-z0-9])(windows|win64|win32|win)(?:$|[^a-z0-9])',
      ),
      TargetPlatform.macOS => RegExp(
        r'(?:^|[^a-z0-9])(macos|darwin|osx|mac)(?:$|[^a-z0-9])',
      ),
      TargetPlatform.linux => RegExp(r'(?:^|[^a-z0-9])linux(?:$|[^a-z0-9])'),
      _ => null,
    };
    final otherPlatformPattern = switch (_platform) {
      TargetPlatform.android => RegExp(
        r'(?:^|[^a-z0-9])(windows|win64|win32|win|macos|darwin|osx|linux)(?:$|[^a-z0-9])',
      ),
      TargetPlatform.windows => RegExp(
        r'(?:^|[^a-z0-9])(android|macos|darwin|osx|linux)(?:$|[^a-z0-9])',
      ),
      TargetPlatform.macOS => RegExp(
        r'(?:^|[^a-z0-9])(android|windows|win64|win32|win|linux)(?:$|[^a-z0-9])',
      ),
      TargetPlatform.linux => RegExp(
        r'(?:^|[^a-z0-9])(android|windows|win64|win32|win|macos|darwin|osx)(?:$|[^a-z0-9])',
      ),
      _ => null,
    };

    _SelectedAsset? parseAsset(Map<String, dynamic> asset) {
      final url = asset['browser_download_url'] as String?;
      final uri = url != null && url.isNotEmpty ? Uri.tryParse(url) : null;
      if (uri == null) return null;
      final name = asset['name'] as String?;
      final sizeRaw = asset['size'];
      final sizeBytes = sizeRaw is int
          ? sizeRaw
          : (sizeRaw is num ? sizeRaw.toInt() : null);
      final digestRaw = (asset['digest'] as String?)?.trim();
      String? sha256;
      if (digestRaw != null && digestRaw.toLowerCase().startsWith('sha256:')) {
        final candidate = digestRaw.substring(7).trim().toLowerCase();
        if (RegExp(r'^[0-9a-f]{64}$').hasMatch(candidate)) {
          sha256 = candidate;
        }
      }
      return _SelectedAsset(
        uri: uri,
        name: name,
        sizeBytes: sizeBytes,
        sha256: sha256,
      );
    }

    final assetList = assets.whereType<Map<String, dynamic>>().toList();
    // Pass 1: match both token-delimited platform hint AND preferred extension
    // (avoids e.g. `darwin` matching `win` or macOS picking Windows `.zip`).
    if (platformPattern != null) {
      for (final ext in preferredExtensions) {
        for (final asset in assetList) {
          final name = ((asset['name'] as String?) ?? '').toLowerCase();
          if (name.endsWith(ext) && platformPattern.hasMatch(name)) {
            final parsed = parseAsset(asset);
            if (parsed != null) return parsed;
          }
        }
      }
    }
    // Pass 2: fallback to extension-only for generic release asset names while
    // never selecting an archive explicitly tagged for a different OS.
    for (final ext in preferredExtensions) {
      for (final asset in assetList) {
        final name = ((asset['name'] as String?) ?? '').toLowerCase();
        if (name.endsWith(ext) &&
            (otherPlatformPattern == null ||
                !otherPlatformPattern.hasMatch(name))) {
          final parsed = parseAsset(asset);
          if (parsed != null) return parsed;
        }
      }
    }
    return fallback != null ? _SelectedAsset(uri: fallback) : null;
  }
}

final updateCheckerProvider = Provider<UpdateChecker>(
  (ref) => UpdateChecker(
    repositorySlug: 'GamerNamless/OpenDeckMusic',
    currentVersion: UpdateChecker.currentAppVersion,
  ),
);
