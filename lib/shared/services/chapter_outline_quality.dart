// 职责: 章纲的唯一口径 —— 一处判断「这章章纲算不算写好了」，闸门/批量/概览共用。
// 关联文件:
//   lib/shared/services/chapter_outline_fill.dart（批量补齐按 isOutlineReady 选题）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（写本章闸门、批量统计）
//   lib/desktop/widgets/workspace/novel_overview.dart（概览待办）
//   lib/shared/services/novel_content.dart（拆章骨架只写 synopsis，不写 outline）
// 遵循的 Rules:
//   .agents/rules/*（判定逻辑只有一份，禁止各页面自己写 outline.trim().isEmpty）

import '../database/novel_content_database.dart';

/// 低于这个字数一律视为「未成形」：老库里拆章留下的一句话摘要就是这一类。
const int chapterOutlineMinChars = 80;

/// 正文章章纲达标字数下限。
const int chapterOutlineReadyChars = 150;

/// 生成时的上限，超过说明模型开始写正文片段了。
const int chapterOutlineMaxChars = 260;

/// 番外/外传用简版口径：三项齐全、60 字起。
const int chapterOutlineExtraReadyChars = 60;

/// 正文章纲固定的六项项名，顺序与系统提示一致。
const List<String> chapterOutlineSectionNames = <String>[
  '本章目的',
  '出场人物',
  '冲突与阻力',
  '关键转折',
  '章末钩子',
  '信息不对称',
];

/// 番外简版三项。
const List<String> chapterOutlineExtraSectionNames = <String>[
  '本章目的',
  '冲突',
  '钩子',
];

/// 章纲状态，界面文案与闸门判断都按它走。
enum ChapterOutlineState {
  /// 完全没写。
  empty,

  /// 写了但太短（< [chapterOutlineMinChars]），基本是拆章留下的一句话。
  tooShort,

  /// 够长但六项不齐，读起来不像章纲。
  incomplete,

  /// 达标。
  ready,
}

/// 章纲的有效字数：去掉空白后的字符数（中文按字算，标点也计入）。
int chapterOutlineCharCount(String text) {
  var count = 0;
  for (final rune in text.runes) {
    if (rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D) continue;
    count += 1;
  }
  return count;
}

/// 章纲里命中的结构项数量。
int chapterOutlineSectionHits(String text, {bool isExtra = false}) {
  final names = isExtra
      ? chapterOutlineExtraSectionNames
      : chapterOutlineSectionNames;
  return names.where(text.contains).length;
}

/// 一段章纲文本是否达到 ready 口径（字数够 + 结构项齐）。
///
/// 给「章纲还没写进库」的场景用：批量生成的模型返回要先按这个判一次，
/// 不合格就别写库、按失败计，否则界面会报成功而这条章纲仍被判未达标。
bool outlineTextIsReady(String text, {bool isExtra = false}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  final chars = chapterOutlineCharCount(trimmed);
  if (chars < chapterOutlineMinChars || chars < readyCharsFor(isExtra)) {
    return false;
  }
  return chapterOutlineSectionHits(trimmed, isExtra: isExtra) >=
      requiredSectionHitsFor(isExtra);
}

/// 该类型章纲的达标字数下限。
int readyCharsFor(bool isExtra) =>
    isExtra ? chapterOutlineExtraReadyChars : chapterOutlineReadyChars;

/// 该类型章纲至少要命中的结构项数：正文六项里过五项，番外三项里过两项。
int requiredSectionHitsFor(bool isExtra) => isExtra ? 2 : 5;

/// 某一章的章纲状态。
///
/// 判定顺序：空 → 太短 → 项不齐 → 达标。字数与项数两条都过才算 ready，
/// 避免模型回一段长散文就被当成合格章纲。
ChapterOutlineState chapterOutlineStateOf(Chapter chapter) {
  final text = chapter.outline.trim();
  if (text.isEmpty) return ChapterOutlineState.empty;
  final chars = chapterOutlineCharCount(text);
  if (chars < chapterOutlineMinChars) return ChapterOutlineState.tooShort;
  final isExtra = chapter.isExtra;
  if (chars < readyCharsFor(isExtra) ||
      chapterOutlineSectionHits(text, isExtra: isExtra) <
          requiredSectionHitsFor(isExtra)) {
    return ChapterOutlineState.incomplete;
  }
  return ChapterOutlineState.ready;
}

/// 这章章纲是否可以直接开写正文。
bool isOutlineReady(Chapter chapter) =>
    chapterOutlineStateOf(chapter) == ChapterOutlineState.ready;

/// 这章章纲是否需要（重新）成形：没写、太短、或结构不齐。
bool needsOutlineFormation(Chapter chapter) =>
    !isOutlineReady(chapter) && chapter.isChapter;
