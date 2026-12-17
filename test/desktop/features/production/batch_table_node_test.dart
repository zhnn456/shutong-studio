// 职责: 验证批量创作表弹窗在英文环境导入行时使用本地化标题，节点数据不写入中文默认值。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/features/production/batch_table_node.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/production/batch_table.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('English batch table dialog imports localized row titles', (
    tester,
  ) async {
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    final main = app.AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    addTearDown(main.close);
    final episodeId = (await ScreenplayService(
      db,
    ).createInitialStructure()).episodeId;
    final canvas = ProductionCanvasService(
      StoryboardService(db),
      MediaLibraryService(
        main,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      ),
      'work',
    );
    final canvasId = (await canvas.ensureCanvas(episodeId)).id;
    final node = await canvas.addBatchTable(
      canvasId,
      title: 'Batch',
      data: const BatchTableData(),
    );
    BatchTableData? saved;

    await tester.pumpWidget(
      ProviderScope(
        child: EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: const MergingAssetLoader(),
          startLocale: const Locale('en'),
          fallbackLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: RevericThemeData.reveric.toThemeData(),
              home: RevericTheme(
                data: RevericThemeData.reveric,
                child: Scaffold(
                  body: Builder(
                    builder: (inner) => TextButton(
                      onPressed: () => showProductionBatchTableDialog(
                        inner,
                        service: canvas,
                        node: node,
                        onSave: (data) async {
                          saved = data;
                          return node;
                        },
                      ),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('batch-table-import')),
      'First shot',
    );
    await tester.tap(find.text('Append as rows'));
    await tester.pumpAndSettle();

    final firstTitle = tester
        .widget<TextField>(
          find.byKey(const ValueKey('batch-table-row-title-0')),
        )
        .controller!
        .text;
    expect(firstTitle, 'Shot 1');
    expect(firstTitle, isNot(contains('镜头')));

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.rows.map((row) => row.title).toList(), ['Shot 1']);
    expect(saved!.columns.map((column) => column.label).toList(), [
      'prompt',
      'image',
    ]);
    expect(saved!.toJson().toString(), isNot(contains('提示词')));
    expect(saved!.toJson().toString(), isNot(contains('参考图')));
    expect(saved!.toJson().toString(), isNot(contains('镜头')));
  });
}
