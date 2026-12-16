// 职责: 验证画布外观按画布存取、文本节点字号联动、节点搜索、边校验与节点信息弹窗数据。
// 关联文件: lib/shared/models/production/canvas_workspace.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/canvas_workspace.dart';

void main() {
  test('appearance round-trips inside canvas settings without touching other keys', () {
    const appearance = CanvasAppearance(
      background: CanvasBackgroundStyle.grid,
      showEdges: false,
    );
    final settings = withCanvasAppearance({'other': 1}, appearance);
    expect(settings['other'], 1);
    expect(canvasAppearanceFromSettings(settings), appearance);
    expect(canvasAppearanceFromSettings(null), const CanvasAppearance());
    expect(
      CanvasAppearance.fromJson({'background': 'unknown', 'showEdges': 'x'}),
      const CanvasAppearance(),
    );
  });

  test('text node font size scales with node size and clamps', () {
    final small = textNodeFontSize(width: 120, height: 80);
    final normal = textNodeFontSize(width: 260, height: 180);
    final large = textNodeFontSize(width: 900, height: 700);
    expect(small, lessThan(normal));
    expect(normal, lessThan(large));
    expect(textNodeFontSize(width: 60, height: 40), greaterThanOrEqualTo(11));
    expect(textNodeFontSize(width: 2000, height: 2000), lessThanOrEqualTo(40));
  });

  test('searchCanvasNodes matches title, content, type and versions', () {
    final nodes = [
      (
        id: 'n1',
        title: '主角设定',
        type: 'text',
        content: '一个雨夜里的侦探',
        metadata: null,
      ),
      (
        id: 'n2',
        title: '镜头',
        type: 'image',
        content: '',
        metadata: {
          'mediaVersions': [
            {
              'id': 'v1',
              'assetId': 'a',
              'number': 1,
              'createdAt': '2026-01-01T00:00:00.000Z',
              'source': 'generate',
              'prompt': '霓虹雨夜街口',
            },
          ],
        },
      ),
    ];
    expect(searchCanvasNodes(nodes: nodes, query: '  '), isEmpty);
    expect(
      searchCanvasNodes(nodes: nodes, query: '雨夜').map((h) => h.nodeId),
      ['n1', 'n2'],
    );
    expect(
      searchCanvasNodes(nodes: nodes, query: '设定').single.nodeId,
      'n1',
    );
    expect(
      searchCanvasNodes(nodes: nodes, query: 'image').single.nodeId,
      'n2',
    );
  });

  test('edge validation keeps edges between active nodes and drops dangling ones', () {
    final result = partitionEdgesForRestore(
      edges: const [
        (id: 'e1', source: 'a', target: 'b'),
        (id: 'e2', source: 'a', target: 'deleted'),
        (id: 'e3', source: 'gone', target: 'b'),
      ],
      activeNodeIds: {'a', 'b'},
    );
    expect(result.keep, {'e1'});
    expect(result.drop, {'e2', 'e3'});
    expect(
      validEdgeIds(
        edges: const [
          (id: 'e1', source: 'a', target: 'b'),
          (id: 'e2', source: 'a', target: 'deleted'),
        ],
        activeNodeIds: {'a', 'b'},
      ),
      {'e1'},
    );
  });

  test('shortcut list is non-empty and node info counts versions and assets', () {
    expect(productionCanvasShortcutHints, isNotEmpty);
    expect(
      productionCanvasShortcutHints.any((hint) => hint.keys.contains('Ctrl+Z')),
      isTrue,
    );
    final info = canvasNodeInfo(
      nodeId: 'node-1',
      title: '成图',
      type: 'image',
      x: 10,
      y: 20,
      width: 300,
      height: 200,
      mediaAssetId: 'current',
      metadata: {
        'mediaVersions': [
          {
            'id': 'v1',
            'assetId': 'old',
            'number': 1,
            'createdAt': '2026-01-01T00:00:00.000Z',
            'source': 'generate',
          },
          {
            'id': 'v2',
            'assetId': 'current',
            'number': 2,
            'createdAt': '2026-01-02T00:00:00.000Z',
            'source': 'generate',
          },
        ],
        'imageLayer': {'index': 2},
        'inpaintMask': {'assetId': 'mask-asset'},
      },
    );
    expect(info.versionCount, 2);
    expect(info.layerIndex, 2);
    expect(info.assetIds, containsAll(['current', 'mask-asset', 'old']));
  });
}
