// 职责: 验证构思画布撤销栈的入栈、合并窗口、分桶、容量与失败回滚
// 关联文件:
//   lib/shared/services/canvas_edit_history.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/canvas_edit_history.dart';

CanvasEditHistoryOp _op(
  String kind,
  String targetId, {
  required DateTime at,
  required List<String> log,
  Object? undoError,
  Object? redoError,
}) {
  return CanvasEditHistoryOp(
    kind: kind,
    targetId: targetId,
    recordedAt: at,
    applyUndo: () async {
      if (undoError != null) throw undoError;
      log.add('undo:$targetId');
    },
    applyRedo: () async {
      if (redoError != null) throw redoError;
      log.add('redo:$targetId');
    },
  );
}

void main() {
  final base = DateTime(2026, 12, 15, 9, 0, 0);

  group('CanvasEditHistory 基本回放', () {
    test('撤销后进入重做栈，重做回到撤销栈', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record(
        'c1',
        _op('node.add', 'n1', at: base, log: log),
      );

      expect(history.canUndo('c1'), isTrue);
      expect(history.canRedo('c1'), isFalse);

      final undone = await history.undo('c1');
      expect(undone?.targetId, 'n1');
      expect(log, ['undo:n1']);
      expect(history.canUndo('c1'), isFalse);
      expect(history.canRedo('c1'), isTrue);

      final redone = await history.redo('c1');
      expect(redone?.targetId, 'n1');
      expect(log, ['undo:n1', 'redo:n1']);
      expect(history.canRedo('c1'), isFalse);
    });

    test('空栈的撤销与重做返回 null 且不抛异常', () async {
      final history = CanvasEditHistory();
      expect(await history.undo('empty'), isNull);
      expect(await history.redo('empty'), isNull);
    });

    test('后进先出：连续撤销按写入的逆序执行', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      history.record(
        'c1',
        _op('node.add', 'n2', at: base.add(const Duration(seconds: 3)), log: log),
      );

      await history.undo('c1');
      await history.undo('c1');
      expect(log, ['undo:n2', 'undo:n1']);
    });
  });

  group('CanvasEditHistory 合并窗口', () {
    test('窗口内的同类操作合并为一步', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      // 模拟 AI 一次批量建三个节点：700ms 内连续写入。
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      history.record(
        'c1',
        _op('node.add', 'n2', at: base.add(const Duration(milliseconds: 120)), log: log),
      );
      history.record(
        'c1',
        _op('node.add', 'n3', at: base.add(const Duration(milliseconds: 260)), log: log),
      );

      // 合并后只剩一步：撤销只回滚最早那次的目标，但重做走到最后。
      await history.undo('c1');
      expect(log, ['undo:n1']);
      expect(history.canUndo('c1'), isFalse);

      await history.redo('c1');
      expect(log, ['undo:n1', 'redo:n3']);
    });

    test('超出窗口的同类操作各占一步', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      history.record(
        'c1',
        _op('node.add', 'n2', at: base.add(const Duration(seconds: 2)), log: log),
      );

      await history.undo('c1');
      expect(log, ['undo:n2']);
      expect(history.canUndo('c1'), isTrue);
    });

    test('不同类操作不合并，即使同一时间窗', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      history.record(
        'c1',
        _op('edge.add', 'e1', at: base.add(const Duration(milliseconds: 50)), log: log),
      );

      await history.undo('c1');
      expect(log, ['undo:e1']);
      expect(history.canUndo('c1'), isTrue);
    });
  });

  group('CanvasEditHistory 分支与隔离', () {
    test('撤销后再写入会清空重做分支', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      await history.undo('c1');
      expect(history.canRedo('c1'), isTrue);

      history.record(
        'c1',
        _op('node.add', 'n2', at: base.add(const Duration(seconds: 5)), log: log),
      );
      expect(history.canRedo('c1'), isFalse);
    });

    test('不同画布各自独立', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      history.record('c2', _op('node.add', 'n9', at: base, log: log));

      await history.undo('c2');
      expect(log, ['undo:n9']);
      expect(history.canUndo('c1'), isTrue);
    });

    test('clear 只清掉指定画布', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      history.record('c2', _op('node.add', 'n9', at: base, log: log));

      history.clear('c1');
      expect(history.canUndo('c1'), isFalse);
      expect(history.canUndo('c2'), isTrue);
    });
  });

  group('CanvasEditHistory 失败与容量', () {
    test('撤销写库失败时条目留在原栈，可重试', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      history.record(
        'c1',
        _op('node.delete', 'n1', at: base, log: log, undoError: StateError('db')),
      );

      await expectLater(history.undo('c1'), throwsStateError);
      expect(history.canUndo('c1'), isTrue);
      expect(history.canRedo('c1'), isFalse);
      expect(log, isEmpty);
    });

    test('超过容量丢弃最旧一步', () async {
      final history = CanvasEditHistory(capacity: 3, mergeWindow: Duration.zero);
      final log = <String>[];
      for (var i = 0; i < 5; i++) {
        history.record(
          'c1',
          _op('node.add', 'n$i', at: base.add(Duration(seconds: i)), log: log),
        );
      }

      await history.undo('c1');
      await history.undo('c1');
      await history.undo('c1');
      expect(log, ['undo:n4', 'undo:n3', 'undo:n2']);
      expect(history.canUndo('c1'), isFalse);
    });

    test('revision 在写入、撤销、重做时都会变化', () async {
      final history = CanvasEditHistory();
      final log = <String>[];
      final start = history.revision.value;
      history.record('c1', _op('node.add', 'n1', at: base, log: log));
      final afterRecord = history.revision.value;
      expect(afterRecord, greaterThan(start));

      await history.undo('c1');
      final afterUndo = history.revision.value;
      expect(afterUndo, greaterThan(afterRecord));

      await history.redo('c1');
      expect(history.revision.value, greaterThan(afterUndo));
    });
  });
}
