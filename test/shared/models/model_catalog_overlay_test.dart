// 职责: 服务端模型能力目录的解析与覆盖安装语义
// 关联文件:
//   lib/shared/services/ai/model_capability_sync.dart
//   lib/shared/models/models_catalog.dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/models_catalog.dart';
import 'package:reveric/shared/services/ai/model_capability_sync.dart';

void main() {
  tearDown(() => installRemoteModelCatalog(null));

  group('parseCatalog', () {
    test('接受 models 包裹与平铺两种外形', () {
      final wrapped = ModelCapabilitySync.parseCatalog(
        jsonEncode({
          'version': 1,
          'models': {
            'my-model-v9': {
              'matches': ['my-model-*'],
              'limit': {'context': 128000, 'output': 8192},
            },
          },
        }),
      );
      expect(wrapped, isNotNull);
      expect(wrapped!.keys, contains('my-model-v9'));
      expect(wrapped['my-model-v9']!.limit!.context, 128000);

      final flat = ModelCapabilitySync.parseCatalog(
        jsonEncode({
          'flat-model': {'reasoning_efforts': ['low', 'high']},
        }),
      );
      expect(flat!.keys, contains('flat-model'));
      expect(flat['flat-model']!.reasoningEfforts, ['low', 'high']);
    });

    test('坏条目丢弃，好条目照常保留', () {
      final entries = ModelCapabilitySync.parseCatalog(
        jsonEncode({
          'models': {
            'good': {'limit': {'context': 64000}},
            'bad-limit': {'limit': 'tiny'},
            'bad-budget': {
              'budget_tokens': {'low': 'many'},
            },
          },
        }),
      );
      expect(entries, isNotNull);
      expect(entries!.keys, ['good']);
    });

    test('非 JSON 与空表返回 null', () {
      expect(ModelCapabilitySync.parseCatalog('not json'), isNull);
      expect(ModelCapabilitySync.parseCatalog('{}'), isNull);
      expect(ModelCapabilitySync.parseCatalog('[]'), isNull);
    });

    test('温度支持与思考字段按枚举解析', () {
      final entries = ModelCapabilitySync.parseCatalog(
        jsonEncode({
          'kimi-x': {
            'use_thinking_field': true,
            'temperature_support': 'omitted_while_thinking',
          },
          'fixed-x': {'temperature_support': 'fixed'},
        }),
      )!;
      expect(entries['kimi-x']!.useThinkingField, isTrue);
      expect(
        entries['kimi-x']!.temperatureSupport,
        ModelTemperatureSupport.omitted_while_thinking,
      );
      expect(
        entries['fixed-x']!.temperatureSupport,
        ModelTemperatureSupport.fixed,
      );
    });
  });

  group('installRemoteModelCatalog', () {
    test('服务端条目生效，未提及的模型仍走内置', () {
      final applied = installRemoteModelCatalog({
        'brand-new-model': const ModelCatalogEntry(
          limit: ModelCatalogLimit(context: 200000, output: 16000),
        ),
      });
      expect(applied, 1);

      final installed = activeModelCatalog.lookup('brand-new-model');
      expect(installed?.limit?.context, 200000);

      // 内置目录里的已知模型仍然可查（说明是合并而不是替换）。
      final local = activeModelCatalog.lookup('claude-sonnet-4-5');
      expect(local, isNotNull);
    });

    test('服务端可覆盖内置同名条目', () {
      final before = activeModelCatalog.lookup('gpt-5')?.limit?.context;
      installRemoteModelCatalog({
        'gpt-5': const ModelCatalogEntry(
          limit: ModelCatalogLimit(context: 400000),
        ),
      });
      expect(activeModelCatalog.lookup('gpt-5')?.limit?.context, 400000);
      expect(before, isNot(400000));
    });

    test('传 null 恢复纯内置目录', () {
      installRemoteModelCatalog({
        'brand-new-model': const ModelCatalogEntry(),
      });
      expect(activeModelCatalog.lookup('brand-new-model'), isNotNull);

      expect(installRemoteModelCatalog(null), 0);
      expect(activeModelCatalog.lookup('brand-new-model'), isNull);
    });
  });
}
