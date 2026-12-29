import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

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

  static Future<Directory?> _resolveDir() async {
    if (_coversDir != null) return _coversDir;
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

  static Future<File?> getOrFetch(
    String url, {
    String? proxyUrl,
    bool skipNetworkFetch = false,
  }) {
    return _inFlight.putIfAbsent(url, () async {
      try {
        final dir = await _resolveDir();
        if (dir == null) return null;
        final file = File(
          '${dir.path}${Platform.pathSeparator}${_keyFor(url)}.img',
        );
        if (file.existsSync() && file.lengthSync() > 128) {
          return file;
        }
        if (skipNetworkFetch) return null;

        final uri = Uri.tryParse(url);
        if (uri == null || (!uri.isScheme('http') && !uri.isScheme('https'))) {
          return null;
        }
        final client = HttpClient();
        try {
          if (proxyUrl != null && proxyUrl.trim().isNotEmpty) {
            final cleaned = proxyUrl.trim().replaceFirst(RegExp(r'^https?://'), '');
            client.findProxy = (_) => 'PROXY $cleaned; DIRECT';
          }
          client.connectionTimeout = const Duration(seconds: 6);
          final req = await client.getUrl(uri);
          final resp = await req.close().timeout(const Duration(seconds: 8));
          if (resp.statusCode != 200) return null;
          final bytes = await consolidateHttpClientResponseBytes(resp);
          if (bytes.length <= 128) return null;
          await file.writeAsBytes(bytes, flush: true);
          return file;
        } finally {
          client.close(force: true);
        }
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(url);
      }
    });
  }
}

/// Drop-in cover image widget combining DPR-aware `cacheWidth` and real
/// persistent disk caching under `<cacheDir>/covers/` (gracefully falls back
/// to `Image.network` when offline cache isn't ready yet or in headless tests).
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
  String? _loadedUrl;

  @override
  void initState() {
    super.initState();
    _lookup();
  }

  @override
  void didUpdateWidget(covariant CachedArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _cachedFile = null;
      _lookup();
    }
  }

  void _lookup() {
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    final url = widget.url;
    _loadedUrl = url;
    DiskCoverCache.getOrFetch(
      url,
      proxyUrl: widget.proxyUrl,
      skipNetworkFetch: widget.dataSaver,
    ).then((file) {
      if (mounted && _loadedUrl == url && file != null && file.existsSync()) {
        setState(() => _cachedFile = file);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cacheW = optimalCoverCacheWidth(context, widget.logicalSize);
    if (_cachedFile != null && _cachedFile!.existsSync()) {
      return Image.file(
        _cachedFile!,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: cacheW,
        filterQuality: widget.filterQuality,
        errorBuilder: widget.errorBuilder,
      );
    }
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
}
