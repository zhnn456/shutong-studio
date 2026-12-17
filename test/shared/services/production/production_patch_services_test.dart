// 职责: 验证局部重绘能力声明与蒙版/生成图层处理、AI 拆图 generate 保留与元数据资产重映射。
// 关联文件:
//   lib/shared/models/image/catalog.dart
//   lib/shared/models/production/image_request.dart
//   lib/shared/models/production/image_layers.dart
//   lib/shared/models/production/asset_references.dart
//   lib/shared/services/production/image_edit_service.dart
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/production/asset_references.dart';
import 'package:reveric/shared/models/production/image_edit.dart';
import 'package:reveric/shared/models/production/image_layers.dart';
import 'package:reveric/shared/models/production/image_request.dart';
import 'package:reveric/shared/services/production/image_edit_service.dart';

Uint8List _png(int width, int height, int r, int g, int b) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgba8(r, g, b, 255));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('mask redraw capability', () {
    test('declared only for OpenAI Images protocol models that support mask', () {
      final openai = aiProviderBuiltinById('openai')!;
      expect(
        ProductionImageCapabilities(openai, 'gpt-image-1').supportsMaskRedraw,
        isTrue,
      );
      expect(
        ProductionImageCapabilities(openai, 'gpt-image-2').supportsMaskRedraw,
        isTrue,
      );
      // 非官方 OpenAI 协议的渠道即使复用同名模型也不开放蒙版提交。
      final openrouter = openai.copyWith(type: 'openrouter');
      expect(
        ProductionImageCapabilities(
          openrouter,
          'gpt-image-1',
        ).supportsMaskRedraw,
        isFalse,
      );
      // 不支持编辑蒙版的模型保持禁用。
      expect(
        ProductionImageCapabilities(openai, 'dall-e-3').supportsMaskRedraw,
        isFalse,
      );
    });

    test('request json keeps mask asset id round trip', () {
      final openai = aiProviderBuiltinById('openai')!;
      final caps = ProductionImageCapabilities(openai, 'gpt-image-1');
      final request = ProductionImageRequest(
        providerId: 'openai',
        modelId: 'gpt-image-1',
        originalPrompt: 'inpaint',
        prompt: 'inpaint',
        ratio: '1:1',
        resolution: '1K',
        size: caps.size('1:1', '1K'),
        references: const [ProductionImageReference(assetId: 'src')],
        maskAssetId: 'mask-1',
        capabilities: caps.effectiveCapabilities,
      );
      final restored = ProductionImageRequest.fromJson(request.toJson());
      expect(restored.maskAssetId, 'mask-1');
      expect(restored.references.single.assetId, 'src');
    });
  });

  group('provider mask conversion', () {
    const service = ImageEditService();
    test('painted pixels become transparent and unpainted stay opaque black', () {
      final source = _png(20, 20, 255, 255, 255);
      final editMask = service.renderMask(
        width: 20,
        height: 20,
        strokes: const [
          MaskStroke(points: [(x: 10, y: 10)], brushSize: 4),
        ],
      );
      final providerMask = service.toProviderMask(editMask);
      final decoded = img.decodePng(providerMask)!;
      // 涂抹中心在渠道蒙版里透明（需要重绘）。
      expect(decoded.getPixel(10, 10).a, 0);
      // 未涂抹区域不透明且为黑色（保留原图）。
      final untouched = decoded.getPixel(0, 0);
      expect(untouched.a, 255);
      expect(untouched.r, 0);
      expect(untouched.g, 0);
      expect(untouched.b, 0);
      // 源图不被修改。
      expect(img.decodePng(source)!.getPixel(10, 10).a, 255);
    });

    test('puts generated pixels into a same-size transparent layer region', () {
      final generated = _png(40, 20, 220, 30, 30);
      final layer = service.placeGeneratedLayer(
        generated,
        canvasWidth: 100,
        canvasHeight: 80,
        x: 10,
        y: 20,
        width: 20,
        height: 20,
      );
      final image = service.readSize(layer);
      expect(image.width, 100);
      expect(image.height, 80);
      final decoded = img.decodePng(layer)!;
      final inside = decoded.getPixel(20, 30);
      expect(inside.a, 255);
      expect(inside.r, 220);
      expect(decoded.getPixel(0, 0).a, 0);
      expect(decoded.getPixel(50, 50).a, 0);
    });
  });

  test('layer plan keeps generate extraction only when generation is allowed', () {
    const raw = '''
{
  "canPlan": true,
  "layout": "composition",
  "layers": [
    {"name": "背景", "description": "街道", "kind": "background", "generation": {"prompt": "keep background", "background": "opaque"}, "bbox": [0, 0, 1000, 1000], "extraction": {"method": "source"}},
    {"name": "人物", "description": "侦探", "kind": "object", "generation": {"prompt": "draw the detective", "background": "transparent"}, "bbox": [100, 100, 400, 800], "extraction": {"method": "generate"}}
  ]
}
''';
    final degraded = parseImageLayerPlan(raw);
    expect(degraded.layers[1].extraction, LayerExtractionMethod.sourceRegion);
    expect(degraded.degraded, isTrue);

    final allowed = parseImageLayerPlan(raw, allowGenerate: true);
    expect(allowed.layers[1].extraction, LayerExtractionMethod.generate);
    expect(allowed.degraded, isFalse);
  });

  test('metadata asset ids are collected and remapped on import', () {
    final metadata = {
      'mediaVersions': [
        {'id': 'v1', 'assetId': 'a1', 'number': 1},
        {'id': 'v2', 'assetId': 'a2', 'number': 2},
      ],
      'mediaVersionCurrentId': 'v2',
      'inpaintMask': {'assetId': 'm1'},
      'imageEdit': {'type': 'colorGrade', 'sourceAssetId': 'a1'},
      'other': 'keep',
    };
    final ids = <String>{};
    collectMetadataAssetIds(metadata, ids);
    expect(ids, {'a1', 'a2', 'm1'});
    final remapped = remapMetadataAssetIds(metadata, (id) => id == 'a2' ? null : 'new-$id');
    expect(remapped, isNotNull);
    expect(remapped!['other'], 'keep');
    final versions = remapped['mediaVersions'] as List;
    expect(versions.length, 1);
    expect((versions.single as Map)['assetId'], 'new-a1');
    expect(remapped['mediaVersionCurrentId'], 'v1');
    expect((remapped['inpaintMask'] as Map)['assetId'], 'new-m1');
    expect((remapped['imageEdit'] as Map)['sourceAssetId'], 'new-a1');
  });
}
