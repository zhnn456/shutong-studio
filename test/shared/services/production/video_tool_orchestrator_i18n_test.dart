// 职责: 验证自动拆镜/重拍默认标题走本地化 key，英文环境不出现中文默认标题。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/video_tool_orchestrator.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('auto-shot and retake default titles are localized in English', (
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
      StoryboardService(db, contentKind: contentKindScreenplay),
      MediaLibraryService(
        main,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      ),
      'work',
    );
    await canvas.ensureCanvas(episodeId);
    final source = await canvas.shots.createVideo(
      episodeId,
      values: const {'title': 'Source', 'prompt': 'p'},
    );
    final node = await canvas.ensureShotNode(source.id);
    await canvas.updateNodeMetadata(
      node.id,
      (metadata) => {
        ...?metadata,
        'autoShots': {
          'drafts': [
            {
              'index': 1,
              'startMs': 0,
              'endMs': 2500,
              'videoAssetId': 'va1',
              'keyframeAssetId': 'ka1',
              'title': '',
            },
          ],
        },
      },
    );

    await tester.pumpWidget(
      EasyLocalization(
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
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final result = await VideoToolOrchestrator().backfillAutoShots(
      canvas,
      node.id,
    );
    final created = await canvas.shots.getShot(result.createdClipIds.single);
    expect(created, isNotNull);
    expect(created!.title, 'Shot 1');
    expect(created.title, isNot(contains('镜头')));
    expect(
      tr(
        LocaleKeys.productionRetakeTitle,
        namedArgs: {'title': 'Clip', 'start': '1.0s', 'end': '2.0s'},
      ),
      'Clip · Retake 1.0s-2.0s',
    );
  });
}
