// 职责: 世界观手册与 AI 之间的字段契约 —— 合并、抢救、字段名对齐。
// 关联文件:
//   lib/shared/services/world_manual.dart
//   lib/shared/services/ai/tools.dart（_worldManualFields）
//   lib/desktop/widgets/workspace/world_manual_panel.dart（_blockFields）

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/world_manual.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WorldManual 与 AI 的字段契约', () {
    test('aiFieldLabels 覆盖页面全部输入框，不含多余键', () {
      expect(
        WorldManual.aiFieldLabels.keys.toSet(),
        {
          'name',
          'impression_tags',
          'one_line',
          'reader_glimpse',
          'tone',
          'core_conflict',
          'rules_summary',
          'rules_detail',
          'factions_active',
          'factions_pressure',
          'locations_available',
          'locations_risk',
          'tension_relations',
          'tension_outcome',
        },
      );
    });

    test('toAiFields 与 aiFieldLabels 键顺序一致，空字段也返回', () {
      const manual = WorldManual();
      final fields = manual.toAiFields();
      expect(fields.keys.toList(), WorldManual.aiFieldLabels.keys.toList());
      expect(fields.values.every((value) => value == ''), isTrue);
    });

    test('mergeAiFields 只改传入的字段', () {
      const base = WorldManual(
        name: '孤臣灭国',
        oneLine: '原样',
        coreConflict: '别动我',
      );
      final merged = base.mergeAiFields({
        'one_line': '一颗旧印，半座残城',
        'factions_active': '漕帮、户部',
        'reader_glimpse': '',
      });
      expect(merged.oneLine, '一颗旧印，半座残城');
      expect(merged.factionsActive, '漕帮、户部');
      expect(merged.readerGlimpse, '');
      expect(merged.coreConflict, '别动我', reason: '没传的字段必须原样保留');
      expect(merged.name, '孤臣灭国');
    });

    test('mergeAiFields 超长按上限截断，不抛错', () {
      final merged = const WorldManual().mergeAiFields({
        'rules_summary': '规' * (worldManualFieldMaxCharacters + 500),
      });
      expect(merged.rulesSummary.length, worldManualFieldMaxCharacters);
    });

    test('mergeAiFields 收到 null 视为清空该字段', () {
      const base = WorldManual(oneLine: '有内容');
      expect(base.mergeAiFields({'one_line': null}).oneLine, '');
    });

    test('decode 遇到被写成 Markdown 的历史内容时按标签抢救', () {
      const legacy = '''
# 世界观手册

## 一句话世界印象
一颗旧印压在残城上。

## 核心规则 · 总纲
印在人在，印失人亡。

## 主要势力 · 活跃势力
漕帮、户部
''';
      final manual = WorldManual.decode(legacy);
      expect(manual.oneLine, '一颗旧印压在残城上。');
      expect(manual.rulesSummary, '印在人在，印失人亡。');
      expect(manual.factionsActive, '漕帮、户部');
    });

    test('decode 认不出任何标签时回落为空手册，不抛错', () {
      final manual = WorldManual.decode('随便一段没有标题的文字');
      expect(manual.oneLine, '');
      expect(manual.name, '');
    });

    test('decode 正常 JSON 不受抢救逻辑影响', () {
      const original = WorldManual(name: '汴京诡卷', oneLine: '一座会吃人的城');
      final decoded = WorldManual.decode(original.encode());
      expect(decoded.oneLine, '一座会吃人的城');
      expect(decoded.name, '汴京诡卷');
    });

    test('AI 写入再读出是同一个值（截断与换行都不变形）', () {
      final merged = const WorldManual().mergeAiFields({
        'tone': '冷峻\n克制\n\n不煽情',
        'locations_available': '破庙、漕渠、户部后堂',
      });
      final roundTrip = WorldManual.decode(merged.encode());
      expect(roundTrip.tone, '冷峻\n克制\n\n不煽情');
      expect(roundTrip.locationsAvailable, '破庙、漕渠、户部后堂');
    });
  });
}
