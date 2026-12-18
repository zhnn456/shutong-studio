// 职责: 验证侧边栏 rail 导航表只在创作组按作品类型分叉，其余四组两种类型完全一致。
// 关联文件:
//   lib/desktop/widgets/sidebar/rail.dart
//   lib/shared/models/content_kind.dart
//   lib/shared/localization/locale_keys.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/widgets/sidebar/sidebar.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/content_kind.dart';

void main() {
  test('canvas and standalone screenplay beats have no navigation entry', () {
    for (final kind in [contentKindNovel, contentKindScreenplay]) {
      final labels = railGroupLabelKeysFor(kind).expand((group) => group);
      expect(labels, isNot(contains(LocaleKeys.workspaceCanvas)));
      expect(labels, isNot(contains(LocaleKeys.screenplayBeats)));
    }
  });

  // 顺序按写作先后：首页 / 世界观与设定 / 创作 / 工具 / AI / 灵感。
  const writingGroupIndex = 2;

  test('概览单列在最上面，排在所有分组之前', () {
    for (final kind in [contentKindNovel, contentKindScreenplay]) {
      final groups = railGroupLabelKeysFor(kind);
      expect(groups.first, <String>[LocaleKeys.workspaceOverview]);
    }
  });

  test('novel keeps the chapter-based writing group', () {
    final groups = railGroupLabelKeysFor(contentKindNovel);

    expect(groups[writingGroupIndex], <String>[
      LocaleKeys.workspaceSidebarMasterOutline,
      LocaleKeys.workspaceChapters,
      LocaleKeys.workspaceCharacters,
      LocaleKeys.workspaceSidebarForeshadowing,
      LocaleKeys.workspaceSidebarAssets,
    ]);
  });

  test('总纲入口排在章节之上', () {
    // 「总纲」直达全局大纲视图（rail 上唯一挂 outlines section 的入口）。
    // 旧的「大纲」单条入口不进 rail：单条编辑仍从章节面板/全局视图进入。
    final groups = railGroupLabelKeysFor(contentKindNovel);
    expect(groups[writingGroupIndex].first, LocaleKeys.workspaceSidebarMasterOutline);
    final labels = groups.expand((group) => group);
    expect(labels, isNot(contains(LocaleKeys.workspaceSidebarOutline)));
  });

  test('screenplay splits production into storyboard and canvas entries', () {
    final groups = railGroupLabelKeysFor(contentKindScreenplay);

    expect(groups[writingGroupIndex], <String>[
      LocaleKeys.screenplayScript,
      LocaleKeys.screenplayOutline,
      LocaleKeys.workspaceCharacters,
      LocaleKeys.workspaceSidebarForeshadowing,
      LocaleKeys.screenplayScenes,
      LocaleKeys.storyboardBoard,
      LocaleKeys.productionCanvas,
      LocaleKeys.workspaceSidebarAssets,
    ]);
  });

  test('every other group is identical across content kinds', () {
    final novel = railGroupLabelKeysFor(contentKindNovel);
    final screenplay = railGroupLabelKeysFor(contentKindScreenplay);

    expect(screenplay.length, novel.length);
    for (var i = 0; i < novel.length; i += 1) {
      if (i == writingGroupIndex) continue;
      expect(screenplay[i], novel[i], reason: 'group $i must be shared');
    }
  });

  test('unknown content kinds fall back to the novel table', () {
    expect(
      railGroupLabelKeysFor('something_else'),
      railGroupLabelKeysFor(contentKindNovel),
    );
  });
}
