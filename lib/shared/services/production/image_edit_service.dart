// 职责: 纯 Dart 本地图片像素处理 — 裁切、标注、调色、蒙版、去背景、区域提取、透明裁边、图层合成。
// 关联文件:
//   lib/shared/models/production/image_edit.dart
//   lib/shared/services/production/image_edit_orchestrator.dart
//   lib/shared/services/production/layer_orchestrator.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/error-handling.md
//
// 不依赖 FFmpeg 或模型配置，可在后台 isolate 直接调用。

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../models/production/image_edit.dart';
import '../../models/production/image_layers.dart';

/// 本地图片编辑失败；[code] 为稳定错误码，由界面转成本地化提示。
class ImageEditException implements Exception {
  const ImageEditException(this.code);
  final String code;
  @override
  String toString() => 'ImageEditException($code)';
}

class ImageEditService {
  const ImageEditService();

  img.Image _decode(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    if (image == null) throw const ImageEditException('decode_failed');
    return image;
  }

  Uint8List _encode(img.Image image) => Uint8List.fromList(img.encodePng(image));

  /// 读图尺寸；非法图片抛 [ImageEditException]。
  ({int width, int height}) readSize(Uint8List bytes) {
    final image = _decode(bytes);
    return (width: image.width, height: image.height);
  }

  /// 裁切；矩形自动裁剪到图像范围内，空区域报错。
  Uint8List crop(
    Uint8List bytes, {
    required int x,
    required int y,
    required int width,
    required int height,
  }) {
    final image = _decode(bytes);
    final left = x.clamp(0, image.width - 1);
    final top = y.clamp(0, image.height - 1);
    final right = (x + width).clamp(left + 1, image.width);
    final bottom = (y + height).clamp(top + 1, image.height);
    final cropped = img.copyCrop(
      image,
      x: left,
      y: top,
      width: right - left,
      height: bottom - top,
    );
    return _encode(cropped);
  }

  /// 按顺序绘制标注（画笔/矩形/箭头/文字）；坐标为原图像素。
  Uint8List annotate(Uint8List bytes, List<ImageAnnotation> annotations) {
    final image = _decode(bytes);
    for (final annotation in annotations) {
      final color = _color(annotation.color);
      final thickness = annotation.strokeWidth.round().clamp(1, 200);
      switch (annotation.kind) {
        case ImageAnnotationKind.brush:
          for (var i = 1; i < annotation.points.length; i++) {
            final from = annotation.points[i - 1];
            final to = annotation.points[i];
            img.drawLine(
              image,
              x1: from.x.round(),
              y1: from.y.round(),
              x2: to.x.round(),
              y2: to.y.round(),
              color: color,
              thickness: thickness,
            );
          }
          if (annotation.points.length == 1) {
            _fillCircle(
              image,
              annotation.points.first.x,
              annotation.points.first.y,
              thickness / 2,
              color,
            );
          }
        case ImageAnnotationKind.rectangle:
          if (annotation.points.length < 2) break;
          final from = annotation.points.first;
          final to = annotation.points.last;
          img.drawRect(
            image,
            x1: from.x.round(),
            y1: from.y.round(),
            x2: to.x.round(),
            y2: to.y.round(),
            color: color,
            thickness: thickness,
          );
        case ImageAnnotationKind.arrow:
          if (annotation.points.length < 2) break;
          final from = annotation.points.first;
          final to = annotation.points.last;
          img.drawLine(
            image,
            x1: from.x.round(),
            y1: from.y.round(),
            x2: to.x.round(),
            y2: to.y.round(),
            color: color,
            thickness: thickness,
          );
          final angle = math.atan2(to.y - from.y, to.x - from.x);
          final head = math.max(thickness * 3.0, 14.0);
          for (final offset in [2.6, -2.6]) {
            final tipX = to.x + math.cos(angle + offset) * head;
            final tipY = to.y + math.sin(angle + offset) * head;
            img.drawLine(
              image,
              x1: to.x.round(),
              y1: to.y.round(),
              x2: tipX.round(),
              y2: tipY.round(),
              color: color,
              thickness: thickness,
            );
          }
        case ImageAnnotationKind.text:
          if (annotation.points.isEmpty || annotation.text.trim().isEmpty) {
            break;
          }
          final font = annotation.fontSize >= 40
              ? img.arial48
              : annotation.fontSize >= 20
              ? img.arial24
              : img.arial14;
          img.drawString(
            image,
            annotation.text,
            font: font,
            x: annotation.points.first.x.round(),
            y: annotation.points.first.y.round(),
            color: color,
          );
      }
    }
    return _encode(image);
  }

  /// 调色（预览与导出共用同一参数）；中性参数直接返回原图字节。
  Uint8List colorGrade(Uint8List bytes, ColorGrade grade) {
    if (grade.isNeutral) return bytes;
    var image = _decode(bytes);
    if (!image.hasAlpha) {
      // adjustColor 的 HSV 分支需要 RGB 三通道；保持原通道数即可。
      image = image.convert(numChannels: 3);
    }
    final graded = img.adjustColor(
      image,
      brightness: grade.brightness / 100,
      contrast: grade.contrast / 100,
      saturation: grade.saturation / 100,
      hue: grade.hue,
    );
    return _encode(graded);
  }

  /// 仅按调色参数编码 PNG；供无损调色节点重算。
  Uint8List renderColorGrade(Uint8List bytes, ColorGrade grade) =>
      colorGrade(bytes, grade);

  /// 从边框向内泛洪去除与背景相近的像素，输出透明 PNG。
  ///
  /// [tolerance] 0..100；[trim] 为 true 时再裁掉四周全透明像素。
  Uint8List removeBackground(
    Uint8List bytes, {
    double tolerance = defaultCutoutTolerance,
    bool trim = false,
  }) {
    final source = _decode(bytes);
    final image = source.hasAlpha
        ? source.convert(numChannels: 4)
        : img.Image.from(source).convert(numChannels: 4);
    final width = image.width;
    final height = image.height;
    // 背景色采样自图片四周边框。
    var r = 0, g = 0, b = 0, count = 0;
    void sample(int x, int y) {
      final pixel = image.getPixel(x, y);
      r += pixel.r.round();
      g += pixel.g.round();
      b += pixel.b.round();
      count++;
    }

    for (var x = 0; x < width; x++) {
      sample(x, 0);
      if (height > 1) sample(x, height - 1);
    }
    for (var y = 1; y < height - 1; y++) {
      sample(0, y);
      if (width > 1) sample(width - 1, y);
    }
    final bgR = r / count, bgG = g / count, bgB = b / count;
    // RGB 空间最大欧氏距离 sqrt(3)*255 ≈ 441.67。
    final threshold = (tolerance.clamp(0, 100) / 100) * 441.67;
    bool isBackground(int index) {
      final pixel = image.getPixel(index % width, index ~/ width);
      final dr = pixel.r - bgR;
      final dg = pixel.g - bgG;
      final db = pixel.b - bgB;
      return math.sqrt(dr * dr + dg * dg + db * db) <= threshold;
    }

    final visited = Uint8List(width * height);
    final queue = <int>[];
    void seed(int x, int y) {
      final index = y * width + x;
      if (visited[index] == 1 || !isBackground(index)) return;
      visited[index] = 1;
      queue.add(index);
    }

    for (var x = 0; x < width; x++) {
      seed(x, 0);
      if (height > 1) seed(x, height - 1);
    }
    for (var y = 1; y < height - 1; y++) {
      seed(0, y);
      if (width > 1) seed(width - 1, y);
    }
    var head = 0;
    while (head < queue.length) {
      final index = queue[head++];
      final x = index % width;
      final y = index ~/ width;
      void visit(int nx, int ny) {
        if (nx < 0 || ny < 0 || nx >= width || ny >= height) return;
        final next = ny * width + nx;
        if (visited[next] == 1 || !isBackground(next)) return;
        visited[next] = 1;
        queue.add(next);
      }

      visit(x - 1, y);
      visit(x + 1, y);
      visit(x, y - 1);
      visit(x, y + 1);
    }
    for (final index in queue) {
      // 仅把 alpha 归零，保留原色；PNG 编码保留 alpha=0。
      image.getPixel(index % width, index ~/ width).a = 0;
    }
    final result = trim ? _trimTransparentImage(image) : image;
    return _encode(result);
  }

  /// 把 [strokes] 渲染成与图像同尺寸的蒙版：白色为需要重绘的区域，其余透明。
  Uint8List renderMask({
    required int width,
    required int height,
    required List<MaskStroke> strokes,
  }) {
    if (width <= 0 || height <= 0) {
      throw const ImageEditException('invalid_size');
    }
    final mask = img.Image(width: width, height: height, numChannels: 4);
    for (final stroke in strokes) {
      final radius = stroke.brushSize / 2;
      for (var i = 0; i < stroke.points.length; i++) {
        final point = stroke.points[i];
        if (i == 0) {
          _paintCircle(mask, point.x, point.y, radius, stroke.erase);
          continue;
        }
        final previous = stroke.points[i - 1];
        final dx = point.x - previous.x;
        final dy = point.y - previous.y;
        final distance = math.sqrt(dx * dx + dy * dy);
        final steps = math.max(1, (distance / math.max(1, radius / 2)).ceil());
        for (var step = 1; step <= steps; step++) {
          final t = step / steps;
          _paintCircle(
            mask,
            previous.x + dx * t,
            previous.y + dy * t,
            radius,
            stroke.erase,
          );
        }
      }
    }
    return _encode(mask);
  }

  /// 把编辑用蒙版（白=重绘、其余透明）转换为渠道提交格式：
  /// 透明 = 需要重绘，其它区域不透明黑色（OpenAI Images edit 的 mask 约定）。
  Uint8List toProviderMask(Uint8List bytes) {
    final source = _decode(bytes).convert(numChannels: 4);
    final output = img.Image(
      width: source.width,
      height: source.height,
      numChannels: 4,
    );
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        final painted = source.getPixel(x, y).a > 0;
        output.setPixelRgba(x, y, 0, 0, 0, painted ? 0 : 255);
      }
    }
    return _encode(output);
  }

  /// 把生成结果按 cover 裁切后放进与源图同尺寸的透明图层，仅 [x,y,w,h] 区域可见。
  Uint8List placeGeneratedLayer(
    Uint8List bytes, {
    required int canvasWidth,
    required int canvasHeight,
    required int x,
    required int y,
    required int width,
    required int height,
  }) {
    if (canvasWidth <= 0 || canvasHeight <= 0) {
      throw const ImageEditException('invalid_size');
    }
    final generated = _decode(bytes).convert(numChannels: 4);
    final canvas = img.Image(
      width: canvasWidth,
      height: canvasHeight,
      numChannels: 4,
    );
    final left = x.clamp(0, canvasWidth - 1);
    final top = y.clamp(0, canvasHeight - 1);
    final targetWidth = width.clamp(1, canvasWidth - left);
    final targetHeight = height.clamp(1, canvasHeight - top);
    final scale = math.max(
      targetWidth / generated.width,
      targetHeight / generated.height,
    );
    final resizedWidth = math.max(1, (generated.width * scale).ceil());
    final resizedHeight = math.max(1, (generated.height * scale).ceil());
    final resized = img.copyResize(
      generated,
      width: resizedWidth,
      height: resizedHeight,
      interpolation: img.Interpolation.linear,
    );
    final offsetX = (resizedWidth - targetWidth) ~/ 2;
    final offsetY = (resizedHeight - targetHeight) ~/ 2;
    for (var py = 0; py < targetHeight; py++) {
      for (var px = 0; px < targetWidth; px++) {
        final source = resized.getPixel(offsetX + px, offsetY + py);
        if (source.a == 0) continue;
        canvas.setPixelRgba(
          left + px,
          top + py,
          source.r,
          source.g,
          source.b,
          source.a,
        );
      }
    }
    return _encode(canvas);
  }

  /// 从原图提取整幅画布同尺寸图层：仅 [x,y,w,h] 区域保留不透明，其余透明。
  Uint8List extractLayer(
    Uint8List bytes, {
    required int x,
    required int y,
    required int width,
    required int height,
    LayerRegionShape shape = LayerRegionShape.rect,
  }) {
    final source = _decode(bytes);
    final layer = img.Image(width: source.width, height: source.height, numChannels: 4);
    final left = x.clamp(0, source.width - 1);
    final top = y.clamp(0, source.height - 1);
    final right = (x + width).clamp(left + 1, source.width);
    final bottom = (y + height).clamp(top + 1, source.height);
    final cx = (right - left) / 2;
    final cy = (bottom - top) / 2;
    final rx = (right - left) / 2;
    final ry = (bottom - top) / 2;
    for (var py = top; py < bottom; py++) {
      for (var px = left; px < right; px++) {
        if (shape == LayerRegionShape.ellipse) {
          final nx = (px + 0.5 - left - cx) / rx;
          final ny = (py + 0.5 - top - cy) / ry;
          if (nx * nx + ny * ny > 1) continue;
        }
        final pixel = source.getPixel(px, py);
        layer.setPixelRgba(
          px,
          py,
          pixel.r,
          pixel.g,
          pixel.b,
          source.hasAlpha ? pixel.a : 255,
        );
      }
    }
    return _encode(layer);
  }

  /// 裁掉四周全透明像素；整张透明时返回原图。
  Uint8List trimTransparent(Uint8List bytes) {
    final image = _decode(bytes).convert(numChannels: 4);
    final trimmed = _trimTransparentImage(image);
    return _encode(trimmed);
  }

  /// 按顺序合成同尺寸图层（透明区域保持透明），输出 PNG。
  Uint8List compositeLayers(List<Uint8List> layers) {
    if (layers.isEmpty) throw const ImageEditException('empty_layers');
    final first = _decode(layers.first).convert(numChannels: 4);
    final canvas = img.Image(width: first.width, height: first.height, numChannels: 4);
    for (final layerBytes in layers) {
      final layer = _decode(layerBytes).convert(numChannels: 4);
      if (layer.width != canvas.width || layer.height != canvas.height) {
        throw const ImageEditException('layer_size_mismatch');
      }
      img.compositeImage(canvas, layer);
    }
    return _encode(canvas);
  }

  img.Image _trimTransparentImage(img.Image source) {
    final image = source.hasAlpha ? source : source.convert(numChannels: 4);
    var minX = image.width, minY = image.height, maxX = -1, maxY = -1;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final pixel = image.getPixel(x, y);
        if (pixel.a > 0) {
          if (x < minX) minX = x;
          if (y < minY) minY = y;
          if (x > maxX) maxX = x;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < minX || maxY < minY) return image;
    return img.copyCrop(
      image,
      x: minX,
      y: minY,
      width: maxX - minX + 1,
      height: maxY - minY + 1,
    );
  }

  void _fillCircle(img.Image image, double cx, double cy, double radius, img.Color color) {
    final r = math.max(0.5, radius);
    final left = (cx - r).floor();
    final right = (cx + r).ceil();
    final top = (cy - r).floor();
    final bottom = (cy + r).ceil();
    for (var y = top; y <= bottom; y++) {
      for (var x = left; x <= right; x++) {
        final dx = x + 0.5 - cx;
        final dy = y + 0.5 - cy;
        if (dx * dx + dy * dy <= r * r) {
          if (x >= 0 && y >= 0 && x < image.width && y < image.height) {
            image.setPixel(x, y, color);
          }
        }
      }
    }
  }

  void _paintCircle(
    img.Image mask,
    double cx,
    double cy,
    double radius,
    bool erase,
  ) {
    final r = math.max(0.5, radius);
    final left = (cx - r).floor();
    final right = (cx + r).ceil();
    final top = (cy - r).floor();
    final bottom = (cy + r).ceil();
    for (var y = top; y <= bottom; y++) {
      if (y < 0 || y >= mask.height) continue;
      for (var x = left; x <= right; x++) {
        if (x < 0 || x >= mask.width) continue;
        final dx = x + 0.5 - cx;
        final dy = y + 0.5 - cy;
        if (dx * dx + dy * dy > r * r) continue;
        if (erase) {
          mask.setPixelRgba(x, y, 0, 0, 0, 0);
        } else {
          mask.setPixelRgba(x, y, 255, 255, 255, 255);
        }
      }
    }
  }

  img.Color _color(int argb) {
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    // 标注颜色不透明，忽略调用方传入的 alpha 通道。
    return img.ColorRgba8(r, g, b, 255);
  }
}
