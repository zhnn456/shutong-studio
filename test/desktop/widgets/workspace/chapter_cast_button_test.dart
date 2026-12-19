// 职责: 验证章节编辑页「本章出场」按钮的三种状态（有命中/正文已写/不占位）
// 关联文件:
//   lib/desktop/widgets/workspace/chapter_cast_button.dart
//   lib/shared/services/chapter_cast.dart
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/widgets/workspace/chapter_cast_button.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

CharacterProfile _character({required String id, required String name}) {
  final now = DateTime(2026, 11, 22);
  return CharacterProfile(
    arcPoints: '',
    id: id,
    name: name,
    role: characterRoleSupporting,
    gender: characterGenderUnknown,
    aliases: const [],
    tags: const [],
    identity: '',
    age: '未知',
    motivation: '',
    arc: '',
    appearance: '',
    description: '',
    biography: '',
    personality: '',
    behaviorTags: const [],
    currentState: '',
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
    photos: const [],
  );
}

Future<void> _pumpButton(
  WidgetTester tester, {
  required TextEditingController outline,
  required TextEditingController content,
  required List<CharacterProfile> characters,
}) async {
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh', 'CN')],
      path: 'assets/translations',
      assetLoader: const MergingAssetLoader(),
      fallbackLocale: const Locale('zh', 'CN'),
      startLocale: const Locale('zh', 'CN'),
      child: Builder(
        builder: (context) {
          return MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: RevericThemeData.reveric.toThemeData(),
            home: RevericTheme(
              data: RevericThemeData.reveric,
              child: Scaffold(
                body: ChapterCastButton(
                  outlineController: outline,
                  contentController: content,
                  characters: characters,
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('章纲写了人只在按钮旁挂漏人数字，点开才看明细', (tester) async {
    final outline = TextEditingController(text: '沈砚推门，柳七在灯下抄书');
    final content = TextEditingController(text: '');
    await _pumpButton(
      tester,
      outline: outline,
      content: content,
      characters: [
        _character(id: 'c1', name: '沈砚'),
        _character(id: 'c2', name: '柳七'),
      ],
    );

    expect(find.text('本章出场 2'), findsOneWidget);
    expect(find.byTooltip('正文未写，按章纲统计'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    // 未点开时不直接铺人物名，写作区不再被占掉。
    expect(find.text('沈砚'), findsNothing);

    await tester.tap(find.text('本章出场 2'));
    await tester.pumpAndSettle();

    expect(find.text('沈砚'), findsOneWidget);
    expect(find.text('柳七'), findsOneWidget);
    expect(find.textContaining('正文未写，按章纲统计'), findsNWidgets(2));
  });

  testWidgets('正文写到角色后漏人数字消失，明细显示正文次数', (tester) async {
    final outline = TextEditingController(text: '沈砚推门');
    final content = TextEditingController(text: '沈砚坐下，沈砚开口。');
    await _pumpButton(
      tester,
      outline: outline,
      content: content,
      characters: [_character(id: 'c1', name: '沈砚')],
    );

    expect(find.text('本章出场 1'), findsOneWidget);
    expect(find.byTooltip('正文未写，按章纲统计'), findsNothing);

    await tester.tap(find.text('本章出场 1'));
    await tester.pumpAndSettle();

    expect(find.textContaining('正文 2'), findsOneWidget);
  });

  testWidgets('没有人物卡时按钮整体不出现', (tester) async {
    await _pumpButton(
      tester,
      outline: TextEditingController(text: '沈砚推门'),
      content: TextEditingController(),
      characters: const [],
    );

    expect(find.textContaining('本章出场'), findsNothing);
    expect(find.byType(RevericButton), findsNothing);
  });

  testWidgets('有人物卡但都没命中时按钮整体不出现', (tester) async {
    await _pumpButton(
      tester,
      outline: TextEditingController(),
      content: TextEditingController(),
      characters: [_character(id: 'c1', name: '沈砚')],
    );

    expect(find.textContaining('本章出场'), findsNothing);
  });
}
