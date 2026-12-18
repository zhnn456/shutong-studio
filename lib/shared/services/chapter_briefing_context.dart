// 职责: 写章前的「本章上下文白名单」——按固定预算（12k 字符）从设定库挑出这一章真正要用的内容。
// 关联文件:
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（「写本章」时构建并随消息发送）
//   lib/desktop/pages/novel_editor.dart（把引用塞进 handoff 草稿）
//   lib/shared/services/ai/chat_prompt_builder.dart（引用按 file 类型内联进模型输入）
//   lib/shared/models/novel_workspace.dart（AiContextReference）
//   assets/bundled_skills/chapter-write-pipeline/SKILL.md（第 2 步「只喂本章所需的上下文」）
//
// 为什么要有这个文件：
//   之前写章时模型只能自己调工具去读设定，读不读、读多少全凭自觉；一旦没读，
//   角色、伏笔、世界观就全部退化成模型的自由发挥——复验里"两个人物凭空改名、
//   设定四表全空"就是这么来的。这里把"该给什么"变成确定性的代码：
//   预算固定、优先级固定、超了就按优先级裁，模型不需要也不允许自己再猜。
//
// 遵循的 Rules:
//   .agents/rules/i18n.md（对外文案走 LocaleKeys；本文件的正文是给模型吃的资料，不翻译）
import 'dart:math' as math;

import '../database/app_database.dart';
import '../database/novel_content_database.dart';
import '../models/novel_workspace.dart';
import '../models/outline_draft.dart';
import 'ai_exclusion.dart';
import 'novel_goal.dart';
import 'novel_style.dart';
import 'novel_style_ai_profile.dart';

/// 写章上下文的硬预算（按字符数计，中文 1 字 = 1 字符）。
const int chapterBriefingMaxCharacters = 12000;

/// 各段预算上限，加起来略大于总预算，最后再按优先级整体裁。
const int _outlineBudget = 2400;
const int _previousTailBudget = 1600;
const int _descriptionBudget = 400;
const int _characterItemCap = 700;
const int _loreItemCap = 500;
const int _foreshadowItemCap = 260;
const int _materialItemCap = 420;

/// 总纲摘录的预算：够放四篇总纲的开头 + 本章相关段落，又不挤占角色与伏笔。
const int _outlineExcerptBudget = 1800;
const int _outlineHeadChars = 400;

/// 图鉴条目的条数与单条字数上限：四类全塞会挤掉角色和伏笔。
const int _compendiumMaxItems = 10;
const int _compendiumItemCap = 180;

/// 「写本章」时构造一条可随消息发送的上下文引用。
///
/// 用 [AiContextReferenceKind.file] 而不是 workspace：file 类型的内容会被
/// [AiPromptService] 直接内联进模型输入，不需要模型再发起读工具；
/// 预算已经在构建时裁好，模型拿到的是"刚好这一章够用"的设定切片。
AiContextReference buildChapterBriefingReference({
  required Novel novel,
  required Chapter chapter,
  required List<Chapter> chapters,
  required List<CharacterProfile> characters,
  required List<Document> lore,
  required List<Foreshadowing> foreshadowings,
  required String label,
  List<Document> materials = const <Document>[],
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  List<Item> compendium = const <Item>[],
  NovelGoal? goal,
  String? styleSample,
  StyleAiProfile? styleProfile,
  String? beatContext,
  String? worldManualDigest,
}) {
  return AiContextReference.file(
    itemId: 'chapter_briefing_${chapter.id}',
    label: label,
    content: buildChapterBriefing(
      novel: novel,
      chapter: chapter,
      chapters: chapters,
      characters: characters,
      lore: lore,
      foreshadowings: foreshadowings,
      materials: materials,
      outlines: outlines,
      compendium: compendium,
      goal: goal,
      styleSample: styleSample,
      styleProfile: styleProfile,
      beatContext: beatContext,
      worldManualDigest: worldManualDigest,
    ),
  );
}

/// 把作者定稿的总纲摘成一小段，喂给写章 / 排章。
///
/// 为什么必须有它：总纲里写着这本书几卷几章、每卷走哪个案件、反派在第几章
/// 推进到哪一步，可写章时模型一直看不到这篇文档——于是章节与总纲各写各的，
/// 章数对不上、反派提前露出、案件顺序乱序，全是因为这段缺失。
///
/// 取法（两步，都在预算内）：
///   1. 每篇总纲的**开头**永远带上（全书主线、卷章划分都在开头）；
///   2. 若给了 [chapterNum]，再把总纲里**点名到这一章**的行捞出来
///      （支持 `12-15`、`12至15`、`第 26 章`、`21-22/23/26` 这类写法）。
String buildOutlineExcerptForChapter(
  List<OutlineDraft> outlines, {
  required int? chapterNum,
  int budget = _outlineExcerptBudget,
  int headChars = _outlineHeadChars,
}) {
  final docs = outlines
      .where((doc) => doc.content.trim().isNotEmpty)
      .toList();
  if (docs.isEmpty) return '';

  final buffer = StringBuffer()
    ..writeln('## 本书总纲（作者定稿，本章必须与之对齐，不得另立结构或提前/延后关键节点）');

  var remaining = budget;
  for (final doc in docs) {
    if (remaining <= 160) break;
    final title = doc.title.trim().isEmpty ? '未命名总纲' : doc.title.trim();
    final head = _clip(doc.content.trim(), math.min(headChars, remaining));
    buffer.writeln('- $title：$head');
    remaining -= head.length;
  }

  if (chapterNum != null && remaining > 160) {
    final hits = <String>[];
    for (final doc in docs) {
      for (final line in doc.content.split(RegExp(r'\r\n|\r|\n'))) {
        final text = line.trim();
        if (text.isEmpty || text.length < 2) continue;
        if (hits.contains(text)) continue;
        if (!_lineMentionsChapter(text, chapterNum)) continue;
        hits.add(text);
        if (hits.length >= 12) break;
      }
      if (hits.length >= 12) break;
    }
    if (hits.isNotEmpty) {
      buffer.writeln('- 总纲里点到第 $chapterNum 章的段落（本章必须照此推进）：');
      for (final hit in hits) {
        if (remaining <= 0) break;
        final clipped = _clip(hit, 200);
        buffer.writeln('  · $clipped');
        remaining -= clipped.length;
      }
    }
  }

  return buffer.toString().trimRight();
}

/// 这一行总纲是否点名了 [chapterNum]。
///
/// 只看数字不够（"单章 3000 字"里的 3000 会被误判），所以先认区间写法，
/// 再认单章号；两种都是"整行里出现该章号"才算命中。
bool _lineMentionsChapter(String line, int chapterNum) {
  if (!RegExp(r'\d').hasMatch(line)) return false;

  for (final match in RegExp(r'(\d+)\s*[-–—~～至到]\s*(\d+)').allMatches(line)) {
    final a = int.tryParse(match.group(1) ?? '');
    final b = int.tryParse(match.group(2) ?? '');
    if (a == null || b == null) continue;
    final lo = math.min(a, b);
    final hi = math.max(a, b);
    // 前后各留 2 章的余量：总纲常写"26-28 章"而实际铺到 30 章，
    // 只要挨得近就算相关，宁可多给一句，也不让模型接不上。
    if (chapterNum >= lo - 2 && chapterNum <= hi + 2) return true;
  }

  for (final match in RegExp(r'\d+').allMatches(line)) {
    if (int.tryParse(match.group(0) ?? '') == chapterNum) return true;
  }
  return false;
}

/// 把本章所属节拍写成一段可喂给模型的话：这段情节要到哪、要推什么。
///
/// 为什么要单独一段：章纲只讲"这一章"，节拍讲"这几章合起来要完成的动作"。
/// 没有它，模型写到节拍中段就会忘记这一段的终点，章节与大纲继续各写各的。
String? beatContextSection({
  required String beatTitle,
  required int beatChapterCount,
  required int indexInBeat,
  String? beatContent,
}) {
  final title = beatTitle.trim();
  final body = (beatContent ?? '').trim();
  if (title.isEmpty && body.isEmpty) return null;
  final buffer = StringBuffer();
  final position = beatChapterCount > 1
      ? '（这一段共 $beatChapterCount 章，本章是第 $indexInBeat 章）'
      : '';
  buffer.writeln('## 本章所属大纲节拍');
  buffer.writeln(
    '节拍：${title.isEmpty ? '（未命名）' : title}$position',
  );
  if (body.isNotEmpty) {
    buffer
      ..writeln('这一段要完成的事：')
      ..writeln(_clip(body, _outlineBudget ~/ 2));
  }
  buffer.writeln();
  return buffer.toString();
}

/// 「按目标排章」时构造的上下文：整本书的规划视角，而不是某一章的切片。
///
/// 与写章上下文分开的原因：写章要"收窄到这章够用的设定"，排章正好相反，
/// 要给的是全书盘点——目标、已有章节与章纲、角色、世界观、未收伏笔，
/// 让模型知道自己接在第几章、后面还有多少空间，而不是凭空再开一条线。
AiContextReference buildPlanChaptersBriefingReference({
  required Novel novel,
  required List<Chapter> chapters,
  required List<CharacterProfile> characters,
  required List<Document> lore,
  required List<Foreshadowing> foreshadowings,
  required String label,
  List<Document> materials = const <Document>[],
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  List<Item> compendium = const <Item>[],
  NovelGoal? goal,
  String? styleSample,
  StyleAiProfile? styleProfile,
}) {
  final buffer = StringBuffer()
    ..writeln('以下是本书的规划盘点（排章必须基于它，不要另起设定）。')
    ..writeln();

  final goalLine = novelGoalPromptLine(goal);
  if (goalLine.isNotEmpty) {
    buffer
      ..writeln(goalLine)
      ..writeln();
  }

  // P1 起注入 V2：本地统计约束 + 样文片段；P3 画像摘要就绪后从 readNovelStyleProfile 取值传入。
  final styleSection = novelStylePromptSectionV2(
    styleSample,
    aiProfileSummary: styleProfile?.supplement,
    aiProfileBans: (styleProfile?.extraBans.isEmpty ?? true)
        ? null
        : styleProfile?.extraBans,
  );
  if (styleSection.isNotEmpty) {
    buffer
      ..writeln(styleSection)
      ..writeln();
  }

  final description = novel.description.trim();
  if (description.isNotEmpty) {
    buffer
      ..writeln('## 作品简介')
      ..writeln(_clip(description, _descriptionBudget))
      ..writeln();
  }

  // 全书总纲：排章的第一依据。作者已经在总纲里定好了几卷、多少章、案件顺序，
  // 排章只能往里填，不能另起一套结构。
  final outlineExcerpt = buildOutlineExcerptForChapter(
    outlines,
    chapterNum: null,
    budget: 2600,
    headChars: 900,
  );
  if (outlineExcerpt.isNotEmpty) {
    buffer
      ..writeln(outlineExcerpt)
      ..writeln('（排章必须严格沿用上面总纲的卷名、章号区与案件顺序。）')
      ..writeln();
  }

  // 图鉴索引：排章时要知道这本书有哪些门派、功法、灵兽可以调用，
  // 否则新排的章会凭空造体系，与作者定好的世界观打架。
  if (compendium.isNotEmpty) {
    final byType = <String, List<Item>>{};
    for (final item in compendium) {
      final title = item.title.trim();
      if (title.isEmpty) continue;
      byType.putIfAbsent(item.type, () => <Item>[]).add(item);
    }
    if (byType.isNotEmpty) {
      buffer.writeln('## 图鉴（排章可调用的门派/灵兽/物品/功法，名字不要改）');
      for (final entry in byType.entries) {
        final names = entry.value
            .map((item) => item.title.trim())
            .take(12)
            .join('、');
        buffer.writeln('- ${entry.key}：$names');
      }
      buffer.writeln();
    }
  }

  final bodies = chapters.where((chapter) => !chapter.isVolume).toList()
    ..sort((a, b) => a.siblingOrder.compareTo(b.siblingOrder));
  if (bodies.isNotEmpty) {
    buffer.writeln('## 已有章节（按顺序，含章纲开头，便于接着写而不是重写）');
    for (var i = 0; i < bodies.length; i++) {
      final chapter = bodies[i];
      final outline = chapter.outline.trim();
      buffer.writeln(
        '${i + 1}. ${chapter.title}'
        '${outline.isEmpty ? '（无章纲）' : '：${_clip(outline, 160)}'}',
      );
      if (buffer.length > 4000) {
        buffer.writeln('…（后续章节从略）');
        break;
      }
    }
    buffer.writeln();
  }

  if (characters.isNotEmpty) {
    final visible = characters
        .where((profile) => !isExcludedFromAi(profile.tags))
        .toList();
    if (visible.isNotEmpty) {
      buffer.writeln('## 主要角色');
      for (final profile in visible.take(12)) {
        final name = profile.name.trim();
        if (name.isEmpty) continue;
        final identity = profile.identity.trim();
        buffer.writeln(
          '- $name${identity.isEmpty ? '' : '（${_clip(identity, 30)}）'}'
          '${profile.currentState.trim().isEmpty ? '' : '：${_clip(profile.currentState, 120)}'}',
        );
      }
      buffer.writeln();
    }
  }

  if (lore.isNotEmpty) {
    buffer.writeln('## 世界观要点');
    for (final entry in lore.take(12)) {
      buffer.writeln('- ${entry.title}：${_clip(entry.content, 120)}');
    }
    buffer.writeln();
  }

  final materialTitles = materials
      .where((entry) => !entry.isFolder)
      .where((entry) => !isExcludedFromAi(entry.tags.split(',')))
      .map((entry) => entry.title.trim())
      .where((title) => title.isNotEmpty)
      .toList();
  if (materialTitles.isNotEmpty) {
    buffer
      ..writeln('## 素材库（排章时可把适合作为场景由头的素材点名进章纲）')
      ..writeln(materialTitles.take(20).join('、'))
      ..writeln();
  }

  final open = _openForeshadowings(foreshadowings);
  if (open.isNotEmpty) {
    buffer.writeln('## 未回收伏笔（排章时要在后续章节给回收窗口）');
    for (final item in open.take(12)) {
      buffer.writeln('- ${item.title}');
    }
    buffer.writeln();
  }

  return AiContextReference.file(
    itemId: 'plan_chapters_${novel.id}',
    label: label,
    content: _fitBudget(buffer.toString()),
  );
}

/// 「沉淀本章」时构造引用：把本章正文原文交给模型，回填必须基于真实文本。
AiContextReference buildChapterSettleReference({
  required Chapter chapter,
  required String label,
}) {
  final body = _clip(chapter.content.trim(), chapterBriefingMaxCharacters - 600);
  final content = StringBuffer()
    ..writeln('以下是本章正文原文（沉淀必须基于它，不要凭印象补写）。')
    ..writeln()
    ..writeln(body);
  return AiContextReference.file(
    itemId: 'chapter_settle_${chapter.id}',
    label: label,
    content: content.toString(),
  );
}

/// 组装本章上下文正文。段落按优先级排列，最后统一裁到 [chapterBriefingMaxCharacters]。
String buildChapterBriefing({
  required Novel novel,
  required Chapter chapter,
  required List<Chapter> chapters,
  required List<CharacterProfile> characters,
  required List<Document> lore,
  required List<Foreshadowing> foreshadowings,
  List<Document> materials = const <Document>[],
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  List<Item> compendium = const <Item>[],
  NovelGoal? goal,
  String? styleSample,
  StyleAiProfile? styleProfile,
  String? beatContext,
  String? worldManualDigest,
}) {
  final buffer = StringBuffer()
    ..writeln('以下是本次写章可用的全部设定（由软件按本章需要挑选，未列出的内容不要自行编造）。')
    ..writeln();

  final goalLine = novelGoalPromptLine(goal);
  if (goalLine.isNotEmpty) {
    buffer
      ..writeln(goalLine)
      ..writeln();
  }

  final styleSection = novelStylePromptSectionV2(
    styleSample,
    aiProfileSummary: styleProfile?.supplement,
    aiProfileBans: (styleProfile?.extraBans.isEmpty ?? true)
        ? null
        : styleProfile?.extraBans,
  );
  if (styleSection.isNotEmpty) {
    buffer
      ..writeln(styleSection)
      ..writeln();
  }

  // ── 本章所属大纲节拍（这几章合起来要走到哪）────────────────
  final beat = (beatContext ?? '').trim();
  if (beat.isNotEmpty) {
    buffer
      ..writeln(beat)
      ..writeln();
  }

  // ── 全书总纲：作者定稿的主线/案件/反派出行表，与本篇节拍并列 ────
  final outlineExcerpt = buildOutlineExcerptForChapter(
    outlines,
    chapterNum: chapter.chapterNum,
  );
  if (outlineExcerpt.isNotEmpty) {
    buffer
      ..writeln(outlineExcerpt)
      ..writeln();
  }

  // ── 本章章纲 / 简报 ───────────────────────────────────────
  final outline = chapter.outline.trim();
  final brief = chapter.brief.trim();
  if (outline.isNotEmpty || brief.isNotEmpty) {
    buffer.writeln('## 本章要写的内容');
    if (outline.isNotEmpty) {
      buffer
        ..writeln('章纲：')
        ..writeln(_clip(outline, _outlineBudget))
        ..writeln();
    }
    if (brief.isNotEmpty) {
      buffer
        ..writeln('写前简报：')
        ..writeln(_clip(brief, 800))
        ..writeln();
    }
  }

  // ── 优先级 2：上一章结尾（承接语气与未收的钩子）────────────
  final previous = _previousBodyChapter(chapter, chapters);
  final previousTail = previous?.content.trim() ?? '';
  if (previousTail.isNotEmpty) {
    buffer
      ..writeln('## 上一章结尾（只用于承接，不要重复）')
      ..writeln(_tail(previousTail, _previousTailBudget))
      ..writeln();
  }

  // ── 优先级 3：作品简介 ─────────────────────────────────────
  final description = novel.description.trim();
  if (description.isNotEmpty) {
    buffer
      ..writeln('## 作品简介')
      ..writeln(_clip(description, _descriptionBudget))
      ..writeln();
  }

  // ── 优先级 4：本章相关角色（章纲里出现的优先）──────────────
  final matched = _charactersForChapter(outline, characters);
  if (matched.isNotEmpty) {
    buffer.writeln('## 本章相关角色档案（不得改名、不得改身份）');
    for (final profile in matched) {
      buffer
        ..writeln('### ${profile.name}${profile.identity.trim().isEmpty ? '' : '（${_clip(profile.identity, 40)}）'}')
        ..writeln(_characterBlock(profile, chapterNum: chapter.chapterNum))
        ..writeln();
    }
  }

  // ── 优先级 5：世界观规则 ────────────────────────────────────
  final loreEntries = _loreForChapter(outline, lore);
  if (loreEntries.isNotEmpty) {
    buffer.writeln('## 世界观设定（与正文冲突时以此为准）');
    for (final entry in loreEntries) {
      buffer.writeln('- ${entry.title}：${_clip(entry.content, _loreItemCap)}');
    }
    buffer.writeln();
  }

  // ── 结构化世界观手册要点（作者手填的硬设定，优先于散装文档）──
  final manual = (worldManualDigest ?? '').trim();
  if (manual.isNotEmpty) {
    buffer
      ..writeln('## 世界观手册要点（作者手填，冲突时以此为准）')
      ..writeln(_clip(manual, _loreItemCap * 3))
      ..writeln();
  }

  // ── 图鉴（门派 / 灵兽 / 物品 / 功法）：作者已定的实体设定 ──────
  final compendiumEntries = compendiumForChapter(outline, compendium);
  if (compendiumEntries.isNotEmpty) {
    buffer.writeln('## 图鉴设定（门派、灵兽、物品、功法，名称与效力不得改写）');
    for (final entry in compendiumEntries) {
      buffer.writeln(
        '- 【${entry.type}】${entry.title}：'
        '${_clip(entry.content, _compendiumItemCap)}',
      );
    }
    buffer.writeln();
  }

  // ── 优先级 5.5：素材卡片（作者攒下的桥段、器物、风物细节）────
  // 素材此前只存在于素材页，模型从来看不见，攒了等于没攒。
  final materialEntries = _materialsForChapter(outline, materials);
  if (materialEntries.isNotEmpty) {
    buffer.writeln('## 素材卡片（可化用进场景，不要照抄原句）');
    for (final entry in materialEntries) {
      buffer.writeln(
        '- ${entry.title}：${_clip(entry.content, _materialItemCap)}',
      );
    }
    buffer.writeln();
  }

  // ── 优先级 6：未收伏笔 ────────────────────────────────────
  final open = _openForeshadowings(foreshadowings);
  if (open.isNotEmpty) {
    buffer.writeln('## 未回收伏笔（该埋则埋，该收则收，别凭空新增）');
    for (final item in open) {
      final setup = item.setup.trim();
      final payoff = item.payoff.trim();
      buffer.writeln(
        '- ${item.title}'
        '${setup.isEmpty ? '' : '（埋设：${_clip(setup, _foreshadowItemCap)}）'}'
        '${payoff.isEmpty ? '' : '（回收：${_clip(payoff, _foreshadowItemCap)}）'}',
      );
    }
    buffer.writeln();
  }

  return _fitBudget(buffer.toString());
}

/// 本章之前、最近一个有正文的普通章节（跳过卷）。
Chapter? _previousBodyChapter(Chapter target, List<Chapter> chapters) {
  final bodies = chapters
      .where((item) => !item.isVolume && item.id != target.id)
      .toList()
    ..sort((a, b) => a.siblingOrder.compareTo(b.siblingOrder));
  Chapter? fallback;
  for (final item in bodies) {
    if (item.content.trim().isEmpty) continue;
    if (item.siblingOrder < target.siblingOrder) return item;
    fallback ??= item;
  }
  return fallback;
}

/// 章纲里点名过的角色先上，不足再按角色档案顺序补足（最多 6 个）。
///
/// 标了「不进AI」的角色一律不进来：作者的私房设定不该被模型带进正文。
List<CharacterProfile> _charactersForChapter(
  String outline,
  List<CharacterProfile> characters,
) {
  final pool = characters
      .where((profile) => !isExcludedFromAi(profile.tags))
      .toList();
  if (pool.isEmpty) return const [];
  final matched = <CharacterProfile>[];
  for (final profile in pool) {
    final name = profile.name.trim();
    if (name.isEmpty) continue;
    if (outline.contains(name)) matched.add(profile);
  }
  for (final profile in pool) {
    if (matched.length >= 6) break;
    if (!matched.contains(profile)) matched.add(profile);
  }
  return matched.take(6).toList();
}

/// 从「按章行进」里挑出这一章该看到的那几步。
///
/// 规则：解析每行第一个出现的章号；只保留 `章号 <= 当前章 + 2` 的节点
/// （已经发生和马上要发生的），按章号升序，最多 [max] 条。
/// 一行章号都解析不出来时（作者手写的自由文本），整段截断返回，不丢信息。
String selectArcPointsForChapter(
  String arcPoints, {
  required int? chapterNum,
  int max = 4,
}) {
  final text = arcPoints.trim();
  if (text.isEmpty) return '';
  final lines = text
      .split(RegExp(r'\r\n|\r|\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (chapterNum == null) return _clip(text, _characterItemCap);

  final numbered = <({int num, String line})>[];
  for (final line in lines) {
    final match = RegExp(r'\d+').firstMatch(line);
    final num = match == null ? null : int.tryParse(match.group(0) ?? '');
    if (num == null) continue;
    numbered.add((num: num, line: line));
  }
  if (numbered.isEmpty) return _clip(text, _characterItemCap);

  final reachable = numbered
      .where((entry) => entry.num <= chapterNum + 2)
      .toList()
    ..sort((a, b) => a.num.compareTo(b.num));
  if (reachable.isEmpty) {
    // 全都在后面：给最近的一步，让模型知道这人还没到时候，别提前放出来。
    numbered.sort((a, b) => a.num.compareTo(b.num));
    return '（尚未登场，预计 ${numbered.first.num} 章）${numbered.first.line}';
  }
  return reachable
      .skip(reachable.length > max ? reachable.length - max : 0)
      .map((entry) => entry.line)
      .join('\n');
}

String _characterBlock(CharacterProfile profile, {int? chapterNum}) {
  final parts = <String>[];
  void add(String label, String value) {
    final text = value.trim();
    if (text.isNotEmpty) parts.add('$label：${_clip(text, _characterItemCap)}');
  }

  add('身份', profile.identity);
  add('年龄', profile.age);
  add('当前状态', profile.currentState);
  final arc = selectArcPointsForChapter(
    profile.arcPoints,
    chapterNum: chapterNum,
  );
  if (arc.isNotEmpty) {
    add('按章行进（写到哪算哪，别提前，也别跳过）', arc);
  }
  add('人物档案', profile.biography);
  return parts.join('\n');
}

/// 世界观条目按标题命中章纲优先，其次按顺序（最多 8 条）。
List<Document> _loreForChapter(String outline, List<Document> lore) {
  if (lore.isEmpty) return const [];
  final matched = <Document>[];
  for (final entry in lore) {
    if (entry.isFolder) continue;
    final title = entry.title.trim();
    if (title.isEmpty) continue;
    if (outline.contains(title)) matched.add(entry);
  }
  for (final entry in lore) {
    if (matched.length >= 8) break;
    if (entry.isFolder) continue;
    if (!matched.contains(entry)) matched.add(entry);
  }
  return matched.take(8).toList();
}

/// 素材卡片按标题命中章纲优先，其次按顺序（最多 6 条，跳过文件夹与标了「不进AI」的）。
List<Document> _materialsForChapter(String outline, List<Document> materials) {
  if (materials.isEmpty) return const [];
  final pool = materials
      .where((entry) => !entry.isFolder)
      .where((entry) => !isExcludedFromAi(entry.tags.split(',')))
      .toList();
  final matched = <Document>[];
  for (final entry in pool) {
    final title = entry.title.trim();
    if (title.isEmpty) continue;
    if (outline.contains(title)) matched.add(entry);
  }
  for (final entry in pool) {
    if (matched.length >= 6) break;
    if (!matched.contains(entry)) matched.add(entry);
  }
  return matched.take(6).toList();
}

/// 图鉴条目（门派 / 灵兽 / 物品 / 功法）按章纲命中优先，其次每类补两条。
///
/// 图鉴原本只给制图与人物用，写正文时模型完全看不见，于是书里出现了门派、
/// 功法、灵兽的段落全靠临时编——与作者在图鉴里定好的设定对不上。
List<Item> compendiumForChapter(String outline, List<Item> compendium) {
  if (compendium.isEmpty) return const [];
  final matched = <Item>[];
  for (final item in compendium) {
    final title = item.title.trim();
    if (title.isEmpty) continue;
    if (outline.contains(title)) matched.add(item);
  }
  // 每类最多再补两条「没被点名但属于本章世界观基座」的条目，避免图鉴一多就爆预算。
  final perType = <String, int>{};
  for (final item in compendium) {
    if (matched.length >= _compendiumMaxItems) break;
    if (matched.contains(item)) continue;
    final type = item.type;
    final used = perType[type] ?? 0;
    if (used >= 2) continue;
    perType[type] = used + 1;
    matched.add(item);
  }
  return matched.take(_compendiumMaxItems).toList();
}

List<Foreshadowing> _openForeshadowings(List<Foreshadowing> items) {  final open = items.where((item) {
    final status = item.status.trim().toLowerCase();
    return status.isEmpty || status != 'resolved';
  }).toList();
  return open.take(8).toList();
}

/// 总预算裁剪：超了就按段落优先级从后往前砍。
String _fitBudget(String text) {
  if (text.runes.length <= chapterBriefingMaxCharacters) return text;
  final sections = text.split('\n## ');
  final buffer = StringBuffer(sections.first.trimRight());
  var length = sections.first.runes.length;
  for (var i = 1; i < sections.length; i++) {
    final section = '\n## ${sections[i]}';
    final sectionLength = section.runes.length;
    if (length + sectionLength > chapterBriefingMaxCharacters) {
      final remaining = chapterBriefingMaxCharacters - length;
      if (remaining > 200) {
        buffer.write(_clip(section, remaining));
      }
      break;
    }
    buffer.write(section);
    length += sectionLength;
  }
  return buffer.toString();
}

String _clip(String text, int limit) {
  final normalized = text.replaceAll(RegExp(r'[ \t]+\n'), '\n').trim();
  final runes = normalized.runes.toList();
  if (runes.length <= limit) return normalized;
  final head = String.fromCharCodes(runes.take(limit - 1));
  return '$head…';
}

String _tail(String text, int limit) {
  final runes = text.runes.toList();
  if (runes.length <= limit) return text;
  final tail = String.fromCharCodes(runes.sublist(runes.length - limit + 1));
  return '…$tail';
}
