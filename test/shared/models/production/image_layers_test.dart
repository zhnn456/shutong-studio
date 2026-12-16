// 职责: 验证 AI 图层规划 JSON 的解析校验、降级、区域换算与规划提示词。
// 关联文件:
//   lib/shared/models/production/image_layers.dart

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/image_layers.dart';

Map<String, dynamic> _validPlan() => {
  'canPlan': true,
  'layout': 'composition',
  'layers': [
    {
      'name': '背景',
      'description': '纯色背景',
      'kind': 'background',
      'generation': {'prompt': '生成背景', 'background': 'opaque'},
      'editUnit': 'scene',
      'bbox': [0, 0, 1000, 1000],
      'extraction': {'method': 'source'},
    },
    {
      'name': '主角',
      'description': '画面中央的人物',
      'kind': 'object',
      'generation': {'prompt': '生成人物', 'background': 'transparent'},
      'editUnit': 'object',
      'bbox': [200, 100, 600, 900],
      'extraction': {'method': 'source-region', 'shape': 'ellipse'},
    },
  ],
};

void main() {
  test('parses a valid two-layer plan with region and shape', () {
    final plan = parseImageLayerPlan(jsonEncode(_validPlan()));
    expect(plan.layers.length, 2);
    expect(plan.layout, 'composition');
    expect(plan.layers.first.isBackground, isTrue);
    expect(plan.layers.first.extraction, LayerExtractionMethod.source);
    expect(plan.layers.last.extraction, LayerExtractionMethod.sourceRegion);
    expect(plan.layers.last.region?.shape, LayerRegionShape.ellipse);
    expect(plan.degraded, isFalse);
  });

  test('strips code fences before parsing', () {
    final raw = '```json\n${jsonEncode(_validPlan())}\n```';
    expect(parseImageLayerPlan(raw).layers.length, 2);
  });

  test('rejects canPlan=false and invalid layer counts with stable codes', () {
    expect(
      () => parseImageLayerPlan('{"canPlan":false,"reason":"无法读取"}'),
      throwsA(
        isA<LayerPlanException>().having((e) => e.code, 'code', 'cannot_plan'),
      ),
    );
    final plan = _validPlan();
    (plan['layers'] as List).removeLast();
    expect(
      () => parseImageLayerPlan(jsonEncode(plan)),
      throwsA(
        isA<LayerPlanException>().having((e) => e.code, 'code', 'layer_count'),
      ),
    );
    expect(
      () => parseImageLayerPlan('not json'),
      throwsA(
        isA<LayerPlanException>().having((e) => e.code, 'code', 'invalid_json'),
      ),
    );
  });

  test('rejects duplicate names and wrong background kind', () {
    final duplicate = _validPlan();
    (duplicate['layers'] as List)[1]['name'] = '背景';
    expect(
      () => parseImageLayerPlan(jsonEncode(duplicate)),
      throwsA(
        isA<LayerPlanException>().having(
          (e) => e.code,
          'code',
          'duplicate_layer',
        ),
      ),
    );
    final kind = _validPlan();
    (kind['layers'] as List)[0]['kind'] = 'object';
    expect(
      () => parseImageLayerPlan(jsonEncode(kind)),
      throwsA(
        isA<LayerPlanException>().having((e) => e.code, 'code', 'invalid_kind'),
      ),
    );
  });

  test('degrades generate layers to region extraction and records warning', () {
    final plan = _validPlan();
    (plan['layers'] as List)[1]['extraction'] = {'method': 'generate'};
    final parsed = parseImageLayerPlan(jsonEncode(plan));
    expect(parsed.degraded, isTrue);
    expect(parsed.layers[1].extraction, LayerExtractionMethod.sourceRegion);
    expect(parsed.warnings, isEmpty);

    final noRegion = _validPlan();
    (noRegion['layers'] as List)[1].remove('bbox');
    (noRegion['layers'] as List)[1]['extraction'] = {'method': 'generate'};
    final parsedNoRegion = parseImageLayerPlan(jsonEncode(noRegion));
    expect(parsedNoRegion.layers[1].extraction, LayerExtractionMethod.source);
    expect(parsedNoRegion.warnings.single, contains('主角'));
  });

  test('region converts 0..1000 coordinates into pixel bounds', () {
    const region = LayerRegion(left: 200, top: 100, right: 600, bottom: 900);
    final pixels = region.toPixels(1000, 500);
    expect(pixels.x, 200);
    expect(pixels.y, 50);
    expect(pixels.width, 400);
    expect(pixels.height, 400);
  });

  test('planning prompt embeds extra instruction and requests JSON', () {
    final prompt = imageLayerPlanningPrompt(extra: '只拆人物');
    expect(prompt, contains('只拆人物'));
    expect(prompt, contains('"canPlan":true'));
    expect(prompt, contains('source-region'));
  });
}
