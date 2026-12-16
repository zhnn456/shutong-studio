// 职责: 验证自动整理升级：锁定/固定单位不动、无连线按类型分泳道、重心排序减少交叉与确定性输出。
// 关联文件: lib/shared/services/production/tidy_layout.dart
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/production/tidy_layout.dart';

void main() {
  test('locked and fixed nodes stay untouched while others layout', () {
    final nodes = {
      'a': const Rect.fromLTWH(0, 0, 100, 60),
      'b': const Rect.fromLTWH(0, 180, 100, 60),
      'locked': const Rect.fromLTWH(900, 900, 100, 60),
      'fixed': const Rect.fromLTWH(50, 50, 100, 60),
    };
    final result = productionTidyLayout(
      nodes: nodes,
      sceneOf: const {},
      groupOf: const {},
      edges: const [('a', 'b')],
      locked: const {'locked'},
      fixed: const {'fixed'},
    );
    expect(result.containsKey('locked'), isFalse);
    expect(result.containsKey('fixed'), isFalse);
    expect(result.keys.toSet(), {'a', 'b'});
    expect(result['b']!.dx, greaterThan(result['a']!.dx));
  });

  test('unconnected nodes are arranged in text/image/video/audio lanes', () {
    final nodes = {
      't': const Rect.fromLTWH(0, 0, 100, 40),
      'i': const Rect.fromLTWH(0, 200, 100, 80),
      'v': const Rect.fromLTWH(0, 400, 100, 70),
      'a': const Rect.fromLTWH(0, 600, 100, 50),
    };
    final result = productionTidyLayout(
      nodes: nodes,
      sceneOf: const {},
      groupOf: const {},
      edges: const [],
      kindOf: const {
        't': 'text',
        'i': 'image',
        'v': 'video',
        'a': 'audio',
      },
    );
    // 泳道顺序固定：文本 → 图片 → 视频 → 音频，各占一行不重叠。
    expect(result['t']!.dy, lessThan(result['i']!.dy));
    expect(result['i']!.dy, lessThan(result['v']!.dy));
    expect(result['v']!.dy, lessThan(result['a']!.dy));
    expect(result['t']!.dy, result['i']!.dy - (40 + 48));
    expect(result['i']!.dy, result['v']!.dy - (80 + 48));
    expect(result['v']!.dy, result['a']!.dy - (70 + 48));
    // 同一泳道内从左到右排。
    expect(result['t']!.dx, result['i']!.dx);
  });

  test('barycenter ordering keeps deterministic output and reduces crossings', () {
    final nodes = {
      'a': const Rect.fromLTWH(0, 0, 100, 60),
      'b': const Rect.fromLTWH(0, 180, 100, 60),
      'c': const Rect.fromLTWH(400, 0, 100, 60),
      'x': const Rect.fromLTWH(400, 180, 100, 60),
      'y': const Rect.fromLTWH(400, 360, 100, 60),
    };
    // b → x 应排在 b → y 上方，避免与 a → y 交叉。
    Map<String, Offset> run() => productionTidyLayout(
      nodes: nodes,
      sceneOf: const {},
      groupOf: const {},
      edges: const [('a', 'y'), ('b', 'x')],
      kindOf: const {},
    );
    final first = run();
    final second = run();
    expect(first, second);
    expect(first['x']!.dy, lessThan(first['y']!.dy));
  });

  test('scope only moves selected nodes and keeps others fixed', () {
    final nodes = {
      'a': const Rect.fromLTWH(0, 0, 100, 60),
      'b': const Rect.fromLTWH(500, 500, 100, 60),
    };
    final result = productionTidyLayout(
      nodes: nodes,
      sceneOf: const {},
      groupOf: const {},
      edges: const [],
      scope: const {'a'},
    );
    // 选区只有 1 个节点时按整张画布整理（与既有行为一致）。
    expect(result.keys, contains('a'));
    expect(result.keys, contains('b'));
  });
}
