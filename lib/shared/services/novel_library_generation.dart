// 职责: 资料库整批 AI 生成 — 角色阵容 / 伏笔台账 / 素材卡片三个「页面级」批量入口，
//        直调 AI 拿严格 JSON，再由代码写库（不建会话、不让模型自己写文件）。
// 关联文件:
//   lib/shared/services/novel_content.dart（createCharacterProfile / createForeshadowing）
//   lib/shared/services/documents_service.dart（createDocuments，素材批量落库）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（三页头部按钮 + 空态按钮）
//   lib/shared/widgets/ai_batch_progress_dialog.dart（生成中遮罩）
//   test/shared/services/novel_library_generation_test.dart
// 遵循的 Rules:
//   .agents/rules/ai-calling.md（一次性结构化输出用 chatCompletionDetachedResponse）
//   .agents/rules/error-handling.md（失败收集进结果，不中断整批；不可恢复才抛类型化异常）

import 'dart:async';

import '../agent/agent_tool_dispatcher.dart';
import '../database/app_database.dart';
import '../database/novel_content_database.dart';
import '../models/ai_chat_models.dart';
import '../models/outline_draft.dart';
import '../utils/json_repair.dart';
import 'ai/chat.dart';
import 'ai_exclusion.dart';
import 'documents_service.dart';
import 'novel_content.dart';
import 'novel_goal.dart';

/// 生成请求无法完成（模型不可用、返回整体不可解析）。
class AiLibraryGenerationException implements Exception {
  const AiLibraryGenerationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 整批生成结果：入库条目数 + 名称 + 单条失败原因。
class AiLibraryGenerationResult {
  const AiLibraryGenerationResult({
    required this.created,
    required this.names,
    this.failures = const <String>[],
  });

  final int created;
  final List<String> names;
  final List<String> failures;

  bool get isEmpty => created == 0;
}

/// 角色阵容草稿（解析层使用的中间结构）。
class GeneratedCharacterDraft {
  const GeneratedCharacterDraft({
    required this.name,
    required this.role,
    required this.gender,
    this.identity = '',
    this.age = '',
    this.motivation = '',
    this.arc = '',
    this.personality = '',
    this.biography = '',
    this.appearance = '',
    this.currentState = '',
    this.arcPoints = '',
    this.behaviorTags = const <String>[],
    this.aliases = const <String>[],
  });

  final String name;
  final String role;
  final String gender;
  final String identity;
  final String age;
  final String motivation;
  final String arc;
  final String personality;
  final String biography;
  final String appearance;
  final String currentState;
  final String arcPoints;
  final List<String> behaviorTags;
  final List<String> aliases;
}

/// 伏笔台账草稿。
class GeneratedForeshadowingDraft {
  const GeneratedForeshadowingDraft({
    required this.title,
    required this.setup,
    required this.payoff,
    this.status = foreshadowingStatusPending,
    this.setupChapterRef = '',
    this.payoffChapterRef = '',
  });

  final String title;
  final String setup;
  final String payoff;
  final String status;

  /// 模型给的埋设/回收位置，形如「第 3 章」或章节标题，由代码解析成章节 id。
  final String setupChapterRef;
  final String payoffChapterRef;
}

/// 素材卡片草稿。
class GeneratedMaterialDraft {
  const GeneratedMaterialDraft({
    required this.title,
    required this.content,
    this.category = '',
  });

  final String title;
  final String content;
  final String category;
}

const String _characterRosterPrompt = '''你是这本书的人物导演。任务：从这本书的整体构思出发，一次性搭出可用的人物阵容，供作者直接落进人物库。

创作规矩：
1. 每个人先定「伤口」与「渴望」：过去的伤口决定他怎么看世界，当下的渴望决定他敢做什么。缺一就是纸片人。
2. 区分外在目标与内在需求：目标是他嘴上要的，需求是被故事逼出来才承认的；两者不一致才有弧光。
3. 写清他此刻深信的「谎」（如「示弱就会死」），并标出弧光三节点：信念被挑战 → 信念崩塌 → 最终选择。
4. 缺陷必须能推动情节：只在关键抉择里会让人犯错、要付代价的缺陷才算数，性格标签不算。
5. 反派要给他自洽的道理：写清诉求、他合理的一面、与主角在价值观上的具体分歧，不要脸谱化。
6. 关系要能互相咬合：每人标出与主角的关系、与另一主要人物的关系、利益或情感牵连；功能重复的配角合并。
7. 人必须长在世界观上：身份、技艺、禁忌、称呼都用已有设定，不要另造体系，不要与已有人物重名。
8. 给可直接落笔的辨识度：一两个外貌记忆点、口头禅或习惯性小动作。
9. 总纲里已经点名的人物（包括反派、上官、书吏这类配角）必须原样落地：名字、身份、登场章号都不许改，你只负责把他们的伤口、渴望、谎与弧光补全。
10. 反派与主要配角要写「按章行进」：填进 arcPoints，一行一个节点，形如「21-22 章 假扮行头露面」「26 章 露破绽」「55 章 被反用」，照抄总纲的章号，不要自己另排。arc 只写弧光三节点（信念被挑战→崩塌→最终选择），不要与章号混在一起。

只输出 JSON，不要解释、不要代码围栏：
{"characters":[{"name":"","role":"protagonist|antagonist|supporting|minor","gender":"male|female|non_binary|other|unknown","identity":"","age":"","motivation":"","arc":"","arcPoints":"","personality":"","biography":"","appearance":"","currentState":"","behaviorTags":[],"aliases":[]}]}
字段说明：motivation=外在目标+内在需求；arc=弧光三节点；arcPoints=按章行进（一行一个"第N章 做什么"，没有章号安排就留空）；biography=伤口与过往；currentState=开书时的处境。
数量：按用户给出的角色数，误差 ±1。''';

const String _foreshadowingPlanPrompt = '''你是这本书的伏笔台账管理员。任务：根据大纲与章纲，一次性列出这本书该埋哪些伏笔、各在哪一章回收。

创作规矩：
1. 只服务已有的大纲与人物：伏笔要挂靠在已登记的人物、设定、章节上，不要凭空造新设定。
2. 埋收成对：每条写清「埋设」（怎样出现才不显眼）与「回收」（兑现时读者能立刻回想起来），并给出计划位置。
3. 分三层配比：当卷回收短线、跨卷长线、贯穿全书的底牌，各占一定比例，不要全是即埋即收。
4. 至少安排两条误导型（红鲱鱼）：让读者合理猜错，但回收时回头看线索全都给过，符合公平性原则。
5. 机制不重复：同一类诡计（时间差、身份错位、物证、证词矛盾）不要连用三次。
6. 位置要给准：setupChapter / payoffChapter 用「第 N 章」或章节标题原文，便于程序对齐真实章节。
7. 总纲里已经写好的案件序列、手法升级与反派节点，就是现成的伏笔骨架：先把它们逐条转成伏笔条目（埋设＝第一次露出的物证/证词，回收＝该案收束时兑现），再考虑补充，不要另起一套手法。

只输出 JSON，不要解释、不要代码围栏：
{"foreshadowings":[{"title":"","setup":"","payoff":"","status":"pending|planted|payoff|abandoned","setupChapter":"","payoffChapter":""}]}
status 用 pending（尚未埋设）为主；开书第一章就埋下的可用 planted。数量：按用户给出的条数，误差 ±1。''';

const String _materialCardsPrompt = '''你是这本书的资料员。任务：为这本书整理一批可直接取用的素材卡片，落进素材库，供写正文时调用。

素材卡片是什么：不是百科条目，是「能变成场景的原料」——一段风物、一件器物、一种行当规矩、一句可用的称呼、一处地形细节、一个时代的生活质感。
创作规矩：
1. 贴着这本书的题材、时代与世界观写，用已有设定里出现的地名、组织、行当，不要另造体系。
2. 每张卡片给感官细节：看到什么、闻到什么、听到什么、人物会做哪个小动作，至少两项。
3. 写清「怎么用」：末尾一句点明适合什么场面（审讯、追逐、谈判、日常铺垫）、能卡谁的脖子。
4. 卡片之间不要重复同一个知识点；标题要具体（「夜市巡夜的梆子声」而不是「夜晚」）。
5. 篇幅控制：每张 120-260 字。

只输出 JSON，不要解释、不要代码围栏：
{"materials":[{"title":"","category":"","content":""}]}
category 从「风物/器物/行当/礼俗/地名/口音称呼/桥段」里选一个。数量：按用户给出的条数，误差 ±1。''';

/// 生成人物阵容并写库。
Future<AiLibraryGenerationResult> generateCharacterRoster({
  required AiClient aiClient,
  required NovelContentService contentService,
  required Novel novel,
  required List<Chapter> chapters,
  required List<CharacterProfile> existing,
  required List<Document> lore,
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  NovelGoal? goal,
  int requestedCount = 8,
  AgentCancellationToken? cancellation,
  Duration timeout = const Duration(minutes: 4),
}) async {
  final bookContext = buildBookContextBlock(
    novel: novel,
    chapters: chapters,
    characters: existing,
    lore: lore,
    outlines: outlines,
    goal: goal,
  );
  final raw = await _requestDetached(
    aiClient: aiClient,
    system: _characterRosterPrompt,
    user:
        '$bookContext\n请为这本书设计 $requestedCount 个核心与关键配角（已有角色不要重复，需要改动已有的请走条目级功能）。',
    cancellation: cancellation,
    timeout: timeout,
    label: '角色阵容',
  );
  final drafts = parseCharacterRosterResponse(raw);
  if (drafts.isEmpty) {
    throw const AiLibraryGenerationException('模型没有给出可用的角色，请重试');
  }
  final taken = existing
      .map((profile) => profile.name.trim())
      .where((name) => name.isNotEmpty)
      .toSet();
  final names = <String>[];
  final failures = <String>[];
  for (final draft in drafts) {
    if (cancellation?.isCancellationRequested ?? false) break;
    if (!taken.add(draft.name)) {
      failures.add('${draft.name}：与已有人物重名，已跳过');
      continue;
    }
    try {
      await contentService.createCharacterProfile(
        name: draft.name,
        role: draft.role,
        gender: draft.gender,
        aliases: draft.aliases,
        identity: draft.identity,
        age: draft.age,
        motivation: draft.motivation,
        arc: draft.arc,
        biography: draft.biography,
        appearance: draft.appearance,
        personality: draft.personality,
        currentState: draft.currentState,
        arcPoints: draft.arcPoints,
        behaviorTags: draft.behaviorTags
            .map((tag) => CharacterBehaviorTag(tag: tag, context: ''))
            .toList(),
        tags: const <String>[],
      );
      names.add(draft.name);
    } catch (error) {
      failures.add('${draft.name}：${describeGenerationError(error)}');
    }
  }
  return AiLibraryGenerationResult(
    created: names.length,
    names: names,
    failures: failures,
  );
}

/// 生成伏笔台账并写库。
Future<AiLibraryGenerationResult> generateForeshadowingPlan({
  required AiClient aiClient,
  required NovelContentService contentService,
  required Novel novel,
  required List<Chapter> chapters,
  required List<CharacterProfile> existing,
  required List<Foreshadowing> existingForeshadowings,
  required List<Document> lore,
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  NovelGoal? goal,
  int requestedCount = 12,
  AgentCancellationToken? cancellation,
  Duration timeout = const Duration(minutes: 4),
}) async {
  final bookContext = buildBookContextBlock(
    novel: novel,
    chapters: chapters,
    characters: existing,
    lore: lore,
    outlines: outlines,
    goal: goal,
  );
  final raw = await _requestDetached(
    aiClient: aiClient,
    system: _foreshadowingPlanPrompt,
    user:
        '$bookContext\n已有伏笔标题：${_titlesOrNone(existingForeshadowings.map((item) => item.title))}'
        '\n请为这本书排出 $requestedCount 条伏笔的埋收计划。',
    cancellation: cancellation,
    timeout: timeout,
    label: '伏笔布局',
  );
  final drafts = parseForeshadowingPlanResponse(raw);
  if (drafts.isEmpty) {
    throw const AiLibraryGenerationException('模型没有给出可用的伏笔，请重试');
  }
  final taken = existingForeshadowings
      .map((item) => item.title.trim())
      .where((title) => title.isNotEmpty)
      .toSet();
  final names = <String>[];
  final failures = <String>[];
  for (final draft in drafts) {
    if (cancellation?.isCancellationRequested ?? false) break;
    // 伏笔表有 (title, deletedAt) 唯一键，重名会顶掉整批，先自行去重。
    if (!taken.add(draft.title)) {
      failures.add('${draft.title}：已有同名伏笔，已跳过');
      continue;
    }
    try {
      await contentService.createForeshadowing(
        title: draft.title,
        setup: draft.setup,
        payoff: draft.payoff,
        status: draft.status,
        setupChapterId: _resolveChapterRef(draft.setupChapterRef, chapters),
        payoffChapterId: _resolveChapterRef(draft.payoffChapterRef, chapters),
      );
      names.add(draft.title);
    } catch (error) {
      failures.add('${draft.title}：${describeGenerationError(error)}');
    }
  }
  return AiLibraryGenerationResult(
    created: names.length,
    names: names,
    failures: failures,
  );
}

/// 生成素材卡片并写库（type = material）。
Future<AiLibraryGenerationResult> generateMaterialCards({
  required AiClient aiClient,
  required DocumentsService documentsService,
  required Novel novel,
  required List<Chapter> chapters,
  required List<CharacterProfile> characters,
  required List<Document> lore,
  required List<Document> existingMaterials,
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  NovelGoal? goal,
  int requestedCount = 10,
  AgentCancellationToken? cancellation,
  Duration timeout = const Duration(minutes: 4),
}) async {
  final bookContext = buildBookContextBlock(
    novel: novel,
    chapters: chapters,
    characters: characters,
    lore: lore,
    outlines: outlines,
    goal: goal,
  );
  final raw = await _requestDetached(
    aiClient: aiClient,
    system: _materialCardsPrompt,
    user:
        '$bookContext\n已有素材标题：${_titlesOrNone(existingMaterials.map((item) => item.title))}'
        '\n请为这本书整理 $requestedCount 张素材卡片。',
    cancellation: cancellation,
    timeout: timeout,
    label: '素材卡片',
  );
  final drafts = parseMaterialCardsResponse(raw);
  if (drafts.isEmpty) {
    throw const AiLibraryGenerationException('模型没有给出可用的素材，请重试');
  }
  final taken = existingMaterials
      .map((document) => document.title.trim())
      .where((title) => title.isNotEmpty)
      .toSet();
  final entries = <({String title, String content, String category})>[];
  final failures = <String>[];
  for (final draft in drafts) {
    if (!taken.add(draft.title)) {
      failures.add('${draft.title}：已有同名素材，已跳过');
      continue;
    }
    entries.add((
      title: draft.title,
      content: draft.content,
      category: draft.category,
    ));
  }
  if (entries.isEmpty) {
    return AiLibraryGenerationResult(
      created: 0,
      names: const <String>[],
      failures: failures,
    );
  }
  final ids = await documentsService.createDocuments(
    type: documentTypeMaterial,
    entries: entries,
  );
  return AiLibraryGenerationResult(
    created: ids.length,
    names: entries.map((entry) => entry.title).toList(),
    failures: failures,
  );
}

/// 总纲段落 — 人物 / 伏笔 / 素材三处批量生成共用。
///
/// 抽成纯函数是为了能直接单测：这一段一旦丢掉，生成的人物与伏笔就会另立一套，
/// 落库后和作者写好的总纲对不上，还得手工清理。
///
/// 预算给到 4000 且做「头 6 尾 4」采样，不是只看开头 600 字：作者的总纲动辄
/// 七八千字，反派行进表、案件序列都在后半段，只喂开头等于只喂了书名。
String buildOutlineContextSection(
  List<OutlineDraft> outlines, {
  int budget = 4000,
  int maxOutlines = 6,
  int maxFigures = 16,
}) {
  final docs = outlines
      .where((outline) => outline.content.trim().isNotEmpty)
      .toList(growable: false);
  if (docs.isEmpty) return '';
  final buffer = StringBuffer()
    ..writeln(
      '## 总纲（作者已定稿的主线、案件与人物走向，生成内容必须与它一致，不得另立一套）',
    );
  for (final outline in docs.take(maxOutlines)) {
    final title = outline.title.trim();
    buffer.writeln(
      '- ${title.isEmpty ? '未命名总纲' : title}：'
      '${sampleOutlineContent(outline.content, budget)}',
    );
  }

  final figures = extractOutlineFigureLines(outlines, max: maxFigures);
  if (figures.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('## 总纲里已经点名的人员与节点（必须沿用原名原身份，只补全档案，不要改名或另设同类角色）');
    for (final line in figures) {
      buffer.writeln('- $line');
    }
  }
  return buffer.toString();
}

/// 长文采样：短于 [limit] 原样返回；超了取头 60% + 尾 40%，中间标注省略。
///
/// 之所以不从头截断：总纲的结构是"先卷章划分，后反派与案件铺排"，
/// 只留开头会让模型看不到"谁在第几章做什么"，正是链路断裂的根源之一。
String sampleOutlineContent(String content, int limit) {
  final text = content.trim();
  if (text.isEmpty || text.length <= limit) return text;
  final headLength = (limit * 0.6).round();
  final tailLength = limit - headLength;
  if (headLength <= 0 || tailLength <= 0) return _clip(text, limit);
  final head = text.substring(0, headLength);
  final tail = text.substring(text.length - tailLength);
  return '$head\n…（中段从略）…\n$tail';
}

/// 从总纲里捞出「某某在第几章做什么」这类人员/节点行。
///
/// 认这几种行首：`一、`、`（二）`、`2.`、`3、`。正文散文段落不捞，
/// 因为它们的章号语义含糊，捞进来反而误导模型。
List<String> extractOutlineFigureLines(
  List<OutlineDraft> outlines, {
  int max = 16,
}) {
  final pattern = RegExp(
    r'^\s*(?:[一二三四五六七八九十]+\s*[、.．]|[（(][一二三四五六七八九十\d]+[)）]|\d+\s*[、.．)）])',
  );
  final result = <String>[];
  for (final outline in outlines) {
    for (final raw in outline.content.split(RegExp(r'\r\n|\r|\n'))) {
      final line = raw.trim();
      if (line.length < 6) continue;
      if (line.startsWith('#')) continue;
      if (!pattern.hasMatch(line)) continue;
      if (result.contains(line)) continue;
      result.add(line);
      if (result.length >= max) return result;
    }
  }
  return result;
}

/// 组装全书上下文：简介 + 目标 + 章节序列（带章纲要点）+ 总纲 + 人物与世界观索引。
///
/// 刻意做窄：这三类生成要的是「这本书讲什么、有哪些人、有哪些规则」，
/// 不需要正文，塞正文只会把 token 撑爆还稀释重点。
String buildBookContextBlock({
  required Novel novel,
  required List<Chapter> chapters,
  required List<CharacterProfile> characters,
  required List<Document> lore,
  List<OutlineDraft> outlines = const <OutlineDraft>[],
  NovelGoal? goal,
  int chapterOutlineBudget = 120,
  int outlineBudget = 4000,
  int maxOutlines = 6,
}) {
  final buffer = StringBuffer()
    ..writeln('## 作品')
    ..writeln('书名：${novel.title}')
    ..writeln('作者：${novel.authorName}');
  final genre = novel.category.trim();
  if (genre.isNotEmpty) {
    buffer.writeln('题材：$genre');
  }
  final description = novel.description.trim();
  if (description.isNotEmpty) {
    buffer
      ..writeln('简介：')
      ..writeln(_clip(description, 1200));
  }
  final goalLine = novelGoalPromptLine(goal);
  if (goalLine.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(goalLine);
  }

  final chaptersOnly = chapters.where((chapter) => chapter.isChapter).toList()
    ..sort((a, b) => a.siblingOrder.compareTo(b.siblingOrder));
  buffer
    ..writeln()
    ..writeln('## 章节序列（共 ${chaptersOnly.length} 章）');
  if (chaptersOnly.isEmpty) {
    buffer.writeln('（尚未排章）');
  }
  for (final chapter in chaptersOnly) {
    final outline = _clip(chapter.outline.trim(), chapterOutlineBudget);
    buffer.writeln(
      '- ${chapter.displayTitle}${outline.isEmpty ? '' : '：$outline'}',
    );
  }

  final outlineSection = buildOutlineContextSection(
    outlines,
    budget: outlineBudget,
    maxOutlines: maxOutlines,
  );
  if (outlineSection.isNotEmpty) {
    buffer
      ..writeln()
      ..write(outlineSection);
  }

  buffer
    ..writeln()
    ..writeln('## 已登记角色')
    ..writeln(
      characters.isEmpty
          ? '（人物库为空）'
          : characters
              .where((profile) => !isExcludedFromAi(profile.tags))
              .map((profile) => profile.name.trim())
              .where((name) => name.isNotEmpty)
              .join('、'),
    );

  final loreTitles = lore
      .where((entry) => !entry.isFolder)
      .where((entry) => !isExcludedFromAi(entry.tags.split(',')))
      .map((entry) => entry.title.trim())
      .where((title) => title.isNotEmpty)
      .toList();
  buffer
    ..writeln()
    ..writeln('## 世界观条目')
    ..writeln(loreTitles.isEmpty ? '（世界观为空）' : loreTitles.take(40).join('、'));
  return buffer.toString();
}

/// 解析角色阵容 JSON；非法条目直接丢弃。
List<GeneratedCharacterDraft> parseCharacterRosterResponse(String raw) {
  final items = _extractList(raw, 'characters');
  final drafts = <GeneratedCharacterDraft>[];
  for (final item in items) {
    if (item is! Map) continue;
    final name = _readString(item, const ['name', '姓名', '角色名']);
    if (name.isEmpty) continue;
    drafts.add(
      GeneratedCharacterDraft(
        name: name,
        role: _normalizeChoice(
          _readString(item, const ['role', '定位', '角色定位']),
          characterRoles,
          fallback: characterRoleSupporting,
        ),
        gender: _normalizeChoice(
          _readString(item, const ['gender', '性别']),
          characterGenders,
          fallback: characterGenderUnknown,
        ),
        identity: _readString(item, const ['identity', '身份']),
        age: _readString(item, const ['age', '年龄']),
        motivation: _readString(item, const ['motivation', '动机', '目标']),
        arc: _readString(item, const ['arc', '弧光', '成长弧光']),
        personality: _readString(item, const ['personality', '性格']),
        biography: _readString(item, const ['biography', '过往', '人物经历']),
        appearance: _readString(item, const ['appearance', '外貌']),
        currentState: _readString(item, const ['currentState', 'current_state', '当前状态']),
        arcPoints: _readString(item, const [
          'arcPoints',
          'arc_points',
          '按章行进',
          '行进表',
        ]),
        behaviorTags: _readStringList(item, const ['behaviorTags', 'behavior_tags', '行为标签']),
        aliases: _readStringList(item, const ['aliases', '别名']),
      ),
    );
  }
  return drafts;
}

/// 解析伏笔台账 JSON。
List<GeneratedForeshadowingDraft> parseForeshadowingPlanResponse(String raw) {
  final items = _extractList(raw, 'foreshadowings');
  final drafts = <GeneratedForeshadowingDraft>[];
  for (final item in items) {
    if (item is! Map) continue;
    final title = _readString(item, const ['title', '标题', '伏笔']);
    if (title.isEmpty) continue;
    drafts.add(
      GeneratedForeshadowingDraft(
        title: title,
        setup: _readString(item, const ['setup', '埋设']),
        payoff: _readString(item, const ['payoff', '回收']),
        status: _normalizeChoice(
          _readString(item, const ['status', '状态']),
          foreshadowingStatuses,
          fallback: foreshadowingStatusPending,
        ),
        setupChapterRef: _readString(
          item,
          const ['setupChapter', 'setup_chapter', '埋设章节'],
        ),
        payoffChapterRef: _readString(
          item,
          const ['payoffChapter', 'payoff_chapter', '回收章节'],
        ),
      ),
    );
  }
  return drafts;
}

/// 解析素材卡片 JSON。
List<GeneratedMaterialDraft> parseMaterialCardsResponse(String raw) {
  final items = _extractList(raw, 'materials');
  final drafts = <GeneratedMaterialDraft>[];
  for (final item in items) {
    if (item is! Map) continue;
    final title = _readString(item, const ['title', '标题']);
    final content = _readString(item, const ['content', '正文', '内容']);
    if (title.isEmpty || content.isEmpty) continue;
    drafts.add(
      GeneratedMaterialDraft(
        title: title,
        content: content,
        category: _readString(item, const ['category', '分类']),
      ),
    );
  }
  return drafts;
}

/// 把「第 N 章」或章节标题映射成真实章节 id；映射不上就留空，不做猜测性写入。
String? _resolveChapterRef(String ref, List<Chapter> chapters) {
  final text = ref.trim();
  if (text.isEmpty) return null;
  final chaptersOnly = chapters.where((chapter) => chapter.isChapter).toList()
    ..sort((a, b) => a.siblingOrder.compareTo(b.siblingOrder));
  final number = RegExp(r'(\d+)').firstMatch(text)?.group(1);
  if (number != null) {
    final index = int.tryParse(number);
    if (index != null && index >= 1 && index <= chaptersOnly.length) {
      return chaptersOnly[index - 1].id;
    }
  }
  for (final chapter in chaptersOnly) {
    final title = chapter.title?.trim() ?? '';
    if (title.isNotEmpty && (text.contains(title) || title.contains(text))) {
      return chapter.id;
    }
  }
  return null;
}

Future<String> _requestDetached({
  required AiClient aiClient,
  required String system,
  required String user,
  required String label,
  AgentCancellationToken? cancellation,
  required Duration timeout,
}) async {
  try {
    final response = await aiClient.chatCompletionDetachedResponse(
      <AiMessage>[
        AiMessage.system(id: 'lib_gen_system', content: system),
        AiMessage.user(id: 'lib_gen_user', content: user),
      ],
      timeout: timeout,
      cancellation: cancellation,
    );
    return response.text;
  } on AiLibraryGenerationException {
    rethrow;
  } catch (error) {
    throw AiLibraryGenerationException('$label生成请求失败：${describeGenerationError(error)}');
  }
}

/// 取出模型给的条目数组：优先顶层 `{key: [...]}`，否则接受顶层就是数组的返回。
List<dynamic> _extractList(String raw, String key) {
  final text = raw.trim();
  if (text.isEmpty) return const <dynamic>[];
  final decoded = tryExtractJson(text);
  if (decoded is List) return decoded;
  if (decoded is Map) {
    final value = decoded[key];
    if (value is List) return value;
    for (final entry in decoded.values) {
      if (entry is List) return entry;
    }
  }
  return const <dynamic>[];
}

String _readString(Map item, List<String> keys) {
  for (final key in keys) {
    final value = item[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is num) return value.toString();
  }
  return '';
}

List<String> _readStringList(Map item, List<String> keys) {
  for (final key in keys) {
    final value = item[key];
    if (value is List) {
      return value
          .whereType<String>()
          .map((entry) => entry.trim())
          .where((entry) => entry.isNotEmpty)
          .take(12)
          .toList();
    }
    if (value is String && value.trim().isNotEmpty) {
      return value
          .split(RegExp(r'[、,，;；/]'))
          .map((entry) => entry.trim())
          .where((entry) => entry.isNotEmpty)
          .take(12)
          .toList();
    }
  }
  return const <String>[];
}

/// 模型偶尔会返回中文标签或大小写不一致的枚举值，映射回库里的合法值。
String _normalizeChoice(String value, List<String> allowed, {required String fallback}) {
  final text = value.trim().toLowerCase();
  if (text.isEmpty) return fallback;
  for (final option in allowed) {
    if (text == option.toLowerCase()) return option;
  }
  for (final option in allowed) {
    if (text.contains(option.toLowerCase())) return option;
  }
  return fallback;
}

String _titlesOrNone(Iterable<String> titles) {
  final list = titles.map((title) => title.trim()).where((t) => t.isNotEmpty).toList();
  return list.isEmpty ? '（无）' : list.take(40).join('、');
}

String _clip(String value, int limit) {
  if (value.length <= limit) return value;
  return '${value.substring(0, limit)}…';
}

String describeGenerationError(Object error) {
  if (error is FormatException) return error.message;
  if (error is TimeoutException) return '请求超时';
  if (error is AiLibraryGenerationException) return error.message;
  final text = error.toString();
  // AI 网关异常（如 ApiException）自带类名前缀与 (status/type/code) 技术
  // 尾巴，对用户只留消息本体。
  var message = text.replaceFirst(
    RegExp(r'^[A-Za-z$][A-Za-z0-9_$]*(?:Error|Exception):\s*'),
    '',
  );
  message = message.replaceFirst(RegExp(r'\s*\(\s*status:[^)]*\)\s*$'), '');
  message = message.trim();
  return message.isEmpty ? text : message;
}
