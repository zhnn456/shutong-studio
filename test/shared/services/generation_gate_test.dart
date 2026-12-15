// 职责: 生成并发闸门的准入、排队、超时与释放语义
// 关联文件:
//   lib/shared/services/ai/concurrency/generation_gate.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/ai/concurrency/generation_gate.dart';

void main() {
  group('GenerationGate 准入', () {
    test('上限内立即放行，超过上限排队', () async {
      final gate = GenerationGate(maxActive: 2);
      final a = await gate.acquire();
      final b = await gate.acquire();
      expect(gate.activeCount, 2);

      var cAcquired = false;
      final cFuture = gate.acquire().then((lease) {
        cAcquired = true;
        return lease;
      });
      await Future<void>.delayed(Duration.zero);
      expect(cAcquired, isFalse);
      expect(gate.queuedCount, 1);

      a.release();
      final c = await cFuture;
      expect(cAcquired, isTrue);
      expect(gate.activeCount, 2);
      b.release();
      c.release();
      gate.dispose();
    });

    test('先来后到：释放一个只补一个', () async {
      final gate = GenerationGate(maxActive: 1);
      final first = await gate.acquire();
      final order = <String>[];
      final second = gate.acquire(label: 'second').then((lease) {
        order.add('second');
        return lease;
      });
      final third = gate.acquire(label: 'third').then((lease) {
        order.add('third');
        return lease;
      });
      await Future<void>.delayed(Duration.zero);

      first.release();
      final secondLease = await second;
      expect(order, ['second']);
      secondLease.release();
      final thirdLease = await third;
      expect(order, ['second', 'third']);
      thirdLease.release();
      gate.dispose();
    });

    test('重复释放不会多放一个名额', () async {
      final gate = GenerationGate(maxActive: 1);
      final lease = await gate.acquire();
      lease.release();
      lease.release();
      expect(gate.activeCount, 0);
      final again = await gate.acquire();
      expect(gate.activeCount, 1);
      again.release();
      gate.dispose();
    });
  });

  group('GenerationGate 拒绝', () {
    test('队列满立即报 gate_busy', () async {
      final gate = GenerationGate(maxActive: 1, maxQueued: 1);
      final held = await gate.acquire();
      final waiting = gate.acquire();
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        gate.acquire(),
        throwsA(
          isA<GenerationGateException>().having(
            (e) => e.code,
            'code',
            'gate_busy',
          ),
        ),
      );
      held.release();
      (await waiting).release();
      gate.dispose();
    });

    test('等待超时报 gate_timeout，且不占名额', () async {
      final gate = GenerationGate(
        maxActive: 1,
        waitTimeout: const Duration(milliseconds: 30),
      );
      final held = await gate.acquire();
      await expectLater(
        gate.acquire(),
        throwsA(
          isA<GenerationGateException>().having(
            (e) => e.code,
            'code',
            'gate_timeout',
          ),
        ),
      );
      expect(gate.queuedCount, 0);
      held.release();
      expect(gate.activeCount, 0);
      gate.dispose();
    });

    test('释放后不再接受新名额并让排队者失败', () async {
      final gate = GenerationGate(maxActive: 1);
      final held = await gate.acquire();
      final waiting = gate.acquire();
      await Future<void>.delayed(Duration.zero);
      gate.dispose();
      await expectLater(
        waiting,
        throwsA(
          isA<GenerationGateException>().having(
            (e) => e.code,
            'code',
            'gate_closed',
          ),
        ),
      );
      await expectLater(
        gate.acquire(),
        throwsA(
          isA<GenerationGateException>().having(
            (e) => e.code,
            'code',
            'gate_closed',
          ),
        ),
      );
      held.release();
    });
  });

  group('GenerationGate 运行时调整', () {
    test('调大上限后排队者立即放行', () async {
      final gate = GenerationGate(maxActive: 1);
      final held = await gate.acquire();
      var extra = false;
      final pending = gate.acquire().then((lease) {
        extra = true;
        return lease;
      });
      await Future<void>.delayed(Duration.zero);
      expect(extra, isFalse);

      gate.setMaxActive(2);
      final lease = await pending;
      expect(extra, isTrue);
      expect(gate.maxActive, 2);

      held.release();
      lease.release();
      gate.dispose();
    });

    test('调小上限不打断进行中的任务', () async {
      final gate = GenerationGate(maxActive: 3);
      final a = await gate.acquire();
      final b = await gate.acquire();
      gate.setMaxActive(1);
      expect(gate.activeCount, 2);
      expect(gate.maxActive, 1);

      var third = false;
      final pending = gate.acquire().then((lease) {
        third = true;
        return lease;
      });
      await Future<void>.delayed(Duration.zero);
      expect(third, isFalse);

      a.release();
      expect(third, isFalse, reason: '仍有一个在跑，上限已降到 1');
      b.release();
      final lease = await pending;
      expect(third, isTrue);
      lease.release();
      gate.dispose();
    });

    test('revision 在申请、释放与调整时都变化', () async {
      final gate = GenerationGate(maxActive: 1);
      final seen = <int>[];
      gate.revision.addListener(() => seen.add(gate.revision.value));

      final lease = await gate.acquire();
      lease.release();
      gate.setMaxActive(2);

      expect(seen.length, greaterThanOrEqualTo(3));
      expect(seen, orderedEquals(List.generate(seen.length, (i) => i + 1)));
      gate.dispose();
    });
  });
}
