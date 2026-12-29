import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/system/network_proxy_plugin.dart';

/// Computes a crisp, memory-safe decoded pixel width for [logicalSize] using
/// the device pixel ratio (avoiding blurry thumbnails on 3x screens and huge
/// undecoded bitmaps on low-DPI devices).
int optimalCoverCacheWidth(
  BuildContext context,
  double logicalSize, {
  int maxPx = 512,
}) {
  final dpr = MediaQuery.devicePixelRatioOf(context);
  return (logicalSize * dpr).round().clamp(96, maxPx);
}

/// Lightweight persistent disk cache helper for album cover artwork stored
/// strictly under `<cacheDir>/covers/`, managed automatically by
/// `system:cache_manager`'s safe `imageCache` bucket.
class DiskCoverCache {
  DiskCoverCache._();

  static final Map<String, Future<File?>> _inFlight = <String, Future<File?>>{};
  static Directory? _coversDir;
  static int _writesSincePrune = 0;

  static Future<Directory?> _resolveDir() async {
    if (_coversDir != null && _coversDir!.existsSync()) return _coversDir;
    try {
      final base = await getApplicationCacheDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}covers');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      _coversDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  static String _keyFor(String url) =>
      sha1.convert(utf8.encode(url)).toString();

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 12) return false;
    // JPEG (FF D8 FF)
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    // PNG (89 50 4E 47)
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // GIF (GIF8)
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }
    // WebP (RIFF....WEBP)
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    // BMP (BM)
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
    // ISO-BMFF AVIF/HEIF (`....ftyp`)
    if (bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return true;
    }
    return false;
  }

  static Future<void> _pruneIfNeeded(Directory dir) async {
    if (++_writesSincePrune < 50) return;
    _writesSincePrune = 0;
    try {
      final files = dir
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) => f.path.endsWith('.img'))
          .toList();
      if (files.length <= 400) return;
      files.sort(
        (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
      );
      final toRemove = files.length - 300;
      for (var i = 0; i < toRemove; i++) {
        try {
          files[i].deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<File?> getOrFetch(
    String url, {
    String? proxyUrl,
    bool skipNetworkFetch = false,
  }) async {
    final dir = await _resolveDir();
    if (dir == null) return null;
    final file = File(
      '${dir.path}${Platform.pathSeparator}${_keyFor(url)}.img',
    );
    if (file.existsSync()) {
      try {
        if (file.lengthSync() > 128) return file;
      } catch (_) {}
    }
    if (skipNetworkFetch) return null;

    final flightKey = '$url|${proxyUrl ?? ''}';
    return _inFlight.putIfAbsent(flightKey, () async {
      try {
        final uri = Uri.tryParse(url);
        if (uri == null || (!uri.isScheme('http') && !uri.isScheme('https'))) {
          return null;
        }
        final client = HttpClient();
        try {
          final parsedProxy = proxyUrl != null
              ? NetworkPolicyService.parseProxyEndpoint(proxyUrl)
              : null;
          if (parsedProxy != null) {
            final host = parsedProxy.host.contains(':')
                ? '[${parsedProxy.host}]'
                : parsedProxy.host;
            if (parsedProxy.username != null) {
              client.addProxyCredentials(
                parsedProxy.host,
                parsedProxy.port,
                '',
                HttpClientBasicCredentials(
                  parsedProxy.username!,
                  parsedProxy.password ?? '',
                ),
              );
            }
            client.findProxy = (_) =>
                'PROXY $host:${parsedProxy.port}; DIRECT';
          }
          client.connectionTimeout = const Duration(seconds: 6);
          final req = await client.getUrl(uri);
          final resp = await req.close().timeout(const Duration(seconds: 8));
          if (resp.statusCode != 200) return null;
          final bytes = await consolidateHttpClientResponseBytes(resp);
          if (bytes.length <= 128 || !_looksLikeImage(bytes)) return null;
          final freshDir = await _resolveDir();
          if (freshDir == null) return null;
          final tmp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
          await tmp.writeAsBytes(bytes, flush: true);
          try {
            await tmp.rename(file.path);
          } catch (_) {
            await tmp.copy(file.path);
            await tmp.delete().catchError((_) => tmp);
          }
          unawaited(_pruneIfNeeded(freshDir));
          return file;
        } finally {
          client.close(force: true);
        }
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(flightKey);
      }
    });
  }

  static Future<void> evict(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}

/// Drop-in cover image widget combining DPR-aware `cacheWidth` and real
/// persistent disk caching under `<cacheDir>/covers/` (honors `dataSaver` and
/// `proxyUrl` without double-downloading over the network).
class CachedArtworkImage extends StatefulWidget {
  const CachedArtworkImage({
    super.key,
    required this.url,
    required this.logicalSize,
    required this.errorBuilder,
    this.fit = BoxFit.cover,
    this.filterQuality = FilterQuality.low,
    this.width,
    this.height,
    this.proxyUrl,
    this.dataSaver = false,
  });

  final String url;
  final double logicalSize;
  final ImageErrorWidgetBuilder errorBuilder;
  final BoxFit fit;
  final FilterQuality filterQuality;
  final double? width;
  final double? height;
  final String? proxyUrl;
  final bool dataSaver;

  @override
  State<CachedArtworkImage> createState() => _CachedArtworkImageState();
}

class _CachedArtworkImageState extends State<CachedArtworkImage> {
  File? _cachedFile;
  bool _lookupDone = false;
  int _lookupGen = 0;

  @override
  void initState() {
    super.initState();
    _lookup();
  }

  @override
  void didUpdateWidget(covariant CachedArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.proxyUrl != widget.proxyUrl ||
        oldWidget.dataSaver != widget.dataSaver) {
      _cachedFile = null;
      _lookupDone = false;
      _lookup();
    }
  }

  void _lookup() {
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      _lookupDone = true;
      return;
    }
    final gen = ++_lookupGen;
    DiskCoverCache.getOrFetch(
      widget.url,
      proxyUrl: widget.proxyUrl,
      skipNetworkFetch: widget.dataSaver,
    ).then((file) {
      if (!mounted || gen != _lookupGen) return;
      setState(() {
        _cachedFile = file;
        _lookupDone = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final cacheW = optimalCoverCacheWidth(context, widget.logicalSize);
    final file = _cachedFile;
    if (file != null) {
      return Image.file(
        file,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: cacheW,
        filterQuality: widget.filterQuality,
        errorBuilder: (ctx, err, st) {
          unawaited(DiskCoverCache.evict(file));
          return widget.errorBuilder(ctx, err, st);
        },
      );
    }

    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return Image.network(
        widget.url,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: cacheW,
        filterQuality: widget.filterQuality,
        errorBuilder: widget.errorBuilder,
      );
    }

    if (!_lookupDone) {
      return SizedBox(width: widget.width, height: widget.height);
    }

    // Disk lookup finished with no image (e.g. dataSaver enabled or network error).
    return widget.errorBuilder(context, StateError('Cover unavailable'), null);
  }
}
