// 职责: 验证写章简报（buildChapterBriefing）注入 V2 文风段的分档行为与预算约束。
// 关联文件:
//   lib/shared/services/chapter_briefing_context.dart
//   lib/shared/services/novel_style.dart
//   lib/shared/services/novel_style_ai_profile.dart（已采纳画像的注入）
//   lib/shared/services/novel_style_analyzer.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/services/chapter_briefing_context.dart';
import 'package:reveric/shared/services/novel_style_ai_profile.dart';

DateTime _day(int offset) => DateTime(2026, 1, 1).add(Duration(days: offset));

Novel _novel() => Novel(
  id: 'n1',
  title: '测试书',
  authorName: '作者',
  description: '一段作品简介。',
  status: 'ongoing',
  type: 'novel',
  contentKind: 'novel',
  wordCount: 0,
  draft: false,
  category: '',
  tags: const <String>[],
  createdAt: _day(0),
  updatedAt: _day(0),
  deletedAt: _day(0),
);

Chapter _chapter({required String content}) => Chapter(
  id: 'c1',
  type: nodeTypeChapter,
  siblingOrder: 1,
  title: '第一章',
  outline: '本章目的：开场。',
  content: content,
  createdAt: _day(0),
  updatedAt: _day(0),
  deletedAt: _day(0),
);

String buildBriefingWithStyle({required String styleSample}) {
  return buildChapterBriefing(
    novel: _novel(),
    chapter: _chapter(content: '正文开头。'),
    chapters: [_chapter(content: styleSample)],
    characters: const [],
    lore: const [],
    foreshadowings: const [],
    styleSample: styleSample,
  );
}

/// 330 字 ≥ 300，够本机统计的「可用」档。
final String usableSample = '他推门进来。屋里很暗。' * 30;

void main() {
  // 每句 11 字，重复 n 句即约 11n 字符（统计口径去空白）。
  final tooShortSample = '他推门进来。屋里很暗。' * 10; // 110 字 < 300

  test('样文 ≥300 字时简报含「## 文风」注入段与「样文片段」', () {
    final briefing = buildBriefingWithStyle(styleSample: usableSample);
    expect(briefing, contains('## 文风'));
    expect(briefing, contains('样文片段'));
  });

  test('样文 <300 字时简报不含文风段', () {
    final briefing = buildBriefingWithStyle(styleSample: tooShortSample);
    expect(briefing, isNot(contains('## 文风')));
    expect(briefing, isNot(contains('样文片段')));
  });

  test('无样文时简报不含文风段', () {
    final briefing = buildBriefingWithStyle(styleSample: '');
    expect(briefing, isNot(contains('## 文风')));
  });

  test('8000 字长样文下简报总长仍不超 chapterBriefingMaxCharacters', () {
    final longSample = '他推门进来。屋里很暗。' * 800; // 8800 字，超输入上限口径也够长
    final briefing = buildBriefingWithStyle(styleSample: longSample);
    expect(briefing.runes.length, lessThanOrEqualTo(chapterBriefingMaxCharacters));
  });

  // ── 已采纳的 AI 深度画像（P3）────────────────────────────────────────
  test('有画像时注入「补充画像」行，避用清单标注来自深度画像', () {
    final briefing = _briefingWithProfile(profile: _profile());
    expect(briefing, contains('补充画像'));
    expect(briefing, contains('整体偏冷，句末以动作收束，不做心理总结。'));
    // 画像给的避用词并进本地清单，合并后的说明句会点明来源。
    expect(briefing, contains('深度画像'));
  });

  test('没画像时既无补充画像行，也不提深度画像', () {
    final briefing = _briefingWithProfile();
    expect(briefing, contains('## 文风'));
    expect(briefing, isNot(contains('补充画像')));
    expect(briefing, isNot(contains('深度画像')));
  });

  test('画像只有补充说明、没给避用词时，避用清单不谎称来自画像', () {
    final briefing = _briefingWithProfile(
      profile: const StyleAiProfile(
        dims: <String, String>{'tone': '阴郁克制'},
        extraBans: <String>[],
        supplement: '叙述节奏偏快。',
      ),
    );
    expect(briefing, contains('补充画像'));
    expect(briefing, isNot(contains('深度画像')));
  });
}

Chapter _selfChapter() => _chapter(content: '正文开头。');

StyleAiProfile _profile() => const StyleAiProfile(
  dims: <String, String>{'tone': '阴郁克制', 'perspective': '第三人称限知'},
  extraBans: <String>['这一瞬间', '心头一震'],
  supplement: '整体偏冷，句末以动作收束，不做心理总结。',
);

/// 带上（或不带）已采纳的 AI 深度画像跑一次写本章简报。
String _briefingWithProfile({StyleAiProfile? profile}) {
  return buildChapterBriefing(
    novel: _novel(),
    chapter: _selfChapter(),
    chapters: [_chapter(content: usableSample)],
    characters: const [],
    lore: const [],
    foreshadowings: const [],
    styleSample: usableSample,
    styleProfile: profile,
  );
}
