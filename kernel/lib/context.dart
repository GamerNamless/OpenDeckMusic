import 'dart:async';

import 'effect.dart';

class ServiceNotFoundException implements Exception {
  ServiceNotFoundException(this.serviceName);

  final String serviceName;

  @override
  String toString() => 'ServiceNotFoundException: "$serviceName" is not provided.';
}

class ServiceAlreadyProvidedException implements Exception {
  ServiceAlreadyProvidedException(this.serviceName);

  final String serviceName;

  @override
  String toString() =>
      'ServiceAlreadyProvidedException: "$serviceName" is already provided.';
}

class ServiceTypeMismatchException implements Exception {
  ServiceTypeMismatchException({
    required this.serviceName,
    required this.expectedType,
    required this.actualType,
  });

  final String serviceName;
  final Type expectedType;
  final Type actualType;

  @override
  String toString() =>
      'ServiceTypeMismatchException: "$serviceName" expected $expectedType, got $actualType.';
}

class _InterceptorEntry {
  _InterceptorEntry({required this.id, required this.apply});

  final int id;
  final Object Function(Object service) apply;
}

class _InjectWatcher {
  _InjectWatcher({
    required this.serviceKey,
    required this.ownerScope,
    required this.onAvailable,
  });

  final String serviceKey;
  final EffectScope ownerScope;
  final void Function(Object service, EffectScope bindingScope) onAvailable;

  EffectScope? _activeBinding;

  void notifyAvailable(Object service) {
    if (ownerScope.isDisposed) return;
    _teardownBinding();
    if (ownerScope.isDisposed) return;
    final binding = ownerScope.createChild(debugName: 'inject:$serviceKey');
    _activeBinding = binding;
    try {
      onAvailable(service, binding);
    } catch (_) {
      _activeBinding = null;
      if (!binding.isDisposed) {
        unawaited(binding.dispose().catchError((Object _) {}));
      }
      rethrow;
    }
  }

  void notifyRemoved() {
    _teardownBinding();
  }

  void _teardownBinding() {
    final active = _activeBinding;
    _activeBinding = null;
    if (active != null && !active.isDisposed) {
      unawaited(active.dispose().catchError((Object _) {}));
    }
  }
}

class _KernelEvent {
  const _KernelEvent(this.name, this.payload);

  final String name;
  final dynamic payload;
}

class _KernelBus {
  final Map<String, Object> _baseServices = <String, Object>{};
  final Map<String, Object> _effectiveServices = <String, Object>{};
  final Map<String, List<_InterceptorEntry>> _interceptors =
      <String, List<_InterceptorEntry>>{};
  final Map<String, List<_InjectWatcher>> _watchers =
      <String, List<_InjectWatcher>>{};
  final Map<String, List<void Function(dynamic payload)>> _eventListeners =
      <String, List<void Function(dynamic payload)>>{};
  final StreamController<_KernelEvent> _events =
      StreamController<_KernelEvent>.broadcast();

  int _nextInterceptorId = 0;

  bool has(String key) => _effectiveServices.containsKey(key);

  Set<String> get serviceNames =>
      Set<String>.unmodifiable(_effectiveServices.keys);

  T get<T>(String key) {
    final service = _effectiveServices[key];
    if (service == null) {
      throw ServiceNotFoundException(key);
    }
    if (service is! T) {
      throw ServiceTypeMismatchException(
        serviceName: key,
        expectedType: T,
        actualType: service.runtimeType,
      );
    }
    return service as T;
  }

  T? tryGet<T>(String key) {
    final service = _effectiveServices[key];
    if (service == null) return null;
    if (service is! T) {
      throw ServiceTypeMismatchException(
        serviceName: key,
        expectedType: T,
        actualType: service.runtimeType,
      );
    }
    return service as T;
  }

  void provide<T extends Object>(String key, T service, EffectScope scope) {
    if (_baseServices.containsKey(key)) {
      throw ServiceAlreadyProvidedException(key);
    }
    _baseServices[key] = service;
    final Object effective;
    try {
      effective = _recomputeEffective(key)!;
    } catch (_) {
      _baseServices.remove(key);
      _effectiveServices.remove(key);
      rethrow;
    }

    scope.add(() {
      if (identical(_baseServices[key], service)) {
        _baseServices.remove(key);
        _effectiveServices.remove(key);
        _notifyRemoved(key);
        emit('kernel:service:removed', key);
      }
    });

    _notifyAvailable(key, effective);
    emit('kernel:service:provided', key);
  }

  EffectScope intercept<T extends Object>(
    String key,
    T Function(T service) wrapper,
    EffectScope parentScope,
  ) {
    final interceptorScope = parentScope.createChild(
      debugName: 'intercept:$key',
    );
    final entry = _InterceptorEntry(
      id: ++_nextInterceptorId,
      apply: (Object current) {
        if (current is! T) {
          throw ServiceTypeMismatchException(
            serviceName: key,
            expectedType: T,
            actualType: current.runtimeType,
          );
        }
        return wrapper(current);
      },
    );

    final stack = _interceptors.putIfAbsent(key, () => <_InterceptorEntry>[]);
    stack.add(entry);

    void removeEntry() {
      final currentStack = _interceptors[key];
      if (currentStack != null) {
        currentStack.removeWhere((item) => item.id == entry.id);
        if (currentStack.isEmpty) {
          _interceptors.remove(key);
        }
      }
      if (_baseServices.containsKey(key)) {
        final effective = _recomputeEffective(key)!;
        _notifyAvailable(key, effective);
      }
    }

    try {
      if (_baseServices.containsKey(key)) {
        final effective = _recomputeEffective(key)!;
        _notifyAvailable(key, effective);
      }
    } catch (_) {
      removeEntry();
      unawaited(interceptorScope.dispose().catchError((Object _) {}));
      rethrow;
    }

    interceptorScope.add(removeEntry);

    return interceptorScope;
  }

  EffectScope inject<T>(
    String key,
    void Function(T service, EffectScope bindingScope) onReady,
    EffectScope parentScope,
  ) {
    final watcherScope = parentScope.createChild(debugName: 'watch:$key');
    final watcher = _InjectWatcher(
      serviceKey: key,
      ownerScope: watcherScope,
      onAvailable: (Object raw, EffectScope bindingScope) {
        if (raw is! T) {
          throw ServiceTypeMismatchException(
            serviceName: key,
            expectedType: T,
            actualType: raw.runtimeType,
          );
        }
        onReady(raw as T, bindingScope);
      },
    );

    final list = _watchers.putIfAbsent(key, () => <_InjectWatcher>[]);
    list.add(watcher);

    watcherScope.add(() {
      final current = _watchers[key];
      if (current != null) {
        current.remove(watcher);
        if (current.isEmpty) {
          _watchers.remove(key);
        }
      }
    });

    final existing = _effectiveServices[key];
    if (existing != null) {
      try {
        watcher.notifyAvailable(existing);
      } catch (_) {
        unawaited(watcherScope.dispose().catchError((Object _) {}));
        rethrow;
      }
    }

    return watcherScope;
  }

  void emit(String event, [dynamic payload]) {
    if (_events.isClosed) return;
    final listeners = _eventListeners[event];
    if (listeners != null && listeners.isNotEmpty) {
      for (final listener in List<void Function(dynamic)>.of(listeners)) {
        listener(payload);
      }
    }
    _events.add(_KernelEvent(event, payload));
  }

  void Function() addEventListener(
    String event,
    void Function(dynamic payload) handler,
    EffectScope scope,
  ) {
    final list = _eventListeners.putIfAbsent(
      event,
      () => <void Function(dynamic payload)>[],
    );
    list.add(handler);
    var removed = false;
    void cancel() {
      if (removed) return;
      removed = true;
      final current = _eventListeners[event];
      if (current != null) {
        current.remove(handler);
        if (current.isEmpty) {
          _eventListeners.remove(event);
        }
      }
    }

    scope.add(cancel);
    return cancel;
  }

  Stream<dynamic> on(String event) {
    return _events.stream
        .where((item) => item.name == event)
        .map((item) => item.payload);
  }

  Future<void> close() async {
    _watchers.clear();
    _interceptors.clear();
    _eventListeners.clear();
    _baseServices.clear();
    _effectiveServices.clear();
    if (!_events.isClosed) {
      await _events.close();
    }
  }

  Object? _recomputeEffective(String key) {
    final base = _baseServices[key];
    if (base == null) {
      _effectiveServices.remove(key);
      return null;
    }
    var current = base;
    final stack = _interceptors[key];
    if (stack != null) {
      for (final interceptor in stack) {
        current = interceptor.apply(current);
      }
    }
    _effectiveServices[key] = current;
    return current;
  }

  void _notifyAvailable(String key, Object service) {
    final watchers = List<_InjectWatcher>.of(
      _watchers[key] ?? const <_InjectWatcher>[],
    );
    for (final watcher in watchers) {
      watcher.notifyAvailable(service);
    }
  }

  void _notifyRemoved(String key) {
    final watchers = List<_InjectWatcher>.of(
      _watchers[key] ?? const <_InjectWatcher>[],
    );
    for (final watcher in watchers) {
      watcher.notifyRemoved();
    }
  }
}

/// Cordis-inspired plugin execution context.
///
/// Supports service registration ([provide]), lookup ([get]), reactive
/// dependency injection ([inject]), reversible wrapping ([intercept]),
/// namespace isolation ([isolate]), LIFO side-effect tracking ([effect]),
/// and an event bus ([emit]/[on]/[listen]).
class AppContext {
  AppContext({
    String ownerId = 'root',
    Map<String, Object?> config = const <String, Object?>{},
  }) : this._internal(
         bus: _KernelBus(),
         scope: EffectScope(debugName: ownerId),
         ownerId: ownerId,
         config: Map<String, Object?>.unmodifiable(config),
         namespace: null,
         ownsBus: true,
       );

  AppContext._internal({
    required this._bus,
    required this._scope,
    required this.ownerId,
    required this.config,
    required this.namespace,
    required this._ownsBus,
  });

  final _KernelBus _bus;
  final EffectScope _scope;
  final List<EffectScope> _activeEffectStack = <EffectScope>[];
  final bool _ownsBus;

  /// Identifier of the owner (e.g., `root` or mounted plugin ID).
  final String ownerId;

  /// Immutable plugin configuration loaded from YAML profile or mount options.
  final Map<String, Object?> config;

  /// Optional namespace prefix applied by [isolate].
  final String? namespace;

  /// Current active [EffectScope]: either the innermost running [effect] block
  /// or this context's own lifecycle scope.
  EffectScope get activeScope =>
      _activeEffectStack.isNotEmpty ? _activeEffectStack.last : _scope;

  /// Lifecycle [EffectScope] owned by this context.
  EffectScope get scope => _scope;

  bool get isDisposed => _scope.isDisposed;

  /// Reads a typed value from [config], returning [defaultValue] if absent.
  T? configValue<T>(String key, [T? defaultValue]) {
    final value = config[key];
    if (value == null) return defaultValue;
    if (value is T) return value as T;
    throw StateError(
      'Config key "$key" for "$ownerId" expected $T, got ${value.runtimeType}.',
    );
  }

  /// Registers a service in the context and removes it automatically on dispose.
  void provide<T extends Object>(String name, T service) {
    _ensureAlive('provide($name)');
    _bus.provide<T>(_qualify(name), service, activeScope);
  }

  /// Synchronously retrieves a provided service or throws [ServiceNotFoundException].
  T get<T>(String name) => _bus.get<T>(_qualify(name));

  /// Retrieves a provided service or returns `null` if unavailable.
  T? tryGet<T>(String name) => _bus.tryGet<T>(_qualify(name));

  /// Returns `true` if service [name] is currently provided.
  bool has(String name) => _bus.has(_qualify(name));

  /// All currently provided service names visible in this context's namespace.
  Set<String> get serviceNames {
    final ns = namespace;
    if (ns == null) return _bus.serviceNames;
    final prefix = '$ns::';
    return Set<String>.unmodifiable(
      _bus.serviceNames
          .where((k) => k.startsWith(prefix))
          .map((k) => k.substring(prefix.length)),
    );
  }

  /// Reactively binds to service [name]: invokes [onReady] immediately if
  /// already provided, or later as soon as another plugin provides it.
  EffectScope inject<T>(String name, void Function(T service) onReady) {
    _ensureAlive('inject($name)');
    return _bus.inject<T>(
      _qualify(name),
      (T service, EffectScope _) => onReady(service),
      activeScope,
    );
  }

  /// Reactive [inject] variant passing a child [EffectScope] tied specifically
  /// to the lifetime of the injected service instance.
  EffectScope injectScoped<T>(
    String name,
    void Function(T service, EffectScope bindingScope) onReady,
  ) {
    _ensureAlive('injectScoped($name)');
    return _bus.inject<T>(_qualify(name), onReady, activeScope);
  }

  /// Reversibly wraps service [name] using [wrapper]. When this context or the
  /// returned [EffectScope] disposes, the previous service is restored.
  EffectScope intercept<T extends Object>(
    String name,
    T Function(T service) wrapper,
  ) {
    _ensureAlive('intercept($name)');
    return _bus.intercept<T>(_qualify(name), wrapper, activeScope);
  }

  /// Creates a reversible child [EffectScope], runs [setup] with that scope
  /// active (so [onDispose], [trackTimer], [trackSubscription], [provide], etc.
  /// bind to it), and returns the scope.
  EffectScope effect(void Function() setup) {
    _ensureAlive('effect');
    final childScope = activeScope.createChild(debugName: 'effect:$ownerId');
    _activeEffectStack.add(childScope);
    try {
      setup();
    } catch (_) {
      _activeEffectStack.removeLast();
      unawaited(childScope.dispose());
      rethrow;
    }
    _activeEffectStack.removeLast();
    return childScope;
  }

  /// Registers a synchronous cleanup callback on the [activeScope].
  void onDispose(void Function() disposer) => activeScope.add(disposer);

  /// Registers an async cleanup callback on the [activeScope].
  void onDisposeAsync(FutureOr<void> Function() disposer) =>
      activeScope.addAsync(disposer);

  /// Tracks a [Timer] on the [activeScope] so it cancels on dispose.
  Timer trackTimer(Timer timer) => activeScope.trackTimer(timer);

  /// Tracks a [StreamSubscription] on the [activeScope] so it cancels on dispose.
  StreamSubscription<T> trackSubscription<T>(
    StreamSubscription<T> subscription,
  ) => activeScope.trackSubscription(subscription);

  /// Emits an event on the kernel event bus (qualified by [namespace] if isolated).
  void emit(String event, [dynamic payload]) {
    if (isDisposed) return;
    _bus.emit(_qualify(event), payload);
  }

  /// Returns a broadcast stream of payloads for [event].
  Stream<dynamic> on(String event) => _bus.on(_qualify(event));

  /// Subscribes to [event] with synchronous LIFO cleanup on [activeScope].
  /// Returns an unsubscribe callback that can also be called manually.
  void Function() listen(
    String event,
    void Function(dynamic payload) handler,
  ) {
    _ensureAlive('listen($event)');
    return _bus.addEventListener(_qualify(event), handler, activeScope);
  }

  /// Creates a child context with its own [EffectScope] and optional [config],
  /// sharing the same kernel service bus.
  AppContext fork({
    required String ownerId,
    Map<String, Object?> config = const <String, Object?>{},
  }) {
    _ensureAlive('fork($ownerId)');
    return AppContext._internal(
      bus: _bus,
      scope: activeScope.createChild(debugName: 'plugin:$ownerId'),
      ownerId: ownerId,
      config: Map<String, Object?>.unmodifiable(config),
      namespace: namespace,
      ownsBus: false,
    );
  }

  /// Creates an isolated child context whose service and event keys are scoped
  /// under [namespaceName] (Cordis `isolate` semantics).
  AppContext isolate(String namespaceName) {
    _ensureAlive('isolate($namespaceName)');
    final combined = namespace == null
        ? namespaceName
        : '$namespace::$namespaceName';
    return AppContext._internal(
      bus: _bus,
      scope: activeScope.createChild(debugName: 'isolate:$combined'),
      ownerId: '$ownerId[$combined]',
      config: config,
      namespace: combined,
      ownsBus: false,
    );
  }

  /// Disposes this context's [EffectScope] in LIFO order.
  /// If this is the root context, also closes the underlying kernel bus.
  Future<void> dispose() async {
    try {
      await _scope.dispose();
    } finally {
      if (_ownsBus) {
        await _bus.close();
      }
    }
  }

  String _qualify(String name) =>
      namespace == null ? name : '$namespace::$name';

  void _ensureAlive(String operation) {
    if (isDisposed) {
      throw StateError(
        'Cannot perform $operation on disposed AppContext "$ownerId".',
      );
    }
  }
}
