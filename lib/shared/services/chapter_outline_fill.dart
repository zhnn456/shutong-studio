// 职责: 批量补齐章纲 — 挑出没有章纲的章节，逐章直调 AI 生成六项结构章纲并只写回 outline 列。
// 关联文件:
//   lib/shared/services/chapter_briefing_context.dart（复用同一份写前简报，保证章纲与正文口径一致）
//   lib/shared/services/novel_content.dart（updateChapterOutlineOnly 单列写回）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（章节页「AI 补齐章纲」入口）
//   lib/shared/widgets/ai_batch_progress_dialog.dart（进度与取消）
//   test/shared/services/chapter_outline_fill_test.dart
// 遵循的 Rules:
//   .agents/rules/ai-calling.md（一次性结构化输出走 detached 调用，不建会话、不写文件）
//   .agents/rules/error-handling.md（批量任务收集失败项，不因单章失败中断整批）

import 'dart:async';

import '../agent/agent_tool_dispatcher.dart';
import '../database/app_database.dart';
import '../database/novel_content_database.dart';
import '../models/ai_chat_models.dart';
import '../models/outline_draft.dart';
import '../utils/json_repair.dart';
import 'ai/chat.dart';
import 'chapter_briefing_context.dart';
import 'chapter_outline_quality.dart';
import 'novel_content.dart';
import 'novel_goal.dart';
import 'novel_style_ai_profile.dart';

/// 章纲批量补齐的单章失败记录。
class ChapterOutlineFailure {
  const ChapterOutlineFailure({
    required this.chapterId,
    required this.title,
    required this.error,
  });

  final String chapterId;
  final String title;
  final String error;
}

/// 章纲批量补齐结果。
///
/// [aborted] 为真表示用户中途停止：已经写库的章节计入 [filled]，
/// [pending] 是还没来得及处理的章数（既不算成功也不算失败）。
class ChapterOutlineFillResult {
  const ChapterOutlineFillResult({
    required this.filled,
    required this.failed,
    required this.aborted,
    required this.pending,
  });

  final int filled;
  final List<ChapterOutlineFailure> failed;
  final bool aborted;
  final int pending;

  bool get allSucceeded => failed.isEmpty && !aborted;
}

/// 章纲六项的项名，顺序与系统提示一致。
///
/// 与 [chapterOutlineSectionNames] 同源：判定口径只有一份，别在这里另抄一套。
const List<String> chapterOutlineSections = chapterOutlineSectionNames;

/// 系统提示：章纲的写作规矩。
///
/// 与逐章「生成章纲」的 agent 入口保持同一套六项结构，差别只在这里不落文件、
/// 由代码直接写库，所以要求模型只回 JSON。
const String chapterOutlineFillSystemPrompt =
    '''你是一位资深网文书籍的结构编辑，负责为已经排好的章节写「章纲」。
用户会给出这本书的写前简报（作品简介、创作目标、文风约束、章节序列、人物档案、世界观设定、素材卡片、未收伏笔），以及本次要写的目标章节。

硬性要求：
1. 只能用简报里已经登记的人物、地点、规则与伏笔；不得新增未登记的设定，也不得改掉已有设定。
2. 必须衔接前后章：上一章结尾留下的状态要接住，本章结尾要为下一章留出可走的出路，不要把后一章的事提前做完。
3. 章纲固定六项，每项单独一行，项名与顺序不得改动，条目内用「·」分点：
   本章目的 / 出场人物 / 冲突与阻力 / 关键转折 / 章末钩子 / 信息不对称
4. 每项至少写一句完整的话，整篇不少于 150 字、不超过 260 字；宁可在同一项里多写一个分点，也不要把某一项写成空标题。
5. 本章目的只主打一个目标或一个悬念；出场人物要写清各自此刻的位置、情绪与掌握的信息。
6. 「信息不对称」必须写明：谁不知道什么、谁比谁知道得多、读者比角色多知道或少知道什么。
7. 如果用户给了「这一章现有的摘要/旧章纲」，以它为准扩写：保留它的事件骨架与原意，只补细节、补因果、补人物状态，不要换一个故事。
8. 只写纲，不要写成散文或正文片段，也不要输出标题以外的解释。

输出格式：只输出一个 JSON 对象，不要解释、不要代码围栏。
{"outline":"本章目的：…\\n出场人物：…\\n冲突与阻力：…\\n关键转折：…\\n章末钩子：…\\n信息不对称：…"}''';

/// 番外/外传的系统提示：三项简版（本章目的 / 冲突 / 钩子）。
///
/// 番外不是主线正文章，套"六项 150 字"会把一篇小传写成长篇预告；
/// 与 [chapterOutlineExtraSectionNames] 的判定口径（三项、60 字起）对齐。
const String chapterOutlineFillExtraSystemPrompt =
    '''你是一位资深网文书籍的结构编辑，负责为这本书的「番外 / 外传」写简版章纲。
用户会给出这本书的写前简报（作品简介、创作目标、文风约束、章节序列、人物档案、世界观设定、素材卡片、未收伏笔），以及本次要写的这个番外。

硬性要求：
1. 只能用简报里已经登记的人物、地点、规则与伏笔；不得新增未登记的设定，也不得改掉已有设定。
2. 番外是正文之外的独立小篇：可以不接主线时序，但人物性格与设定必须与正文一致。
3. 章纲固定三项，每项单独一行，项名与顺序不得改动，条目内可有分点：
   本章目的 / 冲突 / 钩子
4. 每项至少一句完整的话，整篇不少于 60 字、不超过 120 字。宁可写细一点，也不要把某一项写成空标题。
5. 只写纲，不要写成散文或正文片段。

输出格式：只输出一个 JSON 对象，不要解释、不要代码围栏。
{"outline":"本章目的：…\\n冲突：…\\n钩子：…"}''';

/// 为缺失章纲的章节批量生成章纲并写库。
///
/// [chapters] 传全书章节树（含卷节点）：卷只用于定位上下文，实际处理对象是
/// `isChapter` 为真且章纲未达标的章节，按传入顺序处理。
///
/// [chapterIds] 非空时只处理这些 id：拆章后"立刻写足章纲"只该覆盖本次新建的章，
/// 不能把全书遗留的缺纲章一起重跑（可能上百章 × 每章数分钟，还会盖掉旧章纲）。
///
/// 每章一次 detached 调用、独立写库：单章失败只记入
/// [ChapterOutlineFillResult.failed]，不中断整批。[cancellation] 触发后在当章结束处停下。
Future<ChapterOutlineFillResult> fillMissingChapterOutlines({
  required AiClient aiClient,
  required NovelContentService contentService,
  required Novel novel,
  required List<Chapter> chapters,
  required List<CharacterProfile> characters,
  required List<Document> lore,
  required List<Foreshadowing> foreshadowings,
  List<Document> materials = const <Document>[],
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  NovelGoal? goal,
  String? styleSample,
  StyleAiProfile? styleProfile,
  Set<String>? chapterIds,
  void Function(int done, int total)? onProgress,
  AgentCancellationToken? cancellation,
  Duration timeout = const Duration(minutes: 3),
}) async {
  final targets = selectOutlineTargets(
    chapters: chapters,
    chapterIds: chapterIds,
  );
  final total = targets.length;
  onProgress?.call(0, total);

  var filled = 0;
  var handled = 0;
  final failed = <ChapterOutlineFailure>[];

  for (final chapter in targets) {
    if (cancellation?.isCancellationRequested ?? false) {
      break;
    }
    final title = chapter.displayTitle;
    final isExtra = chapter.isExtra;
    try {
      final briefing = buildChapterBriefing(
        novel: novel,
        chapter: chapter,
        chapters: chapters,
        characters: characters,
        lore: lore,
        foreshadowings: foreshadowings,
        materials: materials,
        outlines: outlines,
        goal: goal,
        styleSample: styleSample,
        styleProfile: styleProfile,
      );
      final response = await aiClient.chatCompletionDetachedResponse(
        <AiMessage>[
          AiMessage.system(
            id: isExtra ? 'outline_fill_extra_system' : 'outline_fill_system',
            content: isExtra
                ? chapterOutlineFillExtraSystemPrompt
                : chapterOutlineFillSystemPrompt,
          ),
          AiMessage.user(
            id: 'outline_fill_${chapter.id}',
            content: buildChapterOutlinePrompt(
              chapter: chapter,
              chapters: chapters,
              briefing: briefing,
            ),
          ),
        ],
        timeout: timeout,
        cancellation: cancellation,
      );
      final outline = parseChapterOutlineResponse(
        response.text,
        isExtra: isExtra,
      );
      await contentService.updateChapterOutlineOnly(
        chapterId: chapter.id,
        outline: outline,
      );
      filled += 1;
    } catch (error) {
      failed.add(
        ChapterOutlineFailure(
          chapterId: chapter.id,
          title: title,
          error: describeOutlineError(error),
        ),
      );
    }
    handled += 1;
    onProgress?.call(handled, total);
  }

  final aborted =
      (cancellation?.isCancellationRequested ?? false) && handled < total;
  return ChapterOutlineFillResult(
    filled: filled,
    failed: failed,
    aborted: aborted,
    pending: aborted ? total - handled : 0,
  );
}

/// 挑出本次要补章纲的章节：只收章节点（跳过卷）、章纲未达标、且在 [chapterIds] 之内。
///
/// 抽成纯函数是为了能直接测「拆章后只补新建的章」这条范围约束，
/// 不必先造一个 AiClient。
List<Chapter> selectOutlineTargets({
  required List<Chapter> chapters,
  Set<String>? chapterIds,
}) {
  return chapters
      .where((chapter) => chapter.isChapter)
      .where((chapter) => chapterIds == null || chapterIds.contains(chapter.id))
      .where(needsOutlineFormation)
      .toList();
}

/// 把目标章节与写前简报拼成用户消息。
///
/// 章纲为空时简报里的「本章」段几乎没信息，所以再显式点一次标题、序号与所属卷，
/// 避免模型写到别的章节上去。
String buildChapterOutlinePrompt({
  required Chapter chapter,
  required List<Chapter> chapters,
  required String briefing,
}) {
  final buffer = StringBuffer()
    ..writeln('## 目标章节')
    ..writeln('章节：${chapter.displayTitle}')
    ..writeln('章节 id：${chapter.id}');
  final parentId = chapter.parentId;
  if (parentId != null) {
    for (final node in chapters) {
      if (node.id == parentId) {
        buffer.writeln('所属分卷：${node.displayTitle}');
        break;
      }
    }
  }
  final chapterNum = chapter.chapterNum;
  if (chapterNum != null) {
    buffer.writeln('全书序号：第 $chapterNum 章');
  }
  buffer
    ..writeln()
    ..writeln('## 写前简报')
    ..writeln(briefing)
    ..writeln();
  // 这一章可能已经有拆章留下的一句话摘要（synopsis），或一段不够格的旧章纲。
  // 有就交给模型当原稿：保留事件骨架，补成六项，而不是另起一个故事。
  final existingOutline = chapter.outline.trim();
  final existingDraft = existingOutline.isNotEmpty
      ? existingOutline
      : chapter.synopsis.trim();
  if (existingDraft.isNotEmpty) {
    buffer
      ..writeln('## 这一章现有的摘要/旧章纲（保留原意扩写，不要换故事）')
      ..writeln(existingDraft)
      ..writeln();
  }
  buffer.writeln('只为上面这一章输出章纲 JSON，不要涉及其它章节，不要输出解释。');
  return buffer.toString();
}

/// 解析模型返回的章纲文本。
///
/// 首选 JSON 对象（`outline` 或中文键 `章纲`）；模型没按格式回来时退回
/// 「剥掉代码围栏后的纯文本」——只要文本命中两项以上固定项名，就按章纲解析。
///
/// 解析出来的文本必须过 [outlineTextIsReady]（字数 + 结构项，正文六项 / 番外三项）。
/// 不达标一律抛 [FormatException] 记成失败：把 60–149 字的半成品写进库只会让界面
/// 报"已补齐"、而章纲仍被判未达标，下次还得重写一遍。
String parseChapterOutlineResponse(String raw, {bool isExtra = false}) {
  final text = raw.trim();
  if (text.isEmpty) {
    throw const FormatException('模型未返回内容');
  }
  final decoded = tryExtractJson(text);
  if (decoded is Map) {
    final value = decoded['outline'] ?? decoded['章纲'];
    String? extracted;
    if (value is String && value.trim().isNotEmpty) {
      extracted = value;
    } else if (value is Map && value.isNotEmpty) {
      extracted = value.entries
          .map((entry) => '${entry.key}：${entry.value}')
          .join('\n');
    }
    if (extracted != null && extracted.trim().isNotEmpty) {
      final outline = normalizeOutlineText(extracted);
      _ensureOutlineReady(outline, isExtra: isExtra);
      return outline;
    }
  }
  final plain = _stripCodeFence(text);
  final names = isExtra
      ? chapterOutlineExtraSectionNames
      : chapterOutlineSectionNames;
  final sectionHits = names.where(plain.contains).length;
  if (sectionHits >= 2) {
    final outline = normalizeOutlineText(plain);
    _ensureOutlineReady(outline, isExtra: isExtra);
    return outline;
  }
  throw const FormatException('模型返回的内容无法解析为章纲');
}

/// 章纲没到 ready 口径就抛错并说明差在哪，作者看得懂、也能据此重试。
void _ensureOutlineReady(String outline, {required bool isExtra}) {
  if (outlineTextIsReady(outline, isExtra: isExtra)) return;
  final chars = chapterOutlineCharCount(outline);
  final hits = chapterOutlineSectionHits(outline, isExtra: isExtra);
  final readyChars = readyCharsFor(isExtra);
  final requiredHits = requiredSectionHitsFor(isExtra);
  throw FormatException(
    '模型返回的章纲未达标（$chars 字 / $hits 项，需要不少于 $readyChars 字且命中 $requiredHits 项）',
  );
}

/// 规整章纲文本：去围栏、逐行去尾部空白、去掉首尾空行。
String normalizeOutlineText(String value) {
  final stripped = _stripCodeFence(value.trim());
  final lines = stripped
      .split(RegExp(r'\r\n|\r|\n'))
      .map((line) => line.trimRight())
      .toList();
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n').trim();
}

String _stripCodeFence(String value) {
  var text = value.trim();
  if (!text.startsWith('```')) {
    return text;
  }
  text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\n?'), '');
  final end = text.lastIndexOf('```');
  if (end >= 0) {
    text = text.substring(0, end);
  }
  return text.trim();
}

/// 失败原因写成作者看得懂的话；底层异常细节由调用方的日志承载。
String describeOutlineError(Object error) {
  if (error is FormatException) {
    return error.message;
  }
  if (error is TimeoutException) {
    return '请求超时';
  }
  return error.toString();
}
