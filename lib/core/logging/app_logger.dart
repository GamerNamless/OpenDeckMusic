import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum AppLogLevel {
  debug('DEBUG'),
  info('INFO'),
  warning('WARN'),
  error('ERROR');

  const AppLogLevel(this.label);
  final String label;
}

@immutable
class AppLogEntry {
  const AppLogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    this.details,
  });

  final int id;
  final DateTime timestamp;
  final AppLogLevel level;
  final String category;
  final String message;
  final String? details;

  String formatLine() {
    final t = timestamp;
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final ss = t.second.toString().padLeft(2, '0');
    final base = '[$hh:$mm:$ss] [${level.label}] [$category] $message';
    if (details != null && details!.trim().isNotEmpty) {
      return '$base\n  $details';
    }
    return base;
  }
}

/// Centralized in-memory ring-buffer logger with automatic secret redaction.
///
/// Guarantees Section 10 security rules: OAuth tokens, cookies, and Authorization
/// headers are always masked before entering UI logs or exported log files.
class AppLogHub {
  AppLogHub({this.maxEntries = 500});

  static final AppLogHub instance = AppLogHub();

  static final List<RegExp> _secretPatterns = <RegExp>[
    RegExp(
      r'(["\x27]?(?:access_token|refresh_token|client_secret|code_verifier|api_sig|apiSecret|sessionKey|passphrase|password|cookie|token|sk|sp_dc)["\x27]?\s*[:=]\s*["\x27]?)([^\s&,;"\x27}]+)',
      caseSensitive: false,
    ),
    RegExp(
      r'(Authorization\s*:\s*(?:Bearer|OAuth|Basic|SAPISIDHASH|SAPISID1PHASH|SAPISID3PHASH)\s+)([^\s,;]+)',
      caseSensitive: false,
    ),
    RegExp(
      r'(__Secure-3PAPISID|__Secure-1PAPISID|SAPISID|HSID|SSID|APISID|sp_dc)=([^;\s]+)',
      caseSensitive: false,
    ),
    RegExp(
      r'([a-zA-Z][a-zA-Z0-9+.-]*://)([^/\s:@]+:[^/\s@]+@)',
      caseSensitive: false,
    ),
  ];

  final int maxEntries;
  final List<AppLogEntry> _entries = <AppLogEntry>[];
  final StreamController<List<AppLogEntry>> _controller =
      StreamController<List<AppLogEntry>>.broadcast();
  int _nextId = 0;

  List<AppLogEntry> get entries => List<AppLogEntry>.unmodifiable(_entries);

  Stream<List<AppLogEntry>> get stream => _controller.stream;

  int get errorCount =>
      _entries.where((e) => e.level == AppLogLevel.error).length;

  static String redactSecrets(String raw) {
    var sanitized = raw;
    sanitized = sanitized.replaceAllMapped(
      _secretPatterns[0],
      (m) => '${m.group(1)}[REDACTED]',
    );
    sanitized = sanitized.replaceAllMapped(
      _secretPatterns[1],
      (m) => '${m.group(1)}[REDACTED]',
    );
    sanitized = sanitized.replaceAllMapped(
      _secretPatterns[2],
      (m) => '${m.group(1)}=[REDACTED]',
    );
    sanitized = sanitized.replaceAllMapped(
      _secretPatterns[3],
      (m) => '${m.group(1)}[REDACTED]@',
    );
    return sanitized;
  }

  void log({
    required AppLogLevel level,
    required String category,
    required String message,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final cleanMessage = redactSecrets(message);
    String? cleanDetails;
    if (error != null || stackTrace != null) {
      final buf = StringBuffer();
      if (error != null) buf.write(redactSecrets(error.toString()));
      if (stackTrace != null) {
        final topLines = stackTrace.toString().split('\n').take(6).join('\n');
        if (buf.isNotEmpty) buf.writeln();
        buf.write(redactSecrets(topLines));
      }
      cleanDetails = buf.toString().trim();
    }

    final entry = AppLogEntry(
      id: ++_nextId,
      timestamp: DateTime.now(),
      level: level,
      category: category,
      message: cleanMessage,
      details: cleanDetails,
    );

    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }

    if (!_controller.isClosed) {
      _controller.add(List<AppLogEntry>.unmodifiable(_entries));
    }
  }

  void info(String category, String message) =>
      log(level: AppLogLevel.info, category: category, message: message);

  void warning(String category, String message, {Object? error}) => log(
    level: AppLogLevel.warning,
    category: category,
    message: message,
    error: error,
  );

  void error(
    String category,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) => log(
    level: AppLogLevel.error,
    category: category,
    message: message,
    error: error,
    stackTrace: stackTrace,
  );

  void clear() {
    _entries.clear();
    if (!_controller.isClosed) {
      _controller.add(const <AppLogEntry>[]);
    }
  }

  String exportPlainText() {
    return _entries.map((e) => e.formatLine()).join('\n');
  }
}

final appLogHubProvider = Provider<AppLogHub>((ref) => AppLogHub.instance);

class AppLogNotifier extends Notifier<List<AppLogEntry>> {
  StreamSubscription<List<AppLogEntry>>? _sub;

  @override
  List<AppLogEntry> build() {
    final hub = ref.watch(appLogHubProvider);
    _sub?.cancel();
    _sub = hub.stream.listen((entries) {
      state = entries;
    });
    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
    });
    return hub.entries;
  }

  void clear() => ref.read(appLogHubProvider).clear();

  void recordError(String category, String message, {Object? error}) {
    ref.read(appLogHubProvider).error(category, message, error: error);
  }
}

final appLogsProvider = NotifierProvider<AppLogNotifier, List<AppLogEntry>>(
  AppLogNotifier.new,
);
