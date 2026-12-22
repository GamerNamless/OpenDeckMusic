import 'dart:async';

import 'package:opendeck_kernel/kernel.dart';
import 'package:test/test.dart';

void main() {
  group('EffectScope', () {
    test('disposes sync, async, and child effects in strict LIFO order',
        () async {
      final order = <String>[];
      final root = EffectScope(debugName: 'root');

      root.add(() => order.add('1-sync'));

      final child = root.createChild(debugName: 'child');
      child.add(() => order.add('2a-child-first'));
      child.addAsync(() async {
        await Future<void>.delayed(Duration.zero);
        order.add('2b-child-second');
      });

      root.add(() => order.add('3-last'));

      await root.dispose();

      expect(root.isDisposed, isTrue);
      expect(child.isDisposed, isTrue);
      expect(root.activeCount, 0);
      expect(
        order,
        equals(['3-last', '2b-child-second', '2a-child-first', '1-sync']),
      );
    });

    test('dispose is idempotent and does not double-run disposers', () async {
      var calls = 0;
      final scope = EffectScope();
      scope.add(() => calls++);

      await scope.dispose();
      await scope.dispose();

      expect(calls, 1);
    });

    test('independent child disposal detaches cleanly from parent', () async {
      var childCalls = 0;
      final parent = EffectScope();
      final child = parent.createChild();
      child.add(() => childCalls++);

      expect(parent.activeCount, 1);
      await child.dispose();

      expect(childCalls, 1);
      expect(parent.activeCount, 0);

      await parent.dispose();
      expect(childCalls, 1);
    });

    test('late registrations after dispose run immediately to prevent leaks',
        () async {
      var cleaned = false;
      final scope = EffectScope();
      await scope.dispose();

      scope.add(() => cleaned = true);
      expect(cleaned, isTrue);
    });

    test('continues unwinding remaining disposers if one throws', () async {
      final order = <String>[];
      final scope = EffectScope();

      scope.add(() => order.add('first-still-runs'));
      scope.add(() => throw StateError('boom'));
      scope.add(() => order.add('third-runs'));

      await expectLater(
        scope.dispose(),
        throwsA(
          isA<EffectDisposalException>().having(
            (e) => e.errors.length,
            'error count',
            1,
          ),
        ),
      );

      expect(order, equals(['third-runs', 'first-still-runs']));
    });

    test('trackTimer and trackSubscription cancel resources on dispose',
        () async {
      final scope = EffectScope();
      final controller = StreamController<int>.broadcast();
      addTearDown(controller.close);

      final received = <int>[];
      final timer = scope.trackTimer(
        Timer.periodic(const Duration(milliseconds: 20), (_) {}),
      );
      scope.trackSubscription(controller.stream.listen(received.add));

      controller.add(1);
      await Future<void>.delayed(Duration.zero);
      expect(received, [1]);
      expect(timer.isActive, isTrue);

      await scope.dispose();

      expect(timer.isActive, isFalse);
      controller.add(2);
      await Future<void>.delayed(Duration.zero);
      expect(received, [1]);
    });
  });
}
