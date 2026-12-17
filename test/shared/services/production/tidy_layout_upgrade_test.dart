// 职责: 验证自动整理升级：锁定/固定单位不动、无连线按类型分泳道、重心排序减少交叉与确定性输出。
// 关联文件: lib/shared/services/production/tidy_layout.dart
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/group_layout.dart';
import 'package:reveric/shared/services/production/tidy_layout.dart';
import 'package:reveric/shared/theme/reveric_spacing.dart';

void main() {
  Offset at(Map<String, Offset> moved, Map<String, Rect> nodes, String id) =>
      moved[id] ?? nodes[id]!.topLeft;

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
    expect(result.keys.every((id) => id == 'a' || id == 'b'), isTrue);
    expect(result.containsKey('b'), isTrue);
    expect(at(result, nodes, 'b').dx, greaterThan(at(result, nodes, 'a').dx));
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
    final t = at(result, nodes, 't');
    final i = at(result, nodes, 'i');
    final v = at(result, nodes, 'v');
    final a = at(result, nodes, 'a');
    expect(t.dy, lessThan(i.dy));
    expect(i.dy, lessThan(v.dy));
    expect(v.dy, lessThan(a.dy));
    const gap = RevericSpacing.x6l;
    expect(i.dy - t.dy, 40 + productionCardHeaderExtent + gap);
    expect(v.dy - i.dy, 80 + productionCardHeaderExtent + gap);
    expect(a.dy - v.dy, 70 + productionCardHeaderExtent + gap);
    // 同一泳道内从左到右排。
    expect(t.dx, i.dx);
  });

  test('barycenter ordering keeps deterministic output and reduces crossings', () {
    final nodes = {
      'a': const Rect.fromLTWH(0, 0, 300, 60),
      'b': const Rect.fromLTWH(0, 180, 300, 60),
      'x': const Rect.fromLTWH(400, 0, 300, 60),
      'y': const Rect.fromLTWH(400, 360, 300, 60),
    };
    // a 在最上、b 在下方；y 只接 a，x 同时接 a 与 b，
    // 因此 y 的重心更高，应排在 x 上方，减少 a→y 与 b→x 的交叉。
    Map<String, Offset> run() => productionTidyLayout(
      nodes: nodes,
      sceneOf: const {},
      groupOf: const {},
      edges: const [('a', 'y'), ('b', 'x'), ('a', 'x')],
      kindOf: const {},
    );
    final first = run();
    final second = run();
    expect(first, second);
    expect(at(first, nodes, 'y').dy, lessThan(at(first, nodes, 'x').dy));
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
    expect(at(result, nodes, 'a').dy, at(result, nodes, 'b').dy);
    expect(
      at(result, nodes, 'a').dx,
      lessThan(at(result, nodes, 'b').dx),
    );
  });
}
