import 'package:opendeck_kernel/kernel.dart';
import 'package:test/test.dart';

class _ProviderPlugin implements Plugin {
  _ProviderPlugin({
    required this.id,
    required this.serviceName,
    required this.value,
    this.log,
  });

  @override
  final String id;
  final String serviceName;
  final String value;
  final List<String>? log;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    log?.add('apply:$id');
    ctx.provide<String>(serviceName, value);
    ctx.onDispose(() => log?.add('effect_dispose:$id'));
  }

  @override
  Future<void> dispose() async {
    log?.add('dispose:$id');
  }
}

class _FailingPlugin implements Plugin {
  _FailingPlugin(this.log);

  final List<String> log;

  @override
  String get id => 'test:failing';

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    ctx.provide<String>('partial:service', 'should-rollback');
    ctx.onDispose(() => log.add('rollback-1'));
    ctx.onDispose(() => log.add('rollback-2'));
    throw StateError('failed during apply');
  }

  @override
  Future<void> dispose() async {
    log.add('dispose-should-not-run');
  }
}

void main() {
  group('AppContext', () {
    test('provide/get/tryGet and automatic removal on dispose', () async {
      final root = AppContext();
      final child = root.fork(ownerId: 'p1');

      child.provide<int>('answer', 42);
      expect(root.has('answer'), isTrue);
      expect(root.get<int>('answer'), 42);
      expect(
        () => root.get<String>('answer'),
        throwsA(isA<ServiceTypeMismatchException>()),
      );
      expect(
        () => child.provide<int>('answer', 99),
        throwsA(isA<ServiceAlreadyProvidedException>()),
      );

      await child.dispose();

      expect(root.has('answer'), isFalse);
      expect(root.tryGet<int>('answer'), isNull);
      expect(
        () => root.get<int>('answer'),
        throwsA(isA<ServiceNotFoundException>()),
      );

      await root.dispose();
    });

    test('reactive injectScoped binds on late provide and unwinds on remove',
        () async {
      final root = AppContext();
      final consumer = root.fork(ownerId: 'consumer');
      final events = <String>[];

      consumer.injectScoped<String>('music:source', (service, bindingScope) {
        events.add('bound:$service');
        bindingScope.add(() => events.add('unbound:$service'));
      });

      expect(events, isEmpty);

      final provider1 = root.fork(ownerId: 'provider1');
      provider1.provide<String>('music:source', 'yandex');
      expect(events, ['bound:yandex']);

      await provider1.dispose();
      expect(events, ['bound:yandex', 'unbound:yandex']);

      final provider2 = root.fork(ownerId: 'provider2');
      provider2.provide<String>('music:source', 'spotify');
      expect(events, ['bound:yandex', 'unbound:yandex', 'bound:spotify']);

      await consumer.dispose();
      expect(
        events,
        ['bound:yandex', 'unbound:yandex', 'bound:spotify', 'unbound:spotify'],
      );

      await root.dispose();
    });

    test('intercept wraps service reversibly and restores original on dispose',
        () async {
      final root = AppContext();
      root.provide<String>('greeting', 'hello');

      final wrapperCtx = root.fork(ownerId: 'wrapper');
      wrapperCtx.intercept<String>('greeting', (s) => '[wrapped:$s]');
      expect(root.get<String>('greeting'), '[wrapped:hello]');

      await wrapperCtx.dispose();
      expect(root.get<String>('greeting'), 'hello');

      await root.dispose();
    });

    test('isolate separates namespaces for services and events', () async {
      final root = AppContext();
      final nsA = root.isolate('alpha');
      final nsB = root.isolate('beta');

      nsA.provide<String>('token', 'secret-a');
      nsB.provide<String>('token', 'secret-b');

      expect(nsA.get<String>('token'), 'secret-a');
      expect(nsB.get<String>('token'), 'secret-b');
      expect(root.has('token'), isFalse);

      final receivedA = <dynamic>[];
      final receivedB = <dynamic>[];
      nsA.listen('ping', receivedA.add);
      nsB.listen('ping', receivedB.add);

      nsA.emit('ping', 1);
      nsB.emit('ping', 2);
      await Future<void>.delayed(Duration.zero);

      expect(receivedA, [1]);
      expect(receivedB, [2]);

      await root.dispose();
    });
  });

  group('PluginManager', () {
    test('rolls back partial effects in LIFO order when apply throws',
        () async {
      final log = <String>[];
      final manager = PluginManager();

      await expectLater(
        manager.mount(_FailingPlugin(log)),
        throwsA(isA<StateError>()),
      );

      expect(manager.isMounted('test:failing'), isFalse);
      expect(manager.rootContext.has('partial:service'), isFalse);
      expect(log, equals(['rollback-2', 'rollback-1']));

      await manager.disposeAll();
    });

    test('mountProfile supports strict/non-strict, disabled, and LIFO disposeAll',
        () async {
      final log = <String>[];
      final registry = PluginRegistry()
        ..register(
          'p:first',
          () => _ProviderPlugin(
            id: 'p:first',
            serviceName: 's:first',
            value: 'v1',
            log: log,
          ),
        )
        ..register(
          'p:second',
          () => _ProviderPlugin(
            id: 'p:second',
            serviceName: 's:second',
            value: 'v2',
            log: log,
          ),
        );

      const profile = ProfileConfig(
        name: 'test-profile',
        plugins: [
          ProfilePluginEntry(id: 'p:first'),
          ProfilePluginEntry(id: 'p:disabled', enabled: false),
          ProfilePluginEntry(id: 'p:missing'),
          ProfilePluginEntry(id: 'p:second'),
        ],
      );

      final strictManager = PluginManager();
      await expectLater(
        strictManager.mountProfile(profile, registry, strict: true),
        throwsA(isA<UnknownPluginException>()),
      );
      // Transactional rollback: p:first must be unmounted after p:missing failed.
      expect(strictManager.mountedIds, isEmpty);
      expect(strictManager.rootContext.has('s:first'), isFalse);
      await strictManager.disposeAll();

      log.clear();
      final manager = PluginManager();
      final report = await manager.mountProfile(
        profile,
        registry,
        strict: false,
      );

      expect(report.mountedIds, equals(['p:first', 'p:second']));
      expect(report.disabledIds, equals(['p:disabled']));
      expect(report.skippedIds, equals(['p:missing']));
      expect(manager.rootContext.get<String>('s:first'), 'v1');
      expect(manager.rootContext.get<String>('s:second'), 'v2');

      await manager.disposeAll();

      expect(manager.mountedIds, isEmpty);
      expect(
        log,
        equals([
          'apply:p:first',
          'apply:p:second',
          'dispose:p:second',
          'effect_dispose:p:second',
          'dispose:p:first',
          'effect_dispose:p:first',
        ]),
      );
    });
  });
}
