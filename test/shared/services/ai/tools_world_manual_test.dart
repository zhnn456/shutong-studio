// 职责: 端到端验证 AI 能直接读写「世界观手册」，把内容落进页面那十四格。
// 关联文件:
//   lib/shared/services/ai/tools.dart（_resourceDefinitions.world_manual）
//   lib/shared/services/ai/tools_read.dart（_readWorldManual）
//   lib/shared/services/ai/tools_write.dart（_writeWorldManual）
//   lib/shared/services/ai/tools_edit.dart（_editWorldManual）
//   lib/shared/services/world_manual.dart

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/novel_actions.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/world_manual.dart';
import 'package:reveric/shared/services/working_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AI 读写世界观手册', () {
    late NovelContentDatabase db;
    late AppDatabase appDb;
    late NovelContentService contentService;
    late AiToolManager toolManager;

    setUp(() {
      db = NovelContentDatabase.forTest(NativeDatabase.memory());
      appDb = AppDatabase.forTest(NativeDatabase.memory());
      contentService = NovelContentService(db);
      final overlay = WorkingOverlayService(
        db,
        contentService,
        novelActionsService: NovelActionsService(appDb),
      );
      toolManager = AiToolManager(
        contentService,
        workingOverlayService: overlay,
      )..registerAllTools();
    });

    tearDown(() async {
      await db.close();
      await appDb.close();
    });

    Future<Map<String, dynamic>> write(
      String path,
      Map<String, dynamic> extra,
    ) {
      return toolManager.executeTool(
        name: 'Write',
        input: {'path': path, ...extra},
        callId: 'call_w_${path.hashCode}',
      );
    }

    Future<Map<String, dynamic>> read(String path) {
      return toolManager.executeTool(
        name: 'Read',
        input: {'path': path},
        callId: 'call_r_${path.hashCode}',
      );
    }

    test('Read 空手册返回全字段与 exists=false', () async {
      final result = await read('world_manual');
      expect(result['path'], 'world_manual');
      expect(result['exists'], false);
      expect(result['one_line'], '');
      expect(result['rules_summary'], '');
      expect(result['hint'], contains('Write'));
    });

    test('Write 字段后，页面模型能读到同样的值', () async {
      final result = await write('world_manual', {
        'fields': {
          'one_line': '一颗旧印，压着半座残城',
          'core_conflict': '旧印认主，谁都想认，谁认谁死',
          'factions_active': '漕帮、户部',
        },
      });
      expect(result['updated'], true);
      expect(result['fields'], containsAll([
        'one_line',
        'core_conflict',
        'factions_active',
      ]));

      // 页面读的就是这条记录
      final manual = await readWorldManual(db);
      expect(manual, isNotNull);
      expect(manual!.oneLine, '一颗旧印，压着半座残城');
      expect(manual.coreConflict, '旧印认主，谁都想认，谁认谁死');
      expect(manual.factionsActive, '漕帮、户部');
    });

    test('Write 只传一个字段时不覆盖其他字段', () async {
      await write('world_manual', {
        'fields': {'one_line': '第一句', 'tone': '冷峻'},
      });
      await write('world_manual', {
        'fields': {'tone': '苍凉'},
      });
      final manual = await readWorldManual(db);
      expect(manual!.oneLine, '第一句');
      expect(manual.tone, '苍凉');
    });

    test('Write 写同一个值返回 updated=false，不产生版本', () async {
      await write('world_manual', {
        'fields': {'one_line': '不变的一句'},
      });
      final before = (await listWorldManualVersions(db)).length;
      final again = await write('world_manual', {
        'fields': {'one_line': '不变的一句'},
      });
      expect(again['updated'], false);
      expect((await listWorldManualVersions(db)).length, before);
    });

    test('Write 未知字段不会写出半条记录，并在 ignored_fields 里点名', () async {
      final result = await write('world_manual', {
        'fields': {'world_view': '不存在的字段', 'one_line': '正常字段照写'},
      });
      expect(result['ignored_fields'], contains('world_view'));
      expect(result['updated'], true);
      final manual = await readWorldManual(db);
      expect(manual!.oneLine, '正常字段照写');
    });

    test('单字段路径写 value 也能落进对应字段', () async {
      await write('world_manual/rules_summary', {'value': '印在人在，印失人亡'});
      final manual = await readWorldManual(db);
      expect(manual!.rulesSummary, '印在人在，印失人亡');
    });

    test('Read 单个字段返回 value', () async {
      await write('world_manual', {
        'fields': {'reader_glimpse': '城门在雨里慢慢沉'},
      });
      final result = await read('world_manual/reader_glimpse');
      expect(result['value'], '城门在雨里慢慢沉');
    });

    test('Read 未知字段报 invalid_argument', () async {
      final result = await read('world_manual/not_a_field');
      expect(result['error_code'], 'invalid_argument');
    });

    test('Edit 改字只在字段内动，并留下可回滚的版本', () async {
      await write('world_manual', {
        'fields': {'tone': '冷峻而克制'},
      });
      final result = await toolManager.executeTool(
        name: 'Edit',
        input: {
          'path': 'world_manual/tone',
          'old_text': '冷峻而克制',
          'new_text': '冷峻、克制、不煽情',
        },
        callId: 'call_edit_tone',
      );
      expect(result['edited'], true);
      final manual = await readWorldManual(db);
      expect(manual!.tone, '冷峻、克制、不煽情');
      expect(await listWorldManualVersions(db), isNotEmpty, reason: '改完要能回滚');
    });

    test('Edit 不带字段会被明确拒绝，提示先指定一格', () async {
      await write('world_manual', {
        'fields': {'one_line': '一颗旧印', 'tone': '冷峻'},
      });
      final result = await toolManager.executeTool(
        name: 'Edit',
        input: {
          'path': 'world_manual',
          'old_text': '一颗旧印',
          'new_text': '一颗没人敢碰的旧印',
        },
        callId: 'call_edit_any',
      );
      expect(result['error'], isNotNull);
      expect((await readWorldManual(db))!.oneLine, '一颗旧印', reason: '被拒时不改库');
    });

    test('Create 与 Write 等价，首次即建记录', () async {
      final result = await toolManager.executeTool(
        name: 'Create',
        input: {
          'path': 'world_manual',
          'fields': {'locations_available': '破庙、漕渠'},
        },
        callId: 'call_create_wm',
      );
      expect(result['error'], isNull);
      expect((await readWorldManual(db))!.locationsAvailable, '破庙、漕渠');
    });

    test('AI 写的世界观不会再落成 lore 设定文档', () async {
      await write('world_manual', {
        'fields': {'one_line': '只写手册'},
      });
      final loreRows = await (db.select(
        db.documents,
      )..where((t) => t.type.equals('lore'))).get();
      expect(loreRows, isEmpty, reason: '世界观只走 world_manual，不该另建设定文档');
    });
  });
}
