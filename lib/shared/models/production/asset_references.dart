// 职责: 汇总与重映射节点元数据引用的媒体资产（媒体版本栈、局部重绘蒙版、无损调色源图、图层源图）。
// 关联文件:
//   lib/shared/models/production/media_versions.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/canvas_package.dart
// 遵循的 Rules:
//   .agents/rules/data-deletion.md
//   .agents/rules/directory-structure.md
const List<String> _metadataRefKeys = [
  'inpaintMask',
  'imageEdit',
  'imageLayer',
  'imageLayerGroup',
];

/// 收集节点元数据里所有被引用的资产 id：媒体版本栈里的每个版本、蒙版、调色源图、图层源图。
void collectMetadataAssetIds(Map<String, dynamic>? metadata, Set<String> ids) {
  if (metadata == null) return;
  final versions = metadata['mediaVersions'];
  if (versions is List) {
    for (final version in versions) {
      if (version is! Map) continue;
      final assetId = version['assetId'];
      if (assetId is String && assetId.isNotEmpty) ids.add(assetId);
    }
  }
  for (final key in _metadataRefKeys) {
    final map = metadata[key];
    if (map is! Map) continue;
    for (final field in const ['assetId', 'sourceAssetId']) {
      final value = map[field];
      if (value is String && value.isNotEmpty) ids.add(value);
    }
  }
}

/// 把导入/复制后的节点元数据资产 id 按 [remap] 重映射；返回 null 的资产视为未随包导入，
/// 对应版本或元数据条目会被剔除，避免留下悬空资产引用。
Map<String, dynamic>? remapMetadataAssetIds(
  Map<String, dynamic>? metadata,
  String? Function(String assetId) remap,
) {
  if (metadata == null || metadata.isEmpty) return null;
  final output = <String, dynamic>{...metadata};
  final versions = metadata['mediaVersions'];
  if (versions is List) {
    final kept = <Map<String, dynamic>>[];
    final keptIds = <Object?>{};
    for (final version in versions) {
      if (version is! Map) continue;
      final assetId = version['assetId'];
      if (assetId is! String) continue;
      final next = remap(assetId);
      if (next == null) continue;
      final mapped = {...version.cast<String, dynamic>(), 'assetId': next};
      kept.add(mapped);
      keptIds.add(version['id']);
    }
    if (kept.isEmpty) {
      output.remove('mediaVersions');
      output.remove('mediaVersionCurrentId');
    } else {
      output['mediaVersions'] = kept;
      final current = output['mediaVersionCurrentId'];
      if (!keptIds.contains(current)) {
        output['mediaVersionCurrentId'] = kept.last['id'];
      }
    }
  }
  for (final key in _metadataRefKeys) {
    final raw = output[key];
    if (raw is! Map) continue;
    final map = <String, dynamic>{...raw.cast<String, dynamic>()};
    var valid = true;
    for (final field in const ['assetId', 'sourceAssetId']) {
      final value = map[field];
      if (value is! String || value.isEmpty) continue;
      final next = remap(value);
      if (next == null) {
        valid = false;
        break;
      }
      map[field] = next;
    }
    if (valid) {
      output[key] = map;
    } else {
      output.remove(key);
    }
  }
  return output.isEmpty ? null : output;
}
