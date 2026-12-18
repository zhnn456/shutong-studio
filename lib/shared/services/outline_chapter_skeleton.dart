// 职责: 总纲 → 章节骨架 — 把作者写好的纯文本总纲读成「章号 / 标题 / 所属卷 / 一句话内容」
//        的结构骨架，先给差异清单，确认后才落库。解决"总纲写了 112 章、章节页只有 6 章"。
// 关联文件:
//   lib/shared/services/novel_content.dart（ensureChaptersFromSkeleton 幂等落库）
//   lib/desktop/widgets/workspace/novel_chapter_sync_dialog.dart（差异清单弹窗）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（总纲页「按总纲拆章」入口）
//   test/shared/services/outline_chapter_skeleton_test.dart
// 遵循的 Rules:
//   .agents/rules/ai-calling.md（一次性结构化输出走 detached 调用，不建会话、不写文件）
//   .agents/rules/error-handling.md（解析失败抛 FormatException，由 UI 转成作者看得懂的话）

import 'dart:async';

import '../agent/agent_tool_dispatcher.dart';
import '../database/app_database.dart';
import '../database/novel_content_database.dart';
import '../models/ai_chat_models.dart';
import '../models/outline_draft.dart';
import '../utils/json_repair.dart';
import 'ai/chat.dart';
import 'novel_goal.dart';

/// 单篇总纲进拆章提示词的字符上限。
///
/// 与「生成人物/伏笔」那套 600 字不同：拆章必须看到全部案件与分卷，
/// 截断会直接拆出错误章数，所以这里的预算按"够读完一篇万字总纲"给。
const int outlineSkeletonMaxCharsPerDoc = 8000;

/// 全部总纲合计上限，防止一次塞爆上下文。
const int outlineSkeletonMaxCharsTotal = 24000;

/// 一本总纲最多拆出多少章，防止模型失控铺几千章。
const int outlineSkeletonMaxChapters = 240;

/// 骨架里的一章。
class OutlineSkeletonChapter {
  const OutlineSkeletonChapter({
    required this.num,
    this.title = '',
    this.volume = '',
    this.summary = '',
  });

  /// 全书连续章号，从 1 开始。
  final int num;

  /// 章标题；总纲没给就留空，界面上显示「第 N 章」。
  final String title;

  /// 所属卷名；空表示不分卷、直接挂在根上。
  final String volume;

  /// 这一章要发生的那件事，落进章纲列。
  final String summary;

  String get displayTitle => title.trim().isEmpty ? '第 $num 章' : title.trim();
}

/// 模型给出的一整份骨架。
class OutlineSkeletonPlan {
  const OutlineSkeletonPlan({
    required this.chapters,
    this.volumeOrder = const <String>[],
  });

  final List<OutlineSkeletonChapter> chapters;

  /// 卷的出现顺序（含已存在与新建），用于建卷时排序。
  final List<String> volumeOrder;

  int get chapterCount => chapters.length;
}

/// 骨架与现有章节的差异。
class OutlineSkeletonDiff {
  const OutlineSkeletonDiff({
    required this.toCreate,
    required this.alreadyExists,
    required this.newVolumes,
    required this.volumeOrder,
  });

  /// 章号在现有章节里不存在、需要新建的。
  final List<OutlineSkeletonChapter> toCreate;

  /// 章号已存在、跳过的数量（已有正文的绝不覆盖）。
  final int alreadyExists;

  /// 需要新建的卷名。
  final List<String> newVolumes;

  /// 全书卷顺序。
  final List<String> volumeOrder;

  bool get isNoop => toCreate.isEmpty && newVolumes.isEmpty;

  int get totalAfterApply => alreadyExists + toCreate.length;
}

/// 系统提示：拆章规矩。
const String outlineSkeletonSystemPrompt = '''你是这本书的排章师。任务：把作者已经定稿的总纲，拆成可以直接建章的章节骨架。

硬性要求：
1. 只拆总纲里已经写明的内容。不得新增案件、人物、地点、情节，也不得改写已有设定。
2. 总纲里写了章号区间（例如「第一卷 1-28 章」「全书 112 章」）就严格按它对齐；写了每卷章数就按每卷章数。
3. 章号从 1 开始连续递增，不得跳号、不得重复。
4. 每一章给一句话内容（不超过 40 字），写清这一章要发生的那件事；总纲只到段落级别时，按段落拆成若干章，不要胡乱扩写。
5. 卷名用总纲里的原话（如「卷一 闽北」）；总纲没分卷就统一用「正文」。
6. 章数是总纲与全书目标里较大的那个口径，最多 $outlineSkeletonMaxChapters 章。
7. 只输出 JSON，不要解释、不要代码围栏。

输出格式：
{"volumes":["卷一 闽北"],"chapters":[{"num":1,"title":"","volume":"卷一 闽北","summary":""}]}
字段说明：title 用总纲里给出的章名，没有就留空字符串；summary 是一句话内容。''';

/// 组装拆章用的用户消息（纯函数，便于单测）。
String buildOutlineSkeletonPrompt({
  required Novel novel,
  required List<OutlineDraft> outlines,
  List<Chapter> existingChapters = const <Chapter>[],
  NovelGoal? goal,
  int maxChapters = outlineSkeletonMaxChapters,
}) {
  final buffer = StringBuffer()
    ..writeln('## 作品')
    ..writeln('书名：${novel.title}');
  final genre = novel.category.trim();
  if (genre.isNotEmpty) {
    buffer.writeln('题材：$genre');
  }
  final description = novel.description.trim();
  if (description.isNotEmpty) {
    buffer
      ..writeln('简介：')
      ..writeln(_clip(description, 600));
  }
  final goalLine = novelGoalPromptLine(goal);
  if (goalLine.trim().isNotEmpty) {
    buffer.writeln(goalLine);
  }
  buffer.writeln('本次最多拆 $maxChapters 章。');

  buffer
    ..writeln()
    ..writeln('## 总纲（作者已定稿，只按它拆章）');
  var used = 0;
  var docs = 0;
  for (final outline in outlines) {
    final content = outline.content.trim();
    if (content.isEmpty) continue;
    final title = outline.title.trim();
    final room = outlineSkeletonMaxCharsTotal - used;
    if (room <= 0) {
      buffer.writeln('（其余总纲因篇幅从略）');
      break;
    }
    final body = _clip(content, room < outlineSkeletonMaxCharsPerDoc
        ? room
        : outlineSkeletonMaxCharsPerDoc);
    buffer.writeln('### ${title.isEmpty ? '未命名总纲' : title}');
    buffer.writeln(body);
    used += body.length;
    docs += 1;
  }
  if (docs == 0) {
    buffer.writeln('（这本书还没有总纲，请按简介与全书目标给出合理的章数与卷划分）');
  }

  final bodies = existingChapters
      .where((chapter) => chapter.isNumberedChapter)
      .toList()
    ..sort((a, b) => (a.chapterNum ?? 0).compareTo(b.chapterNum ?? 0));
  buffer
    ..writeln()
    ..writeln('## 已有章节（共 ${bodies.length} 章，这些章号不用再拆，避免重复）');
  if (bodies.isEmpty) {
    buffer.writeln('（尚未排章）');
  } else {
    for (var i = 0; i < bodies.length; i++) {
      final chapter = bodies[i];
      final num = chapter.chapterNum ?? (i + 1);
      buffer.writeln('$num. ${chapter.displayTitle}');
    }
  }

  buffer
    ..writeln()
    ..writeln('## 任务');
  if (goal != null && goal.chapters > 0) {
    buffer.writeln(
      '按总纲把全书拆成 ${goal.chapters} 章（总纲口径与之不同时以总纲为准），'
      '已有章号保留，只输出完整骨架。',
    );
  } else {
    buffer.writeln('按总纲把全书拆成章，已有章号保留，只输出完整骨架。');
  }
  return buffer.toString();
}

/// 解析模型返回的骨架 JSON。
OutlineSkeletonPlan parseOutlineSkeletonResponse(String raw) {
  final text = raw.trim();
  if (text.isEmpty) {
    throw const FormatException('模型未返回内容');
  }
  final decoded = tryExtractJson(_stripCodeFence(text));
  if (decoded is! Map) {
    throw const FormatException('模型返回的内容不是章节骨架');
  }
  final rawList = decoded['chapters'] ?? decoded['章节'];
  if (rawList is! List) {
    throw const FormatException('章节骨架里没有 chapters 列表');
  }

  final byNum = <int, OutlineSkeletonChapter>{};
  for (final entry in rawList) {
    if (entry is! Map) continue;
    final num = _parseChapterNum(
      entry['num'] ?? entry['chapter'] ?? entry['章号'] ?? entry['序号'],
    );
    if (num == null || num < 1 || num > outlineSkeletonMaxChapters) continue;
    final title = _readString(entry['title'] ?? entry['标题'] ?? entry['章名']);
    final volume = _readString(entry['volume'] ?? entry['卷'] ?? entry['分卷']);
    final summary = _readString(
      entry['summary'] ??
          entry['内容'] ??
          entry['摘要'] ??
          entry['outline'] ??
          entry['章纲'],
    );
    byNum[num] = OutlineSkeletonChapter(
      num: num,
      title: title,
      volume: volume.isEmpty ? '正文' : volume,
      summary: summary,
    );
  }
  if (byNum.isEmpty) {
    throw const FormatException('模型没有给出可用的章节');
  }

  final nums = byNum.keys.toList()..sort();
  final chapters = [for (final num in nums) byNum[num]!];

  // 卷顺序：优先模型给的 volumes，其次按章出现顺序补齐。
  final declared = <String>[];
  final rawVolumes = decoded['volumes'] ?? decoded['卷'];
  if (rawVolumes is List) {
    for (final item in rawVolumes) {
      final name = _readString(item);
      if (name.isNotEmpty && !declared.contains(name)) declared.add(name);
    }
  }
  final seen = <String>{};
  final volumeOrder = <String>[];
  for (final name in declared) {
    if (seen.add(name)) volumeOrder.add(name);
  }
  for (final chapter in chapters) {
    if (chapter.volume.isEmpty) continue;
    if (seen.add(chapter.volume)) volumeOrder.add(chapter.volume);
  }

  return OutlineSkeletonPlan(chapters: chapters, volumeOrder: volumeOrder);
}

/// 比较骨架与现有章节，产出差异清单。
///
/// 幂等口径：章号已存在就跳过（不论那章有没有正文），只补缺口。
OutlineSkeletonDiff diffOutlineSkeleton({
  required OutlineSkeletonPlan plan,
  required List<Chapter> chapters,
}) {
  final bodies = chapters.where((chapter) => chapter.isNumberedChapter).toList()
    ..sort((a, b) => (a.chapterNum ?? 0).compareTo(b.chapterNum ?? 0));
  final existingNums = <int>{};
  for (var i = 0; i < bodies.length; i++) {
    existingNums.add(bodies[i].chapterNum ?? (i + 1));
  }
  final existingVolumes = chapters
      .where((chapter) => chapter.isVolume)
      .map((chapter) => (chapter.title ?? '').trim())
      .where((title) => title.isNotEmpty)
      .toSet();

  final toCreate = <OutlineSkeletonChapter>[];
  var alreadyExists = 0;
  for (final chapter in plan.chapters) {
    if (existingNums.contains(chapter.num)) {
      alreadyExists += 1;
      continue;
    }
    toCreate.add(chapter);
  }

  final newVolumes = <String>[];
  for (final name in plan.volumeOrder) {
    if (name.trim().isEmpty) continue;
    if (existingVolumes.contains(name)) continue;
    if (newVolumes.contains(name)) continue;
    newVolumes.add(name);
  }

  return OutlineSkeletonDiff(
    toCreate: toCreate,
    alreadyExists: alreadyExists,
    newVolumes: newVolumes,
    volumeOrder: plan.volumeOrder,
  );
}

/// 请模型把总纲拆成章节骨架（不写库）。
Future<OutlineSkeletonPlan> requestOutlineChapterSkeleton({
  required AiClient aiClient,
  required Novel novel,
  required List<OutlineDraft> outlines,
  List<Chapter> existingChapters = const <Chapter>[],
  NovelGoal? goal,
  int maxChapters = outlineSkeletonMaxChapters,
  AgentCancellationToken? cancellation,
  Duration timeout = const Duration(minutes: 4),
}) async {
  final response = await aiClient.chatCompletionDetachedResponse(
    <AiMessage>[
      AiMessage.system(
        id: 'outline_skeleton_system',
        content: outlineSkeletonSystemPrompt,
      ),
      AiMessage.user(
        id: 'outline_skeleton_${novel.id}',
        content: buildOutlineSkeletonPrompt(
          novel: novel,
          outlines: outlines,
          existingChapters: existingChapters,
          goal: goal,
          maxChapters: maxChapters,
        ),
      ),
    ],
    timeout: timeout,
    cancellation: cancellation,
  );
  return parseOutlineSkeletonResponse(response.text);
}

/// 失败原因写成作者看得懂的话。
String describeOutlineSkeletonError(Object error) {
  if (error is FormatException) return error.message;
  if (error is TimeoutException) return '请求超时';
  return error.toString();
}

String _readString(Object? value) {
  final text = (value ?? '').toString().trim();
  return text == 'null' ? '' : text;
}

/// 支持 12 / "12" / "第 12 章" / "12-15" 这几种写法。
int? _parseChapterNum(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  final text = value.toString();
  final match = RegExp(r'\d+').firstMatch(text);
  if (match == null) return null;
  return int.tryParse(match.group(0)!);
}

String _clip(String value, int limit) {
  if (limit <= 0) return '';
  if (value.length <= limit) return value;
  return '${value.substring(0, limit)}…';
}

String _stripCodeFence(String value) {
  var text = value.trim();
  if (!text.startsWith('```')) return text;
  text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\n?'), '');
  final end = text.lastIndexOf('```');
  if (end >= 0) {
    text = text.substring(0, end);
  }
  return text.trim();
}
