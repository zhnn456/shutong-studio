// 职责: 剧本体检的端到端冒烟 —— 用真实的示例剧本把 42 门全跑一遍。
//
// 说明: 不 mock 门规则、不 mock 数据库：建一份示例剧本 → 打开它的内容库 →
//       依次跑大纲 14 门、剧本 10 门、分镜 18 门 → 断言不抛异常、门数与 id 齐全。
//       这条测试挂了，说明「剧本体检」按钮点开必崩。
//
// 关联文件:
//   lib/desktop/features/screenplay/review_dialog.dart
//   lib/shared/services/review/*.dart

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/initialization/demo_screenplay.dart';
import 'package:reveric/shared/services/review/outline_gate_loader.dart';
import 'package:reveric/shared/services/review/outline_gates.dart';
import 'package:reveric/shared/services/review/script_gate_loader.dart';
import 'package:reveric/shared/services/review/script_gates.dart';
import 'package:reveric/shared/services/review/storyboard_gate_loader.dart';
import 'package:reveric/shared/services/review/storyboard_gates.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  SharedPreferences.setMockInitialValues({});
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late AppDatabase appDatabase;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('review_smoke_');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    await RevericPaths.initialize();
    appDatabase = AppDatabase.forTest(NativeDatabase.memory());
  });

  tearDown(() async {
    await NovelContentDatabase.closeAllCached();
    await appDatabase.close();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test('示例剧本跑完 42 门不抛异常，门 id 齐全且不重复', () async {
    final novelId = await createDemoScreenplay(appDatabase);
    final novel = (await appDatabase.novelDao.get(novelId))!;
    final database = NovelContentDatabase(novel.contentDatabasePath!);
    addTearDown(database.close);

    final root = await database.screenplayDao.getRoot();
    expect(root, isNotNull, reason: '示例剧本必须能取到剧本根');

    final outline = evaluateOutlineGates(
      await OutlineGateSource(database).load(root!.id),
    );
    final script = evaluateScriptGates(
      await ScriptGateSource(database).load(root.id),
    );
    final storyboard = evaluateStoryboardGates(
      await StoryboardGateSource(database).load(root.id),
    );

    expect(outline, hasLength(14));
    expect(script, hasLength(10));
    expect(storyboard, hasLength(18));

    final all = [...outline, ...script, ...storyboard];
    expect(all.map((gate) => gate.id).toSet(), hasLength(all.length));
    for (final gate in all) {
      expect(gate.label, isNotEmpty, reason: gate.id);
      if (gate.failed) {
        expect(gate.detail, isNotEmpty, reason: '${gate.id} 失败必须写清病灶');
      }
    }

    final failures = all.where((gate) => gate.failed).length;
    final skipped = all.where((gate) => gate.skipped).length;
    // 只做信息记录：示例剧本本就不保证零失败，但失败项必须是可读的中文说明。
    // ignore: avoid_print
    print(
      '剧本体检冒烟：共 ${all.length} 门，失败 $failures，跳过 $skipped，'
      '通过 ${all.length - failures - skipped}',
    );
  });
}