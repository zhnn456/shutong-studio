// 职责: 本地图片编辑（裁切、标注、调色、蒙版、抠图）的纯数据模型、参数范围与调色预设。
// 关联文件:
//   lib/shared/services/production/image_edit_service.dart
//   lib/desktop/features/production/image_edit/image_edit_dialog.dart
// 遵循的 Rules:
//   .agents/rules/model-naming.md
//
// 调色参数与预设思路改写自 ddcat-ai/open-ai-canvas 的
// web/src/lib/canvas/canvas-color-grade.ts（MIT，见 THIRD_PARTY_NOTICES.md）。

import 'dart:ui' show Rect;

/// 调色参数；100 为中性，色相用角度（-180..180）。
class ColorGrade {
  const ColorGrade({
    this.brightness = 100,
    this.contrast = 100,
    this.saturation = 100,
    this.hue = 0,
  });

  final double brightness;
  final double contrast;
  final double saturation;
  final double hue;

  static const ColorGrade neutral = ColorGrade();

  bool get isNeutral =>
      brightness == 100 &&
      contrast == 100 &&
      saturation == 100 &&
      hue == 0;

  ColorGrade copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? hue,
  }) => ColorGrade(
    brightness: (brightness ?? this.brightness).clamp(0, 200),
    contrast: (contrast ?? this.contrast).clamp(0, 200),
    saturation: (saturation ?? this.saturation).clamp(0, 200),
    hue: (hue ?? this.hue).clamp(-180, 180),
  );

  Map<String, dynamic> toJson() => {
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'hue': hue,
  };

  static ColorGrade fromJson(Object? raw) {
    if (raw is! Map) return neutral;
    double read(String key, double fallback) {
      final value = raw[key];
      return value is num ? value.toDouble() : fallback;
    }

    return ColorGrade(
      brightness: read('brightness', 100).clamp(0, 200),
      contrast: read('contrast', 100).clamp(0, 200),
      saturation: read('saturation', 100).clamp(0, 200),
      hue: read('hue', 0).clamp(-180, 180),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ColorGrade &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.hue == hue;

  @override
  int get hashCode => Object.hash(brightness, contrast, saturation, hue);
}

/// 调色预设；[id] 对应本地化 key（`production.colorGrade.preset.<id>`）。
class ColorGradePreset {
  const ColorGradePreset(this.id, this.grade);
  final String id;
  final ColorGrade grade;
}

const List<ColorGradePreset> colorGradePresets = [
  ColorGradePreset('original', ColorGrade()),
  ColorGradePreset(
    'warmSun',
    ColorGrade(brightness: 106, contrast: 104, saturation: 112, hue: -8),
  ),
  ColorGradePreset(
    'coolBlue',
    ColorGrade(brightness: 102, contrast: 106, saturation: 106, hue: 14),
  ),
  ColorGradePreset(
    'vintage',
    ColorGrade(brightness: 98, contrast: 92, saturation: 78, hue: -12),
  ),
  ColorGradePreset(
    'vivid',
    ColorGrade(brightness: 104, contrast: 112, saturation: 135, hue: 0),
  ),
  ColorGradePreset(
    'mono',
    ColorGrade(brightness: 104, contrast: 110, saturation: 0, hue: 0),
  ),
  ColorGradePreset(
    'night',
    ColorGrade(brightness: 88, contrast: 112, saturation: 92, hue: 18),
  ),
  ColorGradePreset(
    'soft',
    ColorGrade(brightness: 108, contrast: 94, saturation: 96, hue: 0),
  ),
];

/// 标注工具。坐标为原图像素坐标；线宽/字号为单位原图像素。
enum ImageAnnotationKind { brush, rectangle, arrow, text }

class ImageAnnotation {
  const ImageAnnotation({
    required this.kind,
    required this.color,
    required this.strokeWidth,
    this.points = const [],
    this.text = '',
    this.fontSize = 28,
  });

  final ImageAnnotationKind kind;

  /// ARGB 颜色值（不含透明度，画笔始终不透明）。
  final int color;
  final double strokeWidth;

  /// brush：折线经过的点；rectangle/arrow：起点与终点。
  final List<({double x, double y})> points;
  final String text;
  final double fontSize;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'color': color,
    'strokeWidth': strokeWidth,
    'points': [
      for (final point in points) {'x': point.x, 'y': point.y},
    ],
    if (text.isNotEmpty) 'text': text,
    if (kind == ImageAnnotationKind.text) 'fontSize': fontSize,
  };

  static ImageAnnotation? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final kind = ImageAnnotationKind.values
        .where((item) => item.name == raw['kind'])
        .firstOrNull;
    final color = raw['color'];
    final strokeWidth = raw['strokeWidth'];
    if (kind == null || color is! int || strokeWidth is! num) return null;
    final points = <({double x, double y})>[];
    final rawPoints = raw['points'];
    if (rawPoints is List) {
      for (final point in rawPoints) {
        if (point is Map && point['x'] is num && point['y'] is num) {
          points.add((
            x: (point['x'] as num).toDouble(),
            y: (point['y'] as num).toDouble(),
          ));
        }
      }
    }
    final fontSize = raw['fontSize'];
    return ImageAnnotation(
      kind: kind,
      color: color,
      strokeWidth: strokeWidth.toDouble().clamp(1, 200),
      points: points,
      text: raw['text'] as String? ?? '',
      fontSize: fontSize is num ? fontSize.toDouble().clamp(8, 400) : 28,
    );
  }
}

/// 无损调色节点保存在节点元数据里的来源记录。
class ColorGradeSource {
  const ColorGradeSource({required this.sourceAssetId, required this.grade});
  final String sourceAssetId;
  final ColorGrade grade;

  Map<String, dynamic> toJson() => {
    'type': 'colorGrade',
    'sourceAssetId': sourceAssetId,
    'grade': grade.toJson(),
  };

  static ColorGradeSource? tryParse(Object? raw) {
    if (raw is! Map || raw['type'] != 'colorGrade') return null;
    final sourceAssetId = raw['sourceAssetId'];
    if (sourceAssetId is! String || sourceAssetId.isEmpty) return null;
    return ColorGradeSource(
      sourceAssetId: sourceAssetId,
      grade: ColorGrade.fromJson(raw['grade']),
    );
  }
}

/// 局部重绘蒙版的一笔：坐标为图层画布像素；[erase] 为橡皮擦。
class MaskStroke {
  const MaskStroke({
    required this.points,
    required this.brushSize,
    this.erase = false,
  });

  final List<({double x, double y})> points;
  final double brushSize;
  final bool erase;

  Map<String, dynamic> toJson() => {
    'points': [
      for (final point in points) {'x': point.x, 'y': point.y},
    ],
    'brushSize': brushSize,
    if (erase) 'erase': true,
  };

  static MaskStroke? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final brushSize = raw['brushSize'];
    if (brushSize is! num || brushSize <= 0) return null;
    final points = <({double x, double y})>[];
    final rawPoints = raw['points'];
    if (rawPoints is List) {
      for (final point in rawPoints) {
        if (point is Map && point['x'] is num && point['y'] is num) {
          points.add((
            x: (point['x'] as num).toDouble(),
            y: (point['y'] as num).toDouble(),
          ));
        }
      }
    }
    if (points.isEmpty) return null;
    return MaskStroke(
      points: points,
      brushSize: brushSize.toDouble().clamp(1, 2000),
      erase: raw['erase'] == true,
    );
  }
}

const String imageEditMetadataKey = 'imageEdit';
const String inpaintMaskMetadataKey = 'inpaintMask';

/// 节点元数据里最近一次保存的局部重绘蒙版资产 id。
String? maskRedrawAssetId(Map<String, dynamic>? metadata) {
  final raw = metadata?[inpaintMaskMetadataKey];
  if (raw is! Map) return null;
  final assetId = raw['assetId'];
  return assetId is String && assetId.isNotEmpty ? assetId : null;
}

/// 把归一化裁切框（0..1）换算成原图像素矩形，并限制在图像范围内。
Rect normalizedCropRect({
  required double left,
  required double top,
  required double right,
  required double bottom,
  required int width,
  required int height,
}) {
  double clamp01(double value) => value.isFinite ? value.clamp(0.0, 1.0) : 0;
  final l = clamp01(left);
  final t = clamp01(top);
  final r = clamp01(right);
  final b = clamp01(bottom);
  final x = (l * width).floor();
  final y = (t * height).floor();
  final x2 = (r * width).ceil();
  final y2 = (b * height).ceil();
  return Rect.fromLTRB(
    x.toDouble(),
    y.toDouble(),
    (x2 > x ? x2 : x + 1).clamp(0, width).toDouble(),
    (y2 > y ? y2 : y + 1).clamp(0, height).toDouble(),
  );
}
