// 职责: 验证本地图片像素管线 — 裁切、标注、调色、去背景、蒙版、图层提取、透明裁边与合成。
// 关联文件:
//   lib/shared/services/production/image_edit_service.dart

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/models/production/image_edit.dart';
import 'package:reveric/shared/models/production/image_layers.dart';
import 'package:reveric/shared/services/production/image_edit_service.dart';

const _service = ImageEditService();

Uint8List _encode(img.Image image) => Uint8List.fromList(img.encodePng(image));

img.Image _solid(int width, int height, int r, int g, int b, {int a = 255}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(r, g, b, a));
  return image;
}

Uint8List _whiteWithCenterSquare() {
  final image = _solid(5, 5, 250, 250, 250);
  img.fillRect(
    image,
    x1: 1,
    y1: 1,
    x2: 3,
    y2: 3,
    color: img.ColorRgba8(220, 20, 20, 255),
  );
  return _encode(image);
}

void main() {
  test('crop clamps to bounds and produces requested size', () {
    final source = _encode(_solid(10, 8, 10, 20, 30));
    expect(_service.readSize(source), (width: 10, height: 8));
    final cropped = _service.crop(source, x: 2, y: 1, width: 5, height: 4);
    expect(_service.readSize(cropped), (width: 5, height: 4));
    // 越界时收敛到图像边界，不抛错。
    final clamped = _service.crop(source, x: 8, y: 6, width: 50, height: 50);
    expect(_service.readSize(clamped), (width: 2, height: 2));
  });

  test('crop rejects undecodable bytes', () {
    expect(
      () => _service.crop(Uint8List.fromList([1, 2, 3]), x: 0, y: 0, width: 1, height: 1),
      throwsA(isA<ImageEditException>()),
    );
  });

  test('colorGrade neutral returns identical bytes and non-neutral changes pixels', () {
    final source = _encode(_solid(4, 4, 120, 120, 120));
    expect(_service.colorGrade(source, ColorGrade.neutral), same(source));
    final brighter = _service.colorGrade(
      source,
      const ColorGrade(brightness: 160),
    );
    final decoded = img.decodeImage(brighter)!;
    expect(decoded.getPixel(0, 0).r, greaterThan(120));
  });

  test('annotate draws rectangle pixels in requested color', () {
    final source = _encode(_solid(30, 30, 255, 255, 255));
    final annotated = _service.annotate(source, const [
      ImageAnnotation(
        kind: ImageAnnotationKind.rectangle,
        color: 0xFFFF0000,
        strokeWidth: 3,
        points: [(x: 5, y: 5), (x: 25, y: 25)],
      ),
    ]);
    final decoded = img.decodeImage(annotated)!;
    final pixel = decoded.getPixel(5, 5);
    expect(pixel.r, greaterThan(200));
    expect(pixel.g, lessThan(60));
    expect(pixel.b, lessThan(60));
  });

  test('annotate supports brush, arrow and text without failing', () {
    final source = _encode(_solid(60, 60, 255, 255, 255));
    final annotated = _service.annotate(source, const [
      ImageAnnotation(
        kind: ImageAnnotationKind.brush,
        color: 0xFF00FF00,
        strokeWidth: 4,
        points: [(x: 2, y: 2), (x: 30, y: 30)],
      ),
      ImageAnnotation(
        kind: ImageAnnotationKind.arrow,
        color: 0xFF0000FF,
        strokeWidth: 3,
        points: [(x: 10, y: 40), (x: 50, y: 45)],
      ),
      ImageAnnotation(
        kind: ImageAnnotationKind.text,
        color: 0xFF000000,
        strokeWidth: 3,
        points: [(x: 5, y: 50)],
        text: 'A',
        fontSize: 24,
      ),
    ]);
    expect(img.decodeImage(annotated)!.width, 60);
  });

  test('removeBackground clears border-connected background and keeps subject', () {
    final result = _service.removeBackground(_whiteWithCenterSquare(), tolerance: 20);
    final decoded = img.decodeImage(result)!;
    expect(decoded.getPixel(0, 0).a, 0);
    expect(decoded.getPixel(4, 4).a, 0);
    expect(decoded.getPixel(2, 2).a, greaterThan(200));
  });

  test('removeBackground with trim crops to subject bounds', () {
    final result = _service.removeBackground(
      _whiteWithCenterSquare(),
      tolerance: 20,
      trim: true,
    );
    final size = _service.readSize(result);
    // 中心 3x3 红色方块（1..3）裁边后应为 3x3。
    expect(size, (width: 3, height: 3));
  });

  test('renderMask paints white strokes and erases them back to transparent', () {
    final painted = _service.renderMask(
      width: 20,
      height: 20,
      strokes: const [
        MaskStroke(points: [(x: 10, y: 10)], brushSize: 10),
      ],
    );
    final decoded = img.decodeImage(painted)!;
    expect(decoded.getPixel(10, 10).a, greaterThan(200));
    expect(decoded.getPixel(10, 10).r, 255);
    expect(decoded.getPixel(0, 0).a, 0);

    final erased = _service.renderMask(
      width: 20,
      height: 20,
      strokes: const [
        MaskStroke(points: [(x: 10, y: 10)], brushSize: 10),
        MaskStroke(points: [(x: 10, y: 10)], brushSize: 14, erase: true),
      ],
    );
    expect(img.decodeImage(erased)!.getPixel(10, 10).a, 0);
  });

  test('extractLayer keeps only the region opaque on a same-size canvas', () {
    final source = _encode(_solid(10, 10, 200, 100, 50));
    final layer = _service.extractLayer(
      source,
      x: 2,
      y: 3,
      width: 4,
      height: 5,
      shape: LayerRegionShape.rect,
    );
    final decoded = img.decodeImage(layer)!;
    expect(decoded.width, 10);
    expect(decoded.height, 10);
    expect(decoded.getPixel(2, 3).a, greaterThan(0));
    expect(decoded.getPixel(5, 7).a, greaterThan(0));
    expect(decoded.getPixel(0, 0).a, 0);
    expect(decoded.getPixel(8, 8).a, 0);
  });

  test('trimTransparent removes fully transparent margins', () {
    final image = img.Image(width: 8, height: 8, numChannels: 4);
    img.fillRect(
      image,
      x1: 2,
      y1: 2,
      x2: 5,
      y2: 4,
      color: img.ColorRgba8(10, 200, 10, 255),
    );
    final trimmed = _service.trimTransparent(_encode(image));
    expect(_service.readSize(trimmed), (width: 4, height: 3));
  });

  test('compositeLayers merges transparent layers into one image', () {
    final background = _encode(_solid(4, 4, 20, 20, 20));
    final top = img.Image(width: 4, height: 4, numChannels: 4);
    img.fillRect(
      top,
      x1: 0,
      y1: 0,
      x2: 1,
      y2: 1,
      color: img.ColorRgba8(255, 0, 0, 255),
    );
    final composited = _service.compositeLayers([background, _encode(top)]);
    final decoded = img.decodeImage(composited)!;
    expect(decoded.getPixel(0, 0).r, greaterThan(200));
    expect(decoded.getPixel(3, 3).r, lessThan(60));
    expect(
      () => _service.compositeLayers(const []),
      throwsA(isA<ImageEditException>()),
    );
    expect(
      () => _service.compositeLayers([
        background,
        _encode(_solid(2, 2, 1, 1, 1)),
      ]),
      throwsA(isA<ImageEditException>()),
    );
  });
}
