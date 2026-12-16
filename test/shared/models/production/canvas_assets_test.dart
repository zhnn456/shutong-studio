// 职责: 验证画布资产视图派生（类型→资产→版本）、版本聚合、批次与图层组、确定性排序与空状态。
// 关联文件: lib/shared/models/production/canvas_assets.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/canvas_assets.dart';

Map<String, dynamic> _version(
  String id,
  String assetId,
  int number, {
  String? prompt,
  int minute = 0,
}) => {
  'id': id,
  'assetId': assetId,
  'number': number,
  'createdAt': DateTime.utc(2026, 1, 1, 0, minute).toIso8601String(),
  'source': 'generate',
  'prompt': prompt,
};

void main() {
  test('derives type -> asset -> versions and marks current per node', () {
    final nodes = [
      const CanvasAssetNodeInput(
        id: 'n1',
        title: '主角图',
        type: 'image',
        mediaAssetId: 'a2',
        metadata: {
          'mediaVersions': [
            {
              'id': 'v1',
              'assetId': 'a1',
              'number': 1,
              'createdAt': '2026-01-01T00:00:00.000Z',
              'source': 'generate',
              'prompt': 'first',
            },
            {
              'id': 'v2',
              'assetId': 'a2',
              'number': 2,
              'createdAt': '2026-01-01T00:01:00.000Z',
              'source': 'generate',
              'prompt': 'second',
            },
          ],
          'mediaVersionCurrentId': 'v2',
        },
      ),
      const CanvasAssetNodeInput(
        id: 'n2',
        title: '剪辑视频',
        type: 'video',
        clipId: 'c1',
      ),
    ];
    final assets = {
      'a1': const CanvasAssetInfo(id: 'a1', name: '旧图', type: 'image'),
      'a2': const CanvasAssetInfo(id: 'a2', name: '新图', type: 'image'),
      'a3': const CanvasAssetInfo(id: 'a3', name: '成片', type: 'video'),
    };
    final data = buildCanvasAssetView(
      nodes: nodes,
      clips: const [CanvasAssetClipInput(id: 'c1', adoptedAssetId: 'a3')],
      assets: assets,
    );
    expect(data.groups.map((group) => group.type), [
      CanvasAssetType.image,
      CanvasAssetType.video,
    ]);
    final images = data.groups.first.assets;
    expect(images.map((entry) => entry.assetId), ['a2', 'a1']);
    final current = images.first.versions.single;
    expect(current.isCurrent, isTrue);
    expect(current.version.prompt, 'second');
    final older = images[1].versions.single;
    expect(older.isCurrent, isFalse);
    expect(older.nodeId, 'n1');
    expect(data.batches, isEmpty);
  });

  test('aggregates auto-shot batches and image layer groups', () {
    final nodes = [
      const CanvasAssetNodeInput(
        id: 'vid',
        title: '原视频',
        type: 'video',
        metadata: {
          'autoShots': {
            'segments': [
              {'videoAssetId': 'sv1', 'keyframeAssetId': 'k1'},
              {'videoAssetId': 'sv2', 'keyframeAssetId': 'k2'},
            ],
          },
        },
      ),
      const CanvasAssetNodeInput(
        id: 'grp',
        title: '图层组',
        type: 'group',
        metadata: {'imageLayerGroup': {'layout': 'stack'}},
      ),
      const CanvasAssetNodeInput(
        id: 'layerB',
        title: '背景',
        type: 'media',
        parentId: 'grp',
        mediaAssetId: 'lb',
        metadata: {
          'imageLayer': {'index': 0, 'name': 'background'},
        },
      ),
      const CanvasAssetNodeInput(
        id: 'layerA',
        title: '人物',
        type: 'media',
        parentId: 'grp',
        mediaAssetId: 'la',
        metadata: {
          'imageLayer': {'index': 1, 'name': 'object'},
        },
      ),
    ];
    final assets = {
      'sv1': const CanvasAssetInfo(id: 'sv1', name: '镜头1', type: 'video'),
      'sv2': const CanvasAssetInfo(id: 'sv2', name: '镜头2', type: 'video'),
      'k1': const CanvasAssetInfo(id: 'k1', name: '帧1', type: 'image'),
      'k2': const CanvasAssetInfo(id: 'k2', name: '帧2', type: 'image'),
      'lb': const CanvasAssetInfo(id: 'lb', name: '背景', type: 'image'),
      'la': const CanvasAssetInfo(id: 'la', name: '人物', type: 'image'),
    };
    final data = buildCanvasAssetView(
      nodes: nodes,
      clips: const [],
      assets: assets,
    );
    final auto = data.batches.firstWhere((batch) => batch.kind == 'autoShots');
    expect(auto.label, '原视频');
    expect(auto.assetIds, ['k1', 'k2', 'sv1', 'sv2']);
    final layers = data.batches.firstWhere(
      (batch) => batch.kind == 'imageLayerGroup',
    );
    expect(layers.nodeId, 'grp');
    expect(layers.assetIds, ['la', 'lb']);
  });

  test('empty canvas produces empty view and output is deterministic', () {
    final empty = buildCanvasAssetView(
      nodes: const [],
      clips: const [],
      assets: const {},
    );
    expect(empty.isEmpty, isTrue);

    final nodes = [
      const CanvasAssetNodeInput(
        id: 'b',
        title: 'B',
        type: 'media',
        mediaAssetId: 'a2',
      ),
      const CanvasAssetNodeInput(
        id: 'a',
        title: 'A',
        type: 'media',
        mediaAssetId: 'a1',
      ),
    ];
    final assets = {
      'a1': const CanvasAssetInfo(id: 'a1', name: 'z', type: 'audio'),
      'a2': const CanvasAssetInfo(id: 'a2', name: 'y', type: 'audio'),
    };
    final first = buildCanvasAssetView(
      nodes: nodes,
      clips: const [],
      assets: assets,
    );
    final reversed = buildCanvasAssetView(
      nodes: nodes.reversed.toList(),
      clips: const [],
      assets: assets,
    );
    expect(
      first.groups.single.assets.map((e) => e.assetId),
      reversed.groups.single.assets.map((e) => e.assetId),
    );
    expect(first.groups.single.type, CanvasAssetType.audio);
  });
}
