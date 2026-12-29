import 'dart:async';

/// Exception thrown when one or more disposers fail during [EffectScope.dispose].
/// All remaining disposers still run before this exception is thrown.
class EffectDisposalException implements Exception {
  EffectDisposalException(this.errors);

  final List<Object> errors;

  @override
  String toString() =>
      'EffectDisposalException(${errors.length} error(s): ${errors.join('; ')})';
}

class _DisposerEntry {
  _DisposerEntry(this.callback);

  final FutureOr<void> Function() callback;
  bool cancelled = false;
}

/// Manages reversible side effects (subscriptions, timers, handles, services).
///
/// On [dispose], all registered callbacks and child scopes unwind in strict
/// LIFO (last-in, first-out) order. Late registrations on an already-disposed
/// scope execute immediately so resources cannot leak on async races.
class EffectScope {
  EffectScope({this.debugName, this._onDetach});

  final String? debugName;
  final void Function()? _onDetach;
  final List<_DisposerEntry> _disposers = <_DisposerEntry>[];

  bool _disposed = false;
  Future<void>? _disposeFuture;

  bool get isDisposed => _disposed;

  /// Number of currently active (non-cancelled) disposers tracked in this scope.
  int get activeCount => _disposers.where((entry) => !entry.cancelled).length;

  /// Registers a synchronous disposer to run on [dispose] in LIFO order.
  void add(void Function() dispose) {
    if (_disposed) {
      dispose();
      return;
    }
    _disposers.add(_DisposerEntry(dispose));
  }

  /// Registers an async (or sync) disposer to run on [dispose] in LIFO order.
  void addAsync(FutureOr<void> Function() dispose) {
    if (_disposed) {
      final result = dispose();
      if (result is Future<void>) {
        unawaited(result);
      }
      return;
    }
    _disposers.add(_DisposerEntry(dispose));
  }

  /// Tracks a [StreamSubscription] and cancels it automatically on [dispose].
  StreamSubscription<T> trackSubscription<T>(
    StreamSubscription<T> subscription,
  ) {
    addAsync(subscription.cancel);
    return subscription;
  }

  /// Tracks a [Timer] and cancels it automatically on [dispose].
  Timer trackTimer(Timer timer) {
    add(timer.cancel);
    return timer;
  }

  /// Creates a nested child [EffectScope] that disposes in LIFO order with this
  /// parent scope, and detaches itself cleanly if disposed independently first.
  EffectScope createChild({String? debugName}) {
    if (_disposed) {
      final child = EffectScope(debugName: debugName);
      unawaited(child.dispose());
      return child;
    }

    late final _DisposerEntry entry;
    late final EffectScope child;

    child = EffectScope(
      debugName: debugName,
      onDetach: () {
        entry.cancelled = true;
        _disposers.remove(entry);
      },
    );

    entry = _DisposerEntry(child.dispose);
    _disposers.add(entry);
    return child;
  }

  /// Unwinds all registered disposers and child scopes in strict LIFO order.
  /// Idempotent: concurrent or repeated calls return cleanly.
  Future<void> dispose() {
    if (_disposeFuture != null) {
      return _disposeFuture!;
    }
    _disposed = true;
    _onDetach?.call();

    final future = _runDispose();
    _disposeFuture = future;
    return future;
  }

  Future<void> _runDispose() async {
    final entries = List<_DisposerEntry>.of(_disposers);
    _disposers.clear();

    final errors = <Object>[];

    for (var i = entries.length - 1; i >= 0; i--) {
      final entry = entries[i];
      if (entry.cancelled) continue;
      entry.cancelled = true;
      try {
        final result = entry.callback();
        if (result is Future<void>) {
          await result;
        }
      } catch (error) {
        errors.add(error);
      }
    }

    if (errors.isNotEmpty) {
      throw EffectDisposalException(List<Object>.unmodifiable(errors));
    }
  }
}
