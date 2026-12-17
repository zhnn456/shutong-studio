// 职责: 文风 DNA 存储与注入入口 — 样文/AI 画像摘要的 app_state 读写，把样文经本地统计渲染成写章注入段（V2）。
// 关联文件:
//   lib/shared/services/novel_style_analyzer.dart（V2 注入段的统计与渲染）
//   lib/shared/services/novel_style_check.dart（写后体检复用同一份 StyleProfile）
//   lib/shared/services/chapter_briefing_context.dart（写章/排章上下文里注入这段特征）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（概览上的「文风」入口与样文对话框）
//
// 为什么用代码算而不是让模型"感受"：
//   让模型自己总结文风，总结出来的永远是"细腻、有张力"这类空话，落不到句子上。
//   V2 起改为调用 analyzeStyleSample 产出量化档案，再由 renderStyleInjection 渲染，
//   样文原文只保留一小段片段作腔调示范，其余预算让给可执行的统计约束。
import 'dart:convert';

import '../database/app_database.dart';
import 'novel_style_analyzer.dart';

const String novelStyleKeyPrefix = 'novel_style_';

String novelStyleStorageKey(String novelId) => '$novelStyleKeyPrefix$novelId';

/// AI 深度画像的存储键（值是 StyleAiProfile 的 JSON，见 novel_style_ai_profile.dart）。
const String novelStyleProfileKeyPrefix = 'novel_style_profile_';

String novelStyleProfileStorageKey(String novelId) =>
    '$novelStyleProfileKeyPrefix$novelId';

/// 样文输入上限：统计仍按全文做，注入段另有 styleInjectionMaxCharacters 预算，不会挤占写章上下文。
const int styleSampleMaxCharacters = 8000;

/// V2 注入段末尾附带的样文片段长度上限（预算不足时先裁它）。
const int styleSnippetMaxCharacters = 600;

Future<String?> readNovelStyle(AppDatabase database, String novelId) async {
  final raw = await database.appStateDao.get(novelStyleStorageKey(novelId));
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  return raw;
}

Future<void> writeNovelStyle(
  AppDatabase database,
  String novelId,
  String sample,
) async {
  await database.appStateDao.set(
    key: novelStyleStorageKey(novelId),
    value: sample.trim(),
  );
}

/// 读 AI 深度画像存档（未采纳过为 null；解析由 decodeStyleAiProfile 负责）。
Future<String?> readNovelStyleProfile(AppDatabase database, String novelId) async {
  final raw = await database.appStateDao.get(
    novelStyleProfileStorageKey(novelId),
  );
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  return raw;
}

/// 写 AI 深度画像存档；传 null 表示清除（作者说「不要这份画像了」）。
Future<void> writeNovelStyleProfile(
  AppDatabase database,
  String novelId,
  String? summary,
) async {
  final key = novelStyleProfileStorageKey(novelId);
  final text = (summary ?? '').trim();
  if (text.isEmpty) {
    await database.appStateDao.remove(key);
    return;
  }
  await database.appStateDao.set(key: key, value: text);
}

/// V2 注入段：本地统计约束（renderStyleInjection）+ 样文片段，总长受 styleInjectionMaxCharacters 约束。
///
/// 超预算时先裁样文片段，片段裁光仍超才截断统计部分；样文不足 300 字（tooShort）返回空串不注入。
/// [aiProfileSummary] / [aiProfileBans] 来自已采纳的 AI 深度画像存档：前者并进「补充画像」行，
/// 后者与本地避用词去重合并（上限由 renderStyleInjection 统一控制）。
String novelStylePromptSectionV2(
  String? sample, {
  String? aiProfileSummary,
  List<String>? aiProfileBans,
}) {
  final text = (sample ?? '').trim();
  if (text.isEmpty) {
    return '';
  }
  final profile = analyzeStyleSample(text);
  final injection = renderStyleInjection(
    profile,
    extraGuidance: aiProfileSummary,
    extraAvoidPhrases: aiProfileBans,
  );
  if (injection.isEmpty) {
    return '';
  }
  if (injection.length >= styleInjectionMaxCharacters) {
    return _clipRunes(injection, styleInjectionMaxCharacters);
  }
  const header = '\n\n## 样文片段（腔调参照，不必复刻内容）\n';
  final budgetForSnippet =
      styleInjectionMaxCharacters - injection.length - header.length;
  if (budgetForSnippet <= 0) {
    return injection;
  }
  final snippetLimit = budgetForSnippet < styleSnippetMaxCharacters
      ? budgetForSnippet
      : styleSnippetMaxCharacters;
  final snippet = _clipRunes(text, snippetLimit);
  if (snippet.isEmpty) {
    return injection;
  }
  return '$injection$header$snippet';
}

String _clipRunes(String text, int limit) {
  if (limit <= 0) {
    return '';
  }
  final runes = text.runes.toList();
  if (runes.length <= limit) {
    return text;
  }
  return String.fromCharCodes(runes.take(limit));
}

/// 旧版注入段：直接把样文原文塞进「## 文风」。保留以对齐上游 looplj/reveric，
/// 新代码一律用 [novelStylePromptSectionV2]。
String novelStylePromptSection(String? sample) {
  final text = (sample ?? '').trim();
  if (text.isEmpty) {
    return '';
  }
  final clipped = text.length > styleSampleMaxCharacters
      ? text.substring(0, styleSampleMaxCharacters)
      : text;
  final stats = _computeStyleStats(clipped);
  return '## 文风（照这个腔调写，不要换成别的语气）\n'
      '${stats.join('；')}\n'
      '样文节选：\n$clipped';
}

List<String> _computeStyleStats(String text) {
  final stats = <String>[];
  final sentences = text
      .split(RegExp(r'[。！？…]+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
  if (sentences.isNotEmpty) {
    final total = sentences.fold<int>(0, (sum, item) => sum + item.length);
    final avg = total / sentences.length;
    final longest = sentences.reduce(
      (a, b) => a.length >= b.length ? a : b,
    ).length;
    stats.add('平均句长 ${avg.toStringAsFixed(1)} 字（最长 $longest 字）');
  }

  final paragraphs = text
      .split(RegExp(r'\n+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
  if (paragraphs.isNotEmpty) {
    final total = paragraphs.fold<int>(0, (sum, item) => sum + item.length);
    stats.add('平均段长 ${(total / paragraphs.length).toStringAsFixed(0)} 字');
    stats.add('共 ${paragraphs.length} 段');
  }

  final dialogueMarks = RegExp(r'[「“"]').allMatches(text).length;
  if (text.isNotEmpty) {
    final ratio = dialogueMarks * 100 / text.length;
    stats.add('对白标记密度 ${ratio.toStringAsFixed(1)}%');
  }

  final flavor = <String>[];
  for (final phrase in _aiFlavorPhrases) {
    final count = phrase.allMatches(text).length;
    if (count > 0) {
      flavor.add('$phrase×$count');
    }
  }
  stats.add(
    flavor.isEmpty
        ? '未出现常见 AI 味套话'
        : '注意避免复现这些高频词：${flavor.join('、')}',
  );
  return stats;
}

/// 常见的"AI 味"套话，出现频率高说明腔调不是人写的。
const List<String> _aiFlavorPhrases = [
  '不禁',
  '仿佛',
  '似乎',
  '这一刻',
  '心中涌起',
  '一股暖流',
  '深吸一口气',
  '嘴角勾起',
  '意味深长',
  '空气仿佛凝固',
];

// ── 章节自动体检记录（app_state，不建表）──────────────────────────────

/// 自动体检结果的存储键前缀，完整键为 `style_check_<novelId>_<chapterId>`。
const String styleCheckRecordKeyPrefix = 'style_check_';

String styleCheckRecordStorageKey(String novelId, String chapterId) =>
    '$styleCheckRecordKeyPrefix$novelId' '_$chapterId';

/// 徽章阈值：低于它才在章节头部挂徽章，达到就只给一次轻提示。
const int styleCheckBadgeThreshold = 80;

/// 一次自动体检留下的最小记录。
///
/// 只存分数、分档和时间：正文改完就会重算，没必要把整份报告塞进 app_state。
class ChapterStyleCheckRecord {
  const ChapterStyleCheckRecord({
    required this.score,
    required this.band,
    required this.at,
  });

  final int score;

  /// 'close' / 'slight' / 'far'，与 StyleCheckBand 的 name 对齐。
  final String band;
  final DateTime at;

  bool get needsBadge => score < styleCheckBadgeThreshold;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'score': score,
      'band': band,
      'at': at.toIso8601String(),
    };
  }

  /// 纯解析：键缺失、类型不对、时间不可读都返回 null，调用方当作「没有记录」。
  static ChapterStyleCheckRecord? tryParse(String? raw) {
    final text = (raw ?? '').trim();
    if (text.isEmpty) {
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) {
      return null;
    }
    final score = decoded['score'];
    final band = decoded['band'];
    final at = decoded['at'];
    if (score is! num || band is! String) {
      return null;
    }
    final time = at is String ? DateTime.tryParse(at) : null;
    return ChapterStyleCheckRecord(
      score: score.round().clamp(0, 100),
      band: band,
      at: time ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// 读某章的上一次自动体检；读不到或解析失败一律返回 null（等价于「没体检过」）。
Future<ChapterStyleCheckRecord?> readChapterStyleCheckRecord(
  AppDatabase database,
  String novelId,
  String chapterId,
) async {
  final raw = await database.appStateDao.get(
    styleCheckRecordStorageKey(novelId, chapterId),
  );
  return ChapterStyleCheckRecord.tryParse(raw);
}

/// 写自动体检记录；传 null 表示删除该键。
Future<void> writeChapterStyleCheckRecord(
  AppDatabase database,
  String novelId,
  String chapterId, {
  ChapterStyleCheckRecord? record,
}) async {
  final key = styleCheckRecordStorageKey(novelId, chapterId);
  if (record == null) {
    await database.appStateDao.remove(key);
    return;
  }
  await database.appStateDao.set(key: key, value: jsonEncode(record.toJson()));
}
