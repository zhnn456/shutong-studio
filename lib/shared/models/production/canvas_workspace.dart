// 职责: 画布工作区的纯逻辑模型：外观与隐藏连线（按画布设置 JSON 存取）、节点搜索、
//       回收站边校验、文本节点字号随尺寸联动与快捷键清单。
// 关联文件:
//   lib/shared/services/production/canvas_trash_service.dart
//   lib/desktop/features/production/canvas_workspace_extras.dart
//   lib/desktop/features/production/text_node.dart
//   lib/desktop/features/production/prompt_field.dart
// 遵循的 Rules:
//   .agents/rules/directory-structure.md
//   .agents/rules/testing.md
import 'asset_references.dart';
import 'media_versions.dart';

/// 画布背景纹理。
enum CanvasBackgroundStyle { plain, dots, grid }

/// 按画布保存的外观偏好，存于 `canvases.settings` JSON。
class CanvasAppearance {
  const CanvasAppearance({
    this.background = CanvasBackgroundStyle.plain,
    this.showEdges = true,
  });

  final CanvasBackgroundStyle background;

  /// 是否显示节点连线；关闭只隐藏渲染，不删除边数据。
  final bool showEdges;

  CanvasAppearance copyWith({
    CanvasBackgroundStyle? background,
    bool? showEdges,
  }) => CanvasAppearance(
    background: background ?? this.background,
    showEdges: showEdges ?? this.showEdges,
  );

  Map<String, dynamic> toJson() => {
    'background': background.name,
    'showEdges': showEdges,
  };

  static CanvasAppearance fromJson(Object? raw) {
    if (raw is! Map) return const CanvasAppearance();
    final backgroundName = raw['background'];
    final background = CanvasBackgroundStyle.values
        .where((style) => style.name == backgroundName)
        .firstOrNull;
    final showEdges = raw['showEdges'];
    return CanvasAppearance(
      background: background ?? CanvasBackgroundStyle.plain,
      showEdges: showEdges is bool ? showEdges : true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CanvasAppearance &&
      other.background == background &&
      other.showEdges == showEdges;

  @override
  int get hashCode => Object.hash(background, showEdges);
}

const String canvasAppearanceSettingsKey = 'appearance';

CanvasAppearance canvasAppearanceFromSettings(Map<String, dynamic>? settings) =>
    CanvasAppearance.fromJson(settings?[canvasAppearanceSettingsKey]);

Map<String, dynamic> withCanvasAppearance(
  Map<String, dynamic>? settings,
  CanvasAppearance appearance,
) => {
  ...?settings,
  canvasAppearanceSettingsKey: appearance.toJson(),
};

/// 文本节点字号随宽高联动：按面积开方相对默认卡片大小缩放，限制在 11–40。
double textNodeFontSize({
  double? width,
  double? height,
  double base = 14,
}) {
  const defaultWidth = 260.0;
  const defaultHeight = 180.0;
  final w = (width ?? defaultWidth).clamp(60.0, 2000.0);
  final h = (height ?? defaultHeight).clamp(40.0, 2000.0);
  final scale = (w * h / (defaultWidth * defaultHeight)).clamp(0.6, 8.0);
  return (base * (0.65 + 0.35 * _sqrt(scale))).clamp(11.0, 40.0);
}

double _sqrt(double value) {
  var guess = value;
  for (var i = 0; i < 12; i++) {
    guess = 0.5 * (guess + value / guess);
  }
  return guess;
}

class CanvasSearchHit {
  const CanvasSearchHit({
    required this.nodeId,
    required this.title,
    required this.type,
    this.excerpt = '',
  });
  final String nodeId;
  final String title;
  final String type;
  final String excerpt;
}

/// 节点搜索：按标题、正文、类型与元数据标签（素材名/描述）匹配，空查询返回空。
List<CanvasSearchHit> searchCanvasNodes({
  required List<
    ({
      String id,
      String title,
      String type,
      String content,
      Map<String, dynamic>? metadata,
    })
  >
  nodes,
  required String query,
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  final hits = <CanvasSearchHit>[];
  for (final node in nodes) {
    final title = node.title.toLowerCase();
    final content = node.content.toLowerCase();
    final type = node.type.toLowerCase();
    final labels = <String>[];
    final versions = node.metadata?['mediaVersions'];
    if (versions is List) {
      for (final version in versions) {
        final parsed = MediaVersion.tryParse(version);
        if (parsed == null) continue;
        if (parsed.prompt != null) labels.add(parsed.prompt!.toLowerCase());
        if (parsed.label != null) labels.add(parsed.label!.toLowerCase());
      }
    }
    final layer = node.metadata?['imageLayer'];
    if (layer is Map) {
      for (final key in const ['name', 'description', 'generationPrompt']) {
        final value = layer[key];
        if (value is String && value.isNotEmpty) labels.add(value.toLowerCase());
      }
    }
    final matchedLabel = labels.any((label) => label.contains(needle));
    final matched =
        title.contains(needle) ||
        content.contains(needle) ||
        type.contains(needle) ||
        matchedLabel;
    if (!matched) continue;
    hits.add(
      CanvasSearchHit(
        nodeId: node.id,
        title: node.title,
        type: node.type,
        excerpt: _excerpt(node.content, needle),
      ),
    );
  }
  hits.sort((a, b) {
    final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return byTitle != 0 ? byTitle : a.nodeId.compareTo(b.nodeId);
  });
  return hits;
}

String _excerpt(String content, String needle) {
  if (content.isEmpty) return '';
  final index = content.toLowerCase().indexOf(needle);
  if (index < 0) {
    return content.length <= 60 ? content : '${content.substring(0, 60)}…';
  }
  final start = (index - 20).clamp(0, content.length);
  final end = (index + needle.length + 40).clamp(0, content.length);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < content.length ? '…' : '';
  return '$prefix${content.substring(start, end)}$suffix';
}

/// 恢复节点/画布时校验边：只保留两端节点都存在且未删除的边。
Set<String> validEdgeIds({
  required Iterable<({String id, String source, String target})> edges,
  required Set<String> activeNodeIds,
}) => {
  for (final edge in edges)
    if (activeNodeIds.contains(edge.source) &&
        activeNodeIds.contains(edge.target))
      edge.id,
};

/// 回收站恢复时的边校验结果：可保留的边与应清理的悬空边。
({Set<String> keep, Set<String> drop}) partitionEdgesForRestore({
  required Iterable<({String id, String source, String target})> edges,
  required Set<String> activeNodeIds,
}) {
  final keep = <String>{};
  final drop = <String>{};
  for (final edge in edges) {
    if (activeNodeIds.contains(edge.source) &&
        activeNodeIds.contains(edge.target)) {
      keep.add(edge.id);
    } else {
      drop.add(edge.id);
    }
  }
  return (keep: keep, drop: drop);
}

/// 快捷键面板展示条目；[keys] 是按键组合文案（如 Ctrl+Z），[labelKey] 是 i18n key。
class CanvasShortcutHint {
  const CanvasShortcutHint({required this.keys, required this.labelKey});
  final String keys;
  final String labelKey;
}

/// 快捷键面板的展示数据；真实按键绑定仍由现有 Shortcuts/Actions 负责。
const List<CanvasShortcutHint> productionCanvasShortcutHints = [
  CanvasShortcutHint(keys: 'Ctrl+Z', labelKey: 'screenplay.production.shortcutUndo'),
  CanvasShortcutHint(keys: 'Ctrl+Shift+Z / Ctrl+Y', labelKey: 'screenplay.production.shortcutRedo'),
  CanvasShortcutHint(keys: 'Ctrl+C / Ctrl+V', labelKey: 'screenplay.production.shortcutCopyPaste'),
  CanvasShortcutHint(keys: 'Delete / Backspace', labelKey: 'screenplay.production.shortcutDelete'),
];

/// 节点信息弹窗展示的数据（只读，不落库）。
class CanvasNodeInfo {
  const CanvasNodeInfo({
    required this.nodeId,
    required this.title,
    required this.type,
    required this.x,
    required this.y,
    this.width,
    this.height,
    this.assetIds = const [],
    this.versionCount = 0,
    this.layerIndex,
    this.modelId,
    this.durationMs,
    this.prompt,
    this.createdAt,
    this.updatedAt,
  });

  final String nodeId;
  final String title;
  final String type;
  final double x;
  final double y;
  final double? width;
  final double? height;
  final List<String> assetIds;
  final int versionCount;
  final int? layerIndex;
  final String? modelId;
  final int? durationMs;
  final String? prompt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

CanvasNodeInfo canvasNodeInfo({
  required String nodeId,
  required String title,
  required String type,
  required double x,
  required double y,
  double? width,
  double? height,
  String? mediaAssetId,
  Map<String, dynamic>? metadata,
  String content = '',
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  final assets = <String>{
    if (mediaAssetId != null && mediaAssetId.isNotEmpty) mediaAssetId,
  };
  collectMetadataAssetIds(metadata, assets);
  final versions = parseMediaVersions(metadata);
  final layer = metadata?['imageLayer'];
  int? layerIndex;
  if (layer is Map && layer['index'] is int) {
    layerIndex = layer['index'] as int;
  }
  final latest = currentMediaVersion(metadata, assetId: mediaAssetId) ??
      (versions.isEmpty ? null : versions.last);
  final prompt = latest?.prompt?.trim();
  return CanvasNodeInfo(
    nodeId: nodeId,
    title: title,
    type: type,
    x: x,
    y: y,
    width: width,
    height: height,
    assetIds: assets.toList()..sort(),
    versionCount: versions.length,
    layerIndex: layerIndex,
    modelId: latest?.modelId,
    durationMs: latest?.durationMs,
    prompt: prompt != null && prompt.isNotEmpty
        ? prompt
        : (content.trim().isEmpty ? null : content.trim()),
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}
