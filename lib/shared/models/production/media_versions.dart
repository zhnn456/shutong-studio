// 职责: 节点媒体版本栈的纯数据模型与元数据读写（上限 30 条、当前版本判定、增删切换）。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/media_versions_panel.dart
//   lib/desktop/features/production/node_card.dart
// 遵循的 Rules:
//   .agents/rules/model-naming.md
//
// 改写自 ddcat-ai/open-ai-canvas 的
// web/src/lib/canvas/canvas-media-versions.ts（MIT，见 THIRD_PARTY_NOTICES.md）。

/// 每个节点保留的版本上限；超出时丢弃最早的非当前版本。
const int maxMediaVersions = 30;

/// 版本来源：生成、上传、素材选择、派生处理。
enum MediaVersionSource {
  generate('generate'),
  upload('upload'),
  pick('pick'),
  derive('derive');

  const MediaVersionSource(this.value);
  final String value;

  static MediaVersionSource parse(Object? raw) {
    for (final source in MediaVersionSource.values) {
      if (source.value == raw) return source;
    }
    return MediaVersionSource.upload;
  }
}

/// 一条媒体版本。资源本体始终是资产库里的 [assetId]，不在这里复制文件。
class MediaVersion {
  const MediaVersion({
    required this.id,
    required this.number,
    required this.assetId,
    required this.createdAt,
    required this.source,
    this.providerId,
    this.modelId,
    this.prompt,
    this.params = const {},
    this.durationMs,
    this.label,
  });

  final String id;

  /// 从 1 递增的展示序号（V1/V2…）。
  final int number;
  final String assetId;
  final DateTime createdAt;
  final MediaVersionSource source;
  final String? providerId;
  final String? modelId;
  final String? prompt;

  /// 生成参数：尺寸、比例、分辨率、时长等可比较字段。
  final Map<String, dynamic> params;
  final int? durationMs;
  final String? label;

  Map<String, dynamic> toJson() => {
    'id': id,
    'number': number,
    'assetId': assetId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'source': source.value,
    if (providerId != null) 'providerId': providerId,
    if (modelId != null) 'modelId': modelId,
    if (prompt != null) 'prompt': prompt,
    if (params.isNotEmpty) 'params': params,
    if (durationMs != null) 'durationMs': durationMs,
    if (label != null) 'label': label,
  };

  static MediaVersion? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final assetId = raw['assetId'];
    final createdAt = DateTime.tryParse('${raw['createdAt'] ?? ''}');
    final number = raw['number'];
    if (id is! String || id.isEmpty) return null;
    if (assetId is! String || assetId.isEmpty) return null;
    if (number is! int || number < 1) return null;
    final params = raw['params'];
    return MediaVersion(
      id: id,
      number: number,
      assetId: assetId,
      createdAt: createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      source: MediaVersionSource.parse(raw['source']),
      providerId: raw['providerId'] as String?,
      modelId: raw['modelId'] as String?,
      prompt: raw['prompt'] as String?,
      params: params is Map
          ? {
              for (final entry in params.entries)
                if (entry.key is String) entry.key as String: entry.value,
            }
          : const {},
      durationMs: raw['durationMs'] as int?,
      label: raw['label'] as String?,
    );
  }
}

const String _versionsKey = 'mediaVersions';
const String _currentKey = 'mediaVersionCurrentId';
const String lockedMetadataKey = 'locked';

/// 读取节点元数据里的版本列表；非法条目直接忽略。
List<MediaVersion> parseMediaVersions(Map<String, dynamic>? metadata) {
  final raw = metadata?[_versionsKey];
  if (raw is! List) return const [];
  final versions = <MediaVersion>[];
  for (final entry in raw) {
    final parsed = MediaVersion.tryParse(entry);
    if (parsed != null) versions.add(parsed);
  }
  versions.sort((left, right) => left.number.compareTo(right.number));
  return versions;
}

String? parseCurrentMediaVersionId(Map<String, dynamic>? metadata) {
  final raw = metadata?[_currentKey];
  return raw is String && raw.isNotEmpty ? raw : null;
}

bool mediaVersionLocked(Map<String, dynamic>? metadata) =>
    metadata?[lockedMetadataKey] == true;

/// 当前显示的版本：优先用指针，指针失效时按当前资产 id 回退匹配。
MediaVersion? currentMediaVersion(
  Map<String, dynamic>? metadata, {
  required String? assetId,
}) {
  final versions = parseMediaVersions(metadata);
  if (versions.isEmpty) return null;
  final pointed = versions
      .where((version) => version.id == parseCurrentMediaVersionId(metadata))
      .firstOrNull;
  if (pointed != null && (assetId == null || pointed.assetId == assetId)) {
    return pointed;
  }
  if (assetId == null) return null;
  for (final version in versions.reversed) {
    if (version.assetId == assetId) return version;
  }
  return null;
}

/// 存在可回看的其他版本时才显示版本入口。
bool hasMediaVersionHistory(
  Map<String, dynamic>? metadata, {
  required String? assetId,
}) {
  final versions = parseMediaVersions(metadata);
  if (versions.isEmpty) return false;
  final current = currentMediaVersion(metadata, assetId: assetId);
  return versions.any((version) => version.id != current?.id);
}

int? mediaVersionDisplayNumber(
  Map<String, dynamic>? metadata, {
  required String? assetId,
}) {
  final current = currentMediaVersion(metadata, assetId: assetId);
  if (current != null) return current.number;
  final versions = parseMediaVersions(metadata);
  return versions.isEmpty ? null : versions.last.number;
}

/// 切换/登记版本后的新元数据；不修改传入的 map。
Map<String, dynamic> withCurrentMediaVersion(
  Map<String, dynamic>? metadata,
  String versionId,
) => {...?metadata, _currentKey: versionId};

/// 追加一条版本并设为当前；超过上限时先丢最早的非当前版本。
Map<String, dynamic> appendMediaVersion(
  Map<String, dynamic>? metadata,
  MediaVersion version,
) {
  final existing = [...parseMediaVersions(metadata)];
  existing.add(version);
  var kept = existing;
  if (existing.length > maxMediaVersions) {
    final removable = existing
        .where((item) => item.id != version.id)
        .toList(growable: false)
        .take(existing.length - maxMediaVersions)
        .toSet();
    kept = existing
        .where((item) => !removable.contains(item))
        .toList(growable: false);
  }
  return {
    ...?metadata,
    _versionsKey: kept.map((item) => item.toJson()).toList(growable: false),
    _currentKey: version.id,
  };
}

/// 删除非当前版本；目标是当前版本或不存在时返回 null。
Map<String, dynamic>? removeMediaVersion(
  Map<String, dynamic>? metadata,
  String versionId, {
  required String? assetId,
}) {
  final versions = parseMediaVersions(metadata);
  if (!versions.any((version) => version.id == versionId)) return null;
  final current = currentMediaVersion(metadata, assetId: assetId);
  if (current?.id == versionId) return null;
  return {
    ...?metadata,
    _versionsKey: versions
        .where((version) => version.id != versionId)
        .map((item) => item.toJson())
        .toList(growable: false),
  };
}

/// 生成新版本号：现有最大号 + 1。
int nextMediaVersionNumber(Map<String, dynamic>? metadata) {
  final versions = parseMediaVersions(metadata);
  var max = 0;
  for (final version in versions) {
    if (version.number > max) max = version.number;
  }
  return max + 1;
}

/// 两个版本在提示词/模型/参数上有哪些差异，供版本面板展示。
List<String> mediaVersionDifferences(MediaVersion base, MediaVersion other) {
  final diffs = <String>[];
  if ((base.prompt ?? '').trim() != (other.prompt ?? '').trim()) {
    diffs.add('prompt');
  }
  if (base.modelId != other.modelId) diffs.add('model');
  final keys = {...base.params.keys, ...other.params.keys}.toList()..sort();
  for (final key in keys) {
    if (base.params[key]?.toString() != other.params[key]?.toString()) {
      diffs.add(key);
    }
  }
  if (base.durationMs != other.durationMs) diffs.add('duration');
  return diffs;
}
