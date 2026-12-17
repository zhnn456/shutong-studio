// 职责: 导演预演弹窗的“写入本段提示词 / 只生成此段”两个动作真实回调。
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/features/storyboard/director_rehearsal_dialog.dart';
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

  testWidgets('director rehearsal actions apply prompt and generate only clip', (
    tester,
  ) async {
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    final screenplay = ScreenplayService(db);
    final initial = await screenplay.createInitialStructure();
    final sceneId = await screenplay.createScene(
      screenplayId: (await db.screenplayDao.getRoot())!.id,
      episodeId: initial.episodeId,
      title: '场',
    );
    final shots = StoryboardService(db);
    final clip = await shots.createVideo(
      initial.episodeId,
      values: {
        'title': '段',
        'prompt': '原始提示词',
        'duration_ms': 4000,
        'ratio': '9:16',
        'resolution': '720p',
        'scene_id': sceneId,
        'sort_order': 1,
      },
    );
    String? appliedPrompt;
    var generated = 0;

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
            theme: RevericThemeData.reveric.toThemeData(),
            home: RevericTheme(
              data: RevericThemeData.reveric,
              child: Scaffold(
                body: Builder(
                  builder: (inner) => TextButton(
                    onPressed: () => showStoryboardDirectorRehearsalDialog(
                      inner,
                      service: shots,
                      clip: clip,
                      onApplyPrompt: (prompt) async {
                        appliedPrompt = prompt;
                      },
                      onGenerateClip: () => generated++,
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
    expect(find.byKey(const ValueKey('director-apply-prompt')), findsOneWidget);
    expect(find.byKey(const ValueKey('director-generate-clip')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('director-apply-prompt')));
    await tester.pumpAndSettle();
    expect(appliedPrompt, isNotNull);
    expect(appliedPrompt, isNotEmpty);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('director-generate-clip')));
    await tester.pumpAndSettle();
    expect(generated, 1);
  });
}
