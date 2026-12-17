// 职责: 对白审稿弹窗在英文/中文环境下按结构化问题本地化展示，不泄漏模型层中文文案。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/features/storyboard/dialogue_review_dialog.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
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

  Future<(NovelContentDatabase, StoryboardService, String)> seed() async {
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    final screenplay = ScreenplayService(db);
    final initial = await screenplay.createInitialStructure();
    final episodeId = initial.episodeId;
    final root = (await db.screenplayDao.getRoot())!;
    final sceneId = await screenplay.createScene(
      screenplayId: root.id,
      episodeId: episodeId,
      title: 'Scene',
    );
    await db
        .into(db.characterProfiles)
        .insert(CharacterProfilesCompanion.insert(id: 'c1', name: '李默'));
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-1',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 1,
            type: 'character',
            characterId: const Value('c1'),
          ),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-2',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 2,
            type: 'dialogue',
            textContent: const Value('你来了'),
          ),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-3',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 3,
            type: 'character',
            characterId: const Value('c1'),
          ),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-4',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 4,
            type: 'dialogue',
            textContent: const Value('动手吧'),
          ),
        );
    final shots = StoryboardService(db);
    await shots.createVideo(
      episodeId,
      values: {
        'title': 'Clip 1',
        'prompt': '雨夜推门',
        'duration_ms': 4000,
        'ratio': '9:16',
        'resolution': '720p',
        'scene_id': sceneId,
        'sort_order': 1,
      },
    );
    await shots.createVideo(
      episodeId,
      values: {
        'title': 'Clip 2',
        'prompt': '王五：你来了\n李默：多出来的台词',
        'duration_ms': 4000,
        'ratio': '9:16',
        'resolution': '720p',
        'scene_id': sceneId,
        'sort_order': 2,
      },
    );
    return (db, shots, episodeId);
  }

  Future<void> pumpDialog(
    WidgetTester tester, {
    required Locale locale,
    required StoryboardService shots,
    required String episodeId,
  }) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: [locale],
        path: 'assets/translations',
        assetLoader: const MergingAssetLoader(),
        startLocale: locale,
        fallbackLocale: locale,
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
                    onPressed: () => showStoryboardDialogueReviewDialog(
                      inner,
                      service: shots,
                      episodeId: episodeId,
                      onLocate: (_) {},
                    ),
                    child: const Text('open'),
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
  }

  testWidgets('English dialogue review localizes every issue message', (
    tester,
  ) async {
    final (db, shots, episodeId) = await seed();
    addTearDown(db.close);
    await pumpDialog(
      tester,
      locale: const Locale('en'),
      shots: shots,
      episodeId: episodeId,
    );

    expect(
      find.textContaining('Missing dialogue: 李默 “动手吧”'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Character mismatch: script has “李默”, shot uses “王五”',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Extra dialogue in shots: 李默 “多出来的台词”'),
      findsOneWidget,
    );
    for (final forbidden in [
      '缺少对白',
      '角色不一致',
      '分镜段多出对白',
      '对白重复出现',
      '对白顺序与原文不一致',
    ]) {
      expect(find.textContaining(forbidden), findsNothing);
    }
  });

  testWidgets('Chinese dialogue review uses localized zh-CN messages', (
    tester,
  ) async {
    final (db, shots, episodeId) = await seed();
    addTearDown(db.close);
    await pumpDialog(
      tester,
      locale: const Locale('zh', 'CN'),
      shots: shots,
      episodeId: episodeId,
    );

    expect(find.textContaining('缺少对白：李默「动手吧」'), findsOneWidget);
    expect(
      find.textContaining('角色不一致：原文「李默」，分镜段写成「王五」'),
      findsOneWidget,
    );
    expect(find.textContaining('分镜段多出对白：李默「多出来的台词」'), findsOneWidget);
  });
}
