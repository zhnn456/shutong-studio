// 职责: 验证调色参数/预设、标注与蒙版模型、无损调色来源记录及归一化裁切换算。
// 关联文件:
//   lib/shared/models/production/image_edit.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/image_edit.dart';

void main() {
  test('color grade clamps values and round-trips json', () {
    final grade = const ColorGrade().copyWith(
      brightness: 260,
      contrast: -20,
      saturation: 120,
      hue: 300,
    );
    expect(grade.brightness, 200);
    expect(grade.contrast, 0);
    expect(grade.saturation, 120);
    expect(grade.hue, 180);
    expect(ColorGrade.fromJson(grade.toJson()), grade);
    expect(ColorGrade.neutral.isNeutral, isTrue);
    expect(const ColorGrade(brightness: 120).isNeutral, isFalse);
    expect(ColorGrade.fromJson({'brightness': 55, 'contrast': 80}).brightness, 55);
  });

  test('color presets are unique and include original neutral', () {
    final ids = colorGradePresets.map((preset) => preset.id).toSet();
    expect(ids.length, colorGradePresets.length);
    expect(colorGradePresets.first.id, 'original');
    expect(colorGradePresets.first.grade.isNeutral, isTrue);
    expect(colorGradePresets.skip(1).every((preset) => !preset.grade.isNeutral), isTrue);
  });

  test('annotations and mask strokes round-trip json and reject invalid data', () {
    final annotation = ImageAnnotation(
      kind: ImageAnnotationKind.arrow,
      color: 0xFFFF3B30,
      strokeWidth: 4,
      points: const [(x: 1, y: 2), (x: 30, y: 40)],
    );
    final parsed = ImageAnnotation.tryParse(annotation.toJson());
    expect(parsed?.kind, ImageAnnotationKind.arrow);
    expect(parsed?.points.length, 2);
    expect(parsed?.points.last.x, 30);
    expect(ImageAnnotation.tryParse({'kind': 'brush'}), isNull);

    final stroke = MaskStroke(
      points: const [(x: 3, y: 4), (x: 5, y: 6)],
      brushSize: 24,
      erase: true,
    );
    final parsedStroke = MaskStroke.tryParse(stroke.toJson());
    expect(parsedStroke?.erase, isTrue);
    expect(parsedStroke?.brushSize, 24);
    expect(MaskStroke.tryParse({'points': [], 'brushSize': 10}), isNull);
  });

  test('color grade node source metadata round-trips', () {
    const source = ColorGradeSource(
      sourceAssetId: 'asset-1',
      grade: ColorGrade(brightness: 110, hue: 12),
    );
    final parsed = ColorGradeSource.tryParse(source.toJson());
    expect(parsed?.sourceAssetId, 'asset-1');
    expect(parsed?.grade, source.grade);
    expect(ColorGradeSource.tryParse({'type': 'other'}), isNull);
  });

  test('normalized crop rect converts to clamped pixel bounds', () {
    final rect = normalizedCropRect(
      left: 0.25,
      top: 0.1,
      right: 0.75,
      bottom: 0.6,
      width: 400,
      height: 200,
    );
    expect(rect.left, 100);
    expect(rect.top, 20);
    expect(rect.right, 300);
    expect(rect.bottom, 120);
    final tiny = normalizedCropRect(
      left: 0.5,
      top: 0.5,
      right: 0.5,
      bottom: 0.5,
      width: 100,
      height: 100,
    );
    expect(tiny.width, greaterThan(0));
    expect(tiny.height, greaterThan(0));
  });
}
