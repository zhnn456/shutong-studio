// 职责: 从画布节点与片段派生「类型→资产→版本」资产视图，聚合同一资产的多版本引用、
//       自动拆镜批次与图层组，不新增数据库表。
// 关联文件:
//   lib/shared/models/production/media_versions.dart
//   lib/shared/models/production/asset_references.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/canvas_assets_view.dart
// 遵循的 Rules:
//   .agents/rules/directory-structure.md
//   .agents/rules/testing.md
import 'asset_references.dart';
import 'media_versions.dart';

/// 资产视图只关心的是媒体类型，未知类型归入 [other]。
enum CanvasAssetType { image, video, audio, other }

CanvasAssetType canvasAssetTypeOf(String? raw) => switch (raw) {
  'image' => CanvasAssetType.image,
  'video' => CanvasAssetType.video,
  'audio' => CanvasAssetType.audio,
  _ => CanvasAssetType.other,
};

class CanvasAssetInfo {
  const CanvasAssetInfo({required this.id, required this.name, this.type});
  final String id;
  final String name;
  final String? type;
}

class CanvasAssetNodeInput {
  const CanvasAssetNodeInput({
    required this.id,
    required this.title,
    required this.type,
    this.mediaAssetId,
    this.clipId,
    this.parentId,
    this.metadata,
  });
  final String id;
  final String title;
  final String type;
  final String? mediaAssetId;
  final String? clipId;
  final String? parentId;
  final Map<String, dynamic>? metadata;
}

class CanvasAssetClipInput {
  const CanvasAssetClipInput({
    required this.id,
    this.adoptedAssetId,
  });
  final String id;
  final String? adoptedAssetId;
}

class CanvasAssetUsage {
  const CanvasAssetUsage({
    required this.nodeId,
    required this.nodeTitle,
    this.clipId,
  });
  final String nodeId;
  final String nodeTitle;
  final String? clipId;
}

class CanvasAssetVersionRef {
  const CanvasAssetVersionRef({
    required this.nodeId,
    required this.nodeTitle,
    required this.version,
    required this.isCurrent,
  });
  final String nodeId;
  final String nodeTitle;
  final MediaVersion version;
  final bool isCurrent;
}

class CanvasAssetEntry {
  const CanvasAssetEntry({
    required this.assetId,
    required this.name,
    required this.type,
    required this.nodes,
    required this.versions,
  });
  final String assetId;
  final String name;
  final CanvasAssetType type;
  final List<CanvasAssetUsage> nodes;
  final List<CanvasAssetVersionRef> versions;
}

class CanvasAssetTypeGroup {
  const CanvasAssetTypeGroup({required this.type, required this.assets});
  final CanvasAssetType type;
  final List<CanvasAssetEntry> assets;
}

/// 节点派生的批次：自动拆镜产出的子视频/关键帧，或 AI 拆图的图层组。
class CanvasAssetBatch {
  const CanvasAssetBatch({
    required this.kind,
    required this.label,
    required this.nodeId,
    required this.assetIds,
  });
  final String kind;
  final String label;
  final String nodeId;
  final List<String> assetIds;
}

class CanvasAssetViewData {
  const CanvasAssetViewData({required this.groups, required this.batches});
  final List<CanvasAssetTypeGroup> groups;
  final List<CanvasAssetBatch> batches;
  bool get isEmpty =>
      batches.isEmpty && groups.every((group) => group.assets.isEmpty);
}

/// 纯函数派生，输入顺序变化不影响输出（类型、名称、时间、版本号排序）。
CanvasAssetViewData buildCanvasAssetView({
  required List<CanvasAssetNodeInput> nodes,
  required List<CanvasAssetClipInput> clips,
  required Map<String, CanvasAssetInfo> assets,
  bool includeOtherTypes = false,
}) {
  final clipById = {for (final clip in clips) clip.id: clip};
  final usages = <String, Map<String, CanvasAssetUsage>>{};
  final versions = <String, Map<String, CanvasAssetVersionRef>>{};
  void addUsage(String assetId, CanvasAssetNodeInput node) {
    if (!assets.containsKey(assetId)) return;
    usages.putIfAbsent(assetId, () => {})[node.id] = CanvasAssetUsage(
      nodeId: node.id,
      nodeTitle: node.title,
      clipId: node.clipId,
    );
  }

  for (final node in nodes) {
    final direct = <String>{};
    final clip = node.clipId == null ? null : clipById[node.clipId];
    final displayedAssetId = node.mediaAssetId ?? clip?.adoptedAssetId;
    if (displayedAssetId != null) direct.add(displayedAssetId);
    collectMetadataAssetIds(node.metadata, direct);
    for (final assetId in direct) {
      addUsage(assetId, node);
    }
    final rawVersions = node.metadata?['mediaVersions'];
    if (rawVersions is List) {
      final current = currentMediaVersion(
        node.metadata,
        assetId: displayedAssetId ?? '',
      );
      for (final raw in rawVersions) {
        final version = MediaVersion.tryParse(raw);
        if (version == null) continue;
        final assetId = version.assetId;
        if (!direct.contains(assetId)) direct.add(assetId);
        addUsage(assetId, node);
        versions.putIfAbsent(assetId, () => {})['${node.id}:${version.id}'] =
            CanvasAssetVersionRef(
              nodeId: node.id,
              nodeTitle: node.title,
              version: version,
              isCurrent: current?.id == version.id,
            );
      }
    }
  }

  final byType = <CanvasAssetType, List<CanvasAssetEntry>>{};
  for (final entry in usages.entries) {
    final info = assets[entry.key];
    if (info == null) continue;
    final type = canvasAssetTypeOf(info.type);
    if (type == CanvasAssetType.other && !includeOtherTypes) continue;
    final nodeList = entry.value.values.toList()
      ..sort((a, b) {
        final byTitle = a.nodeTitle.compareTo(b.nodeTitle);
        return byTitle != 0 ? byTitle : a.nodeId.compareTo(b.nodeId);
      });
    final versionList = (versions[entry.key]?.values.toList() ?? [])
      ..sort((a, b) {
        final byTime = a.version.createdAt.compareTo(b.version.createdAt);
        if (byTime != 0) return byTime;
        final byNumber = a.version.number.compareTo(b.version.number);
        if (byNumber != 0) return byNumber;
        final byVersion = a.version.id.compareTo(b.version.id);
        return byVersion != 0 ? byVersion : a.nodeId.compareTo(b.nodeId);
      });
    byType.putIfAbsent(type, () => []).add(
      CanvasAssetEntry(
        assetId: entry.key,
        name: info.name,
        type: type,
        nodes: nodeList,
        versions: versionList,
      ),
    );
  }
  final groups = <CanvasAssetTypeGroup>[];
  for (final type in CanvasAssetType.values) {
    final list = byType[type];
    if (list == null || list.isEmpty) continue;
    list.sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (byName != 0) return byName;
      final byRawName = a.name.compareTo(b.name);
      return byRawName != 0 ? byRawName : a.assetId.compareTo(b.assetId);
    });
    groups.add(CanvasAssetTypeGroup(type: type, assets: List.unmodifiable(list)));
  }
  return CanvasAssetViewData(
    groups: List.unmodifiable(groups),
    batches: List.unmodifiable(_buildBatches(nodes, assets)),
  );
}

List<CanvasAssetBatch> _buildBatches(
  List<CanvasAssetNodeInput> nodes,
  Map<String, CanvasAssetInfo> assets,
) {
  final batches = <CanvasAssetBatch>[];
  for (final node in nodes) {
    final metadata = node.metadata;
    if (metadata == null) continue;
    final autoShots = metadata['autoShots'];
    if (autoShots is Map) {
      final ids = <String>{};
      final segments = autoShots['segments'];
      if (segments is List) {
        for (final segment in segments) {
          if (segment is! Map) continue;
          final video = segment['videoAssetId'];
          final keyframe = segment['keyframeAssetId'];
          if (video is String && assets.containsKey(video)) ids.add(video);
          if (keyframe is String && assets.containsKey(keyframe)) {
            ids.add(keyframe);
          }
        }
      }
      final drafts = autoShots['drafts'];
      if (drafts is List) {
        for (final draft in drafts) {
          if (draft is! Map) continue;
          final video = draft['videoAssetId'];
          final keyframe = draft['keyframeAssetId'];
          if (video is String && assets.containsKey(video)) ids.add(video);
          if (keyframe is String && assets.containsKey(keyframe)) {
            ids.add(keyframe);
          }
        }
      }
      if (ids.isNotEmpty) {
        batches.add(
          CanvasAssetBatch(
            kind: 'autoShots',
            label: node.title,
            nodeId: node.id,
            assetIds: List.unmodifiable(ids.toList()..sort()),
          ),
        );
      }
    }
    if (metadata['imageLayerGroup'] is Map) {
      final members =
          nodes.where((member) => member.parentId == node.id).toList()
            ..sort((a, b) => a.id.compareTo(b.id));
      final ids = <String>[];
      for (final member in members) {
        final layer = member.metadata?['imageLayer'];
        if (layer is! Map) continue;
        final assetId = member.mediaAssetId;
        if (assetId != null && assets.containsKey(assetId)) {
          ids.add(assetId);
        }
      }
      if (ids.isNotEmpty) {
        batches.add(
          CanvasAssetBatch(
            kind: 'imageLayerGroup',
            label: node.title,
            nodeId: node.id,
            assetIds: List.unmodifiable(ids),
          ),
        );
      }
    }
  }
  batches.sort((a, b) {
    final byKind = a.kind.compareTo(b.kind);
    if (byKind != 0) return byKind;
    final byNode = a.nodeId.compareTo(b.nodeId);
    return byNode != 0 ? byNode : a.label.compareTo(b.label);
  });
  return batches;
}
