import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_plugin_stub/plugin_stub.dart';
import 'package:test/test.dart';

void main() {
  group('StubProbePlugin lifecycle & zero-leak verification', () {
    test('mounts via YAML profile, processes events, and disposes in LIFO with zero leaks',
        () async {
      final profile = ProfileLoader.parseYaml('''
name: test-stub
plugins:
  - id: dev:stub_probe
    config:
      probeLabel: ci-probe
      tickMs: 15
''');

      final trace = <String>[];
      late StubProbePlugin instance;
      final registry = PluginRegistry()
        ..register(StubProbePlugin.pluginId, () {
          instance = StubProbePlugin(traceLog: trace);
          return instance;
        });

      final manager = PluginManager();
      final report = await manager.mountProfile(profile, registry, strict: true);

      expect(report.mountedIds, equals([StubProbePlugin.pluginId]));
      expect(manager.rootContext.has(StubProbePlugin.serviceName), isTrue);
      expect(instance.hasActiveTimer, isTrue);
      expect(instance.openHandleCount, 1);

      final service = manager.rootContext.get<StubProbeService>(
        StubProbePlugin.serviceName,
      );
      expect(service.label, 'ci-probe');

      final pongs = <dynamic>[];
      final pongSub = manager.rootContext.on('stub:pong').listen(pongs.add);
      addTearDown(pongSub.cancel);

      manager.rootContext.emit('stub:ping', 'hello');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(pongs, equals(['ci-probe:hello']));
      expect(service.pingCount, 1);
      expect(service.tickCount, greaterThan(0));

      // Unmount and assert zero leaked timers, handles, services, or listeners.
      final unmounted = await manager.unmount(StubProbePlugin.pluginId);
      expect(unmounted, isTrue);
      expect(instance.disposeCalled, isTrue);
      expect(instance.hasActiveTimer, isFalse);
      expect(instance.openHandleCount, 0);
      expect(manager.rootContext.has(StubProbePlugin.serviceName), isFalse);

      final ticksAfterDispose = service.tickCount;
      manager.rootContext.emit('stub:ping', 'after-dispose');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(pongs, equals(['ci-probe:hello']));
      expect(service.pingCount, 1);
      expect(service.tickCount, ticksAfterDispose);

      expect(
        trace,
        equals([
          'provide:ci-probe',
          'plugin_dispose',
          'ping_listener_disposed',
          'timer_disposed',
          'close_handle',
        ]),
      );

      await manager.disposeAll();
    });

    test('repeated mount/unmount cycles leave zero open handles or active timers',
        () async {
      final manager = PluginManager();

      for (var i = 0; i < 5; i++) {
        final plugin = StubProbePlugin();
        await manager.mount(
          plugin,
          config: <String, Object?>{'probeLabel': 'cycle-$i', 'tickMs': 25},
        );
        expect(plugin.openHandleCount, 1);
        expect(plugin.hasActiveTimer, isTrue);

        await manager.unmount(StubProbePlugin.pluginId);
        expect(plugin.openHandleCount, 0);
        expect(plugin.hasActiveTimer, isFalse);
        expect(manager.rootContext.has(StubProbePlugin.serviceName), isFalse);
      }

      await manager.disposeAll();
    });
  });
}
