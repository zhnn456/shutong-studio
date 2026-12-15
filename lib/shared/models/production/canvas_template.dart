// 职责: 画布工作流模板的数据模型（内置骨架、题材预设、用户自存模板条目）。
// 关联文件:
//   lib/shared/models/production/canvas_template_presets.dart
//   lib/shared/services/production/canvas_template_service.dart
import 'dart:convert';

/// 题材。决定骨架套用哪一套提示词话术，也是列表页的分组依据。
enum CanvasTemplateGenre {
  general('通用'),
  wuxia('武侠'),
  xuanhuan('玄幻'),
  urban('都市'),
  suspense('悬疑');

  const CanvasTemplateGenre(this.label);

  final String label;

  static CanvasTemplateGenre parse(Object? raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.name == raw) {
          return value;
        }
      }
    }
    return CanvasTemplateGenre.general;
  }
}

/// 骨架里的一个节点。位置用画布坐标，实例化时直接落到该位置。
class CanvasTemplateNodeSpec {
  const CanvasTemplateNodeSpec({
    required this.type,
    required this.title,
    this.prompt = '',
    this.content = '',
    this.shotSize,
    this.cameraMove,
    this.durationMs,
    this.ratio,
    this.resolution,
    required this.x,
    required this.y,
  });

  /// 节点类型：`video`（生成镜头）/ `image`（图片镜头）/ `text`（说明条）。
  final String type;
  final String title;
  final String prompt;
  final String content;
  final String? shotSize;
  final String? cameraMove;
  final int? durationMs;
  final String? ratio;
  final String? resolution;
  final double x;
  final double y;
}

/// 内置骨架。内容随安装包发布，不需要用户准备任何素材。
class CanvasTemplatePreset {
  const CanvasTemplatePreset({
    required this.id,
    required this.name,
    required this.description,
    required this.genre,
    required this.nodes,
  });

  final String id;
  final String name;
  final String description;
  final CanvasTemplateGenre genre;
  final List<CanvasTemplateNodeSpec> nodes;

  int get nodeCount => nodes.length;
}

/// 题材话术：实例化时追加到每条镜头提示词尾部，并单独落一张设定说明条。
class CanvasTemplateStyleGuide {
  const CanvasTemplateStyleGuide({
    required this.genre,
    required this.title,
    required this.instruction,
    required this.promptSuffix,
  });

  final CanvasTemplateGenre genre;
  final String title;

  /// 落在画布上的题材设定说明条正文。
  final String instruction;

  /// 追加到每条镜头提示词的画面话术。
  final String promptSuffix;
}

/// 模板条目：内置骨架和用户自存模板共用一种列表形态。
class CanvasTemplateEntry {
  const CanvasTemplateEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.genre,
    required this.nodeCount,
    this.builtIn = false,
    this.preset,
    this.zipPath,
    this.createdAt,
  });

  final String id;
  final String name;
  final String description;
  final CanvasTemplateGenre genre;
  final int nodeCount;
  final bool builtIn;
  final CanvasTemplatePreset? preset;

  /// 用户自存模板的压缩包绝对路径；内置模板为 null。
  final String? zipPath;
  final DateTime? createdAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'genre': genre.name,
    'nodeCount': nodeCount,
    'createdAt': createdAt?.toIso8601String(),
  };

  static CanvasTemplateEntry? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      return null;
    }
    final rawCount = raw['nodeCount'];
    final rawCreatedAt = raw['createdAt'];
    return CanvasTemplateEntry(
      id: id,
      name: name,
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
      genre: CanvasTemplateGenre.parse(raw['genre']),
      nodeCount: rawCount is int && rawCount >= 0 ? rawCount : 0,
      createdAt: rawCreatedAt is String
          ? DateTime.tryParse(rawCreatedAt)
          : null,
    );
  }

  static String encodeAll(Iterable<CanvasTemplateEntry> entries) =>
      jsonEncode([for (final entry in entries) entry.toJson()]);
}
