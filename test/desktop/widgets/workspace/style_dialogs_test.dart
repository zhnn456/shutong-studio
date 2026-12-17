// 职责: 冒烟验证「写作样文」与「文风体检」两个对话框能用真实统计结果渲染并响应交互。
// 关联文件:
//   lib/desktop/widgets/workspace/style_sample_dialog.dart
//   lib/desktop/widgets/workspace/style_check_dialog.dart
//   lib/shared/services/novel_style_analyzer.dart
//   lib/shared/services/novel_style_check.dart
//   lib/shared/components/reveric_button.dart
//   assets/translations/zh-CN/workspace.json
// 遵循的 Rules:
//   .agents/rules/testing.md

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/widgets/workspace/style_check_dialog.dart';
import 'package:reveric/desktop/widgets/workspace/style_sample_dialog.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/services/novel_style_analyzer.dart';
import 'package:reveric/shared/services/novel_style_check.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 660 字样文：够「可用」档，但不到 2000 字的充分档。
final String _sample = '他推门进来。屋里很暗。桌角那盏灯还亮着。' * 30;

/// 正文：句子明显拉长，并塞进套话，用于制造偏离与问题清单。
final String _prose =
    '仿佛过了一个世纪那么久，他站在门口，嘴角勾起一抹几不可察的弧度，'
        '而屋子里的空气忽然就凝固了，谁也没有说话，只有那盏灯在轻轻晃着，'
        '把两个人的影子拉得很长很长，长到一直抵到墙角那堆没有拆开的纸箱上。' *
    12;

Widget _harness(Widget child) {
  return EasyLocalization(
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
            child: Scaffold(body: Center(child: child)),
          ),
        );
      },
    ),
  );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() {
    rootBundle.clear();
  });

  testWidgets('文风体检对话框渲染评分、五维与问题清单', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final profile = analyzeStyleSample(_sample);
    final result = runStyleCheck(profile: profile, chapterText: _prose);
    final flavor = result.findings
        .where((f) => f.kind == StyleFindingKind.flavorPhrase)
        .toList();
    expect(result.hasScore, isTrue);

    await tester.pumpWidget(
      _harness(StyleCheckDialog(result: result, sampleProfile: profile)),
    );
    await tester.pumpAndSettle();

    expect(find.text('文风体检'), findsOneWidget);
    expect(find.text('${result.score}'), findsWidgets);
    expect(find.text('五维对比'), findsOneWidget);
    expect(find.text('问题清单'), findsOneWidget);
    // 套话命中至少给出一条可复制的报告文本。
    expect(flavor, isNotEmpty);
    expect(
      buildStyleCheckReport(
        tester.element(find.text('五维对比')),
        result,
        sampleProfile: profile,
      ),
      contains(flavor.first.phrase),
    );
  });

  testWidgets('样文太短时体检对话框只给引导文案', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final profile = analyzeStyleSample('他推门进来。');
    final result = runStyleCheck(profile: profile, chapterText: _prose);

    await tester.pumpWidget(
      _harness(StyleCheckDialog(result: result, sampleProfile: profile)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('不足 300 字'), findsOneWidget);
    expect(find.text('五维对比'), findsNothing);
  });

  testWidgets('样文对话框展示本机档案并可展开注入内容', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? saved;
    await tester.pumpWidget(
      _harness(
        StyleSampleDialog(
          initialText: _sample,
          onSave: (text) async {
            saved = text;
            return false;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('可用'), findsOneWidget);
    expect(find.text('平均句长'), findsOneWidget);
    expect(find.text('文风样文'), findsOneWidget);
    expect(find.textContaining('## 文风'), findsNothing);

    await tester.tap(find.text('查看写章时注入的内容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('## 文风'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved, _sample);
  });

  testWidgets('样文为空时只显示引导与置灰的画像按钮', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _harness(
        StyleSampleDialog(
          initialText: '',
          onSave: (text) async => false,
          // 画像卡片要两个回调齐备才渲染按钮，空样文照样得给出置灰态。
          onGenerateProfile: (sample) async => throw StateError('空样文不该发请求'),
          onAdoptProfile: (profile) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('贴上你自己的正文'), findsOneWidget);
    expect(find.text('平均句长'), findsNothing);
    final generate = tester
        .widgetList<RevericButton>(find.byType(RevericButton))
        .where((button) => button.label == '生成 AI 深度画像')
        .single;
    expect(generate.onPressed, isNull);
  });

  test('段偏移按 trim 后非空的段落计数，并落在段首实义字符上', () {
    const body = '第一段正文。\n\n   第二段正文。\n \n第三段正文。';
    final first = styleParagraphOffset(body, 1);
    final second = styleParagraphOffset(body, 2);
    final third = styleParagraphOffset(body, 3);
    expect(first, 0);
    expect(second, isNotNull);
    expect(third, isNotNull);
    // 夹在段首的空格/换行不占偏移，指回来的直接是正文本身。
    expect(body.substring(second!, second + 6), '第二段正文。');
    expect(body.substring(third!, third + 6), '第三段正文。');
    // 空行切出的纯空白段不计数：第 4 段并不存在。
    expect(styleParagraphOffset(body, 4), isNull);
  });

  test('段号越界、空白正文与全篇性结论都不给偏移', () {
    const body = '只有一段。';
    expect(styleParagraphOffset(body, 0), isNull);
    expect(styleParagraphOffset(body, -1), isNull);
    expect(styleParagraphOffset(body, 2), isNull);
    expect(styleParagraphOffset('', 1), isNull);
    expect(styleParagraphOffset('\n\n   \n', 1), isNull);
    // 结尾的空行不产生额外段落。
    const trailing = '段落一。\n段落二。\n\n\n';
    expect(styleParagraphOffset(trailing, 2), isNotNull);
    expect(styleParagraphOffset(trailing, 3), isNull);
  });

  test('偏移换算与 runStyleCheck 数到的第 N 段完全对齐', () {
    const body =
        '他推开门，屋里很暗，桌角那盏灯还亮着。\n\n'
        '   仿佛过了一个世纪那么久，他站在门口，嘴角勾起一抹几不可察的弧度，'
        '而屋子里的空气忽然就凝固了，谁也没有说话，只有那盏灯在轻轻晃着，'
        '把两个人的影子拉得很长很长。\n'
        '桌上的茶已经凉透，杯壁上一层水雾。 \n'
        '他终于开口，说出的句子拖得很长，长到像是要把整间屋子都填满，'
        '连窗外那条巷子里的狗都懒得再叫一声。';
    final profile = analyzeStyleSample(_sample);
    final result = runStyleCheck(profile: profile, chapterText: body);
    final paragraphs = body
        .split(RegExp(r'\n+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    final locatable = result.findings
        .where((item) => item.paragraphIndex >= 1)
        .toList();
    expect(locatable, isNotEmpty);
    for (final finding in locatable) {
      final offset = styleParagraphOffset(body, finding.paragraphIndex);
      expect(offset, isNotNull, reason: '段落号 ${finding.paragraphIndex}');
      final target = paragraphs[finding.paragraphIndex - 1];
      // 偏移指回来的那段文本，必须正是体检时数到的第 N 段。
      expect(body.substring(offset!, offset + target.length), target);
    }
  });
}
