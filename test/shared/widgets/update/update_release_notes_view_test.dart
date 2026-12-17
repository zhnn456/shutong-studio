// 职责: 验证升级前更新说明优先展示结构化要点，并兼容旧清单的 Markdown 文本。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/update/models.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/update/update_release_notes_view.dart';

Widget _wrap(UpdateInfo info) {
  return MaterialApp(
    theme: RevericThemeData.reveric.toThemeData(),
    home: RevericTheme(
      data: RevericThemeData.reveric,
      child: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: UpdateReleaseNotesView(info: info),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('结构化要点逐条展示', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const UpdateInfo(
          version: '0.6.39',
          downloadUrl: 'https://example.com/setup.exe',
          title: '本次更新',
          highlights: ['新增画布素材管理', '修复升级提示'],
        ),
      ),
    );

    expect(find.text('新增画布素材管理'), findsOneWidget);
    expect(find.text('修复升级提示'), findsOneWidget);
  });

  testWidgets('旧版 Markdown 清单仍可解析', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const UpdateInfo(
          version: '0.6.39',
          downloadUrl: 'https://example.com/setup.exe',
          releaseNotes: '## 更新内容\n- 第一条说明\n- 第二条说明',
        ),
      ),
    );

    expect(find.text('第一条说明'), findsOneWidget);
    expect(find.text('第二条说明'), findsOneWidget);
    expect(find.text('## 更新内容'), findsNothing);
  });
}
