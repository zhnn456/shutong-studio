// 职责: 本地文风统计 — 从作者样文算出句长/段长/对白/标点/口癖等可量化档案（StyleProfile），并渲染写章注入段。
// 关联文件:
//   lib/shared/services/novel_style_lexicon.dart
//   lib/shared/services/novel_style_check.dart
//   lib/shared/services/novel_style.dart
// 说明: 全部本地计算，不发网络请求；产出结构稳定，供注入、体检、UI 预览三方复用。
import 'novel_style_lexicon.dart';

/// 样文可信度分档：不足 300 字不注入；≥2000 字为充分。
enum StyleConfidenceTier { tooShort, usable, strong }

/// 引号样式偏好，用于「标点习惯」对比。
enum StyleQuotePreference { curly, corner, straight, mixed, none }

const int styleTierUsableMinCharacters = 300;
const int styleTierStrongMinCharacters = 2000;

/// 注入清单里避用词的上限：本地统计与 AI 画像合并后截断，词一多模型就会绕着写。
const int styleAvoidPhraseMax = 10;

/// 一份样文的量化结果。所有数值按“去除空白后的字符数”口径统计。
class StyleMetrics {
  const StyleMetrics({
    required this.charCount,
    required this.sentenceCount,
    required this.avgSentenceLength,
    required this.medianSentenceLength,
    required this.shortSentenceRatio,
    required this.paragraphCount,
    required this.avgParagraphLength,
    required this.longParagraphRatio,
    required this.dialogueCharRatio,
    required this.ellipsisPerKilo,
    required this.exclamationPerKilo,
    required this.dunCommaPerKilo,
    required this.quotePreference,
    required this.signatureBigrams,
    required this.flavorCounts,
  });

  final int charCount;
  final int sentenceCount;

  /// 平均句长（字/句），以 。！？… 断句。
  final double avgSentenceLength;

  /// 句长中位数，比平均值更抗长句拉偏。
  final double medianSentenceLength;

  /// ≤8 字短句占全部句子的比例（0–1）。
  final double shortSentenceRatio;

  final int paragraphCount;
  final double avgParagraphLength;

  /// >200 字的长段占比（0–1）。
  final double longParagraphRatio;

  /// 引号内字符占全部字符的比例（0–1）。
  final double dialogueCharRatio;

  /// 每千字出现次数。
  final double ellipsisPerKilo;
  final double exclamationPerKilo;
  final double dunCommaPerKilo;

  final StyleQuotePreference quotePreference;

  /// 叙述文本里重复出现的二字口癖（出现 ≥3 次），按频次降序，最多 6 个。
  final List<String> signatureBigrams;

  /// AI 味规则 id → 样文中的出现次数（只记 >0 的）。
  final Map<String, int> flavorCounts;
}

/// 文风档案：统计 + 分档 + 注入用清单。tooShort 时只带统计，不带清单。
class StyleProfile {
  const StyleProfile({
    required this.metrics,
    required this.tier,
    required this.avoidPhrases,
    required this.exemptPhrases,
  });

  final StyleMetrics metrics;
  final StyleConfidenceTier tier;

  /// 建议避用的 AI 味词（高危表中样文未出现的）。
  final List<String> avoidPhrases;

  /// 作者口癖（高危词在样文出现 ≥2 次，视为习惯，体检豁免）。
  final List<String> exemptPhrases;

  bool get injectable => tier != StyleConfidenceTier.tooShort;
}

final RegExp _sentenceSplit = RegExp(r'[。！？…]+');
final RegExp _ellipsis = RegExp(r'…+');
final RegExp _dialogueCn = RegExp(r'「[^」]*」|“[^”]*”|"[^"]*"');
final RegExp _dialogueCorner = RegExp(r'「[^」]*」');
final RegExp _dialogueCurly = RegExp(r'“[^”]*”');
final RegExp _dialogueStraight = RegExp(r'"[^"]*"');
final RegExp _cjk = RegExp(r'[\u4e00-\u9fff]');

/// 二字口癖统计时忽略的功能字开头/结尾。
const String _bigramStopChars = '的了是在和与不有就都也你我他她它们这那就还很被把向从着过又才各每以之于';

/// 对样文做全量本地统计并分档。空文本返回 tooShort 档案（不抛异常）。
StyleProfile analyzeStyleSample(String sample) {
  final text = sample.trim();
  final metrics = _computeMetrics(text);
  final tier = metrics.charCount < styleTierUsableMinCharacters
      ? StyleConfidenceTier.tooShort
      : (metrics.charCount >= styleTierStrongMinCharacters
            ? StyleConfidenceTier.strong
            : StyleConfidenceTier.usable);

  final exempt = <String>[];
  final avoid = <String>[];
  for (final phrase in styleHighRiskPhrases) {
    final count = metrics.flavorCounts[phrase] ?? _countLiteral(text, phrase);
    if (count >= 2) {
      exempt.add(phrase);
    } else if (count == 0) {
      avoid.add(phrase);
    }
  }
  return StyleProfile(
    metrics: metrics,
    tier: tier,
    avoidPhrases: avoid.length > 10 ? avoid.sublist(0, 10) : avoid,
    exemptPhrases: exempt,
  );
}

StyleMetrics _computeMetrics(String text) {
  final noSpace = text.replaceAll(RegExp(r'\s+'), '');
  final charCount = noSpace.length;

  final sentences = text
      .split(_sentenceSplit)
      .map((item) => item.replaceAll(RegExp(r'\s+'), ''))
      .where((item) => item.isNotEmpty)
      .toList();
  final lengths = sentences.map((item) => item.length).toList();
  final avgSentence = lengths.isEmpty
      ? 0.0
      : lengths.reduce((a, b) => a + b) / lengths.length;
  final sorted = lengths.toList()..sort();
  final medianSentence = sorted.isEmpty
      ? 0.0
      : (sorted.length.isOdd
            ? sorted[sorted.length ~/ 2].toDouble()
            : (sorted[sorted.length ~/ 2 - 1] + sorted[sorted.length ~/ 2]) /
                  2.0);
  final shortRatio = lengths.isEmpty
      ? 0.0
      : lengths.where((item) => item <= 8).length / lengths.length;

  final paragraphs = text
      .split(RegExp(r'\n+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
  final paraLengths = paragraphs
      .map((item) => item.replaceAll(RegExp(r'\s+'), '').length)
      .toList();
  final avgParagraph = paraLengths.isEmpty
      ? 0.0
      : paraLengths.reduce((a, b) => a + b) / paraLengths.length;
  final longParaRatio = paraLengths.isEmpty
      ? 0.0
      : paraLengths.where((item) => item > 200).length / paraLengths.length;

  final dialogueChars = _dialogueCn
      .allMatches(text)
      .fold<int>(0, (sum, m) => sum + m.group(0)!.length);
  final dialogueRatio = charCount == 0 ? 0.0 : dialogueChars / charCount;

  final ellipsis = _ellipsis.allMatches(text).length;
  final exclamation = '！'.allMatches(text).length;
  final dunComma = '、'.allMatches(text).length;

  return StyleMetrics(
    charCount: charCount,
    sentenceCount: sentences.length,
    avgSentenceLength: avgSentence,
    medianSentenceLength: medianSentence,
    shortSentenceRatio: shortRatio,
    paragraphCount: paragraphs.length,
    avgParagraphLength: avgParagraph,
    longParagraphRatio: longParaRatio,
    dialogueCharRatio: dialogueRatio,
    ellipsisPerKilo: charCount == 0 ? 0.0 : ellipsis * 1000 / charCount,
    exclamationPerKilo: charCount == 0 ? 0.0 : exclamation * 1000 / charCount,
    dunCommaPerKilo: charCount == 0 ? 0.0 : dunComma * 1000 / charCount,
    quotePreference: _detectQuotePreference(text),
    signatureBigrams: _signatureBigrams(text),
    flavorCounts: _flavorCounts(text),
  );
}

StyleQuotePreference _detectQuotePreference(String text) {
  final corner = _dialogueCorner.allMatches(text).length;
  final curly = _dialogueCurly.allMatches(text).length;
  final straight = _dialogueStraight.allMatches(text).length;
  final entries = <String, int>{'corner': corner, 'curly': curly, 'straight': straight}
    ..removeWhere((_, v) => v == 0);
  if (entries.isEmpty) {
    return StyleQuotePreference.none;
  }
  final maxCount = entries.values.reduce((a, b) => a > b ? a : b);
  final winners = entries.entries.where((e) => e.value == maxCount).toList();
  if (winners.length > 1) {
    return StyleQuotePreference.mixed;
  }
  switch (winners.single.key) {
    case 'corner':
      return StyleQuotePreference.corner;
    case 'curly':
      return StyleQuotePreference.curly;
    default:
      return StyleQuotePreference.straight;
  }
}

List<String> _signatureBigrams(String text) {
  // 只统计叙述部分，对白里的口语重复不算作者口癖。
  final narration = text.replaceAll(_dialogueCn, '');
  final counts = <String, int>{};
  final chars = _cjk.allMatches(narration).map((m) => m.group(0)!).toList();
  for (var i = 0; i + 1 < chars.length; i++) {
    final a = chars[i];
    final b = chars[i + 1];
    if (_bigramStopChars.contains(a) || _bigramStopChars.contains(b)) {
      continue;
    }
    final gram = '$a$b';
    counts[gram] = (counts[gram] ?? 0) + 1;
  }
  final ranked = counts.entries.where((e) => e.value >= 3).toList()
    ..sort((x, y) {
      final byCount = y.value.compareTo(x.value);
      return byCount != 0 ? byCount : x.key.compareTo(y.key);
    });
  return ranked.take(6).map((e) => e.key).toList();
}

Map<String, int> _flavorCounts(String text) {
  final result = <String, int>{};
  for (final rule in styleFlavorRules) {
    final count = rule.countIn(text);
    if (count > 0) {
      result[rule.id] = count;
    }
  }
  for (final phrase in styleHighRiskPhrases) {
    final count = _countLiteral(text, phrase);
    if (count > 0) {
      result[phrase] = (result[phrase] ?? 0) + count;
    }
  }
  return result;
}

int _countLiteral(String text, String phrase) {
  if (phrase.isEmpty) {
    return 0;
  }
  var count = 0;
  var index = text.indexOf(phrase);
  while (index >= 0) {
    count++;
    index = text.indexOf(phrase, index + phrase.length);
  }
  return count;
}

/// 注入预算：文风段最多占用上下文字符数，从后往前裁，不挤占其他节。
const int styleInjectionMaxCharacters = 2800;

/// 渲染「## 文风」注入段。tooShort 或空样文返回空串（不注入）。
String renderStyleInjection(
  StyleProfile profile, {
  int maxCharacters = styleInjectionMaxCharacters,
  String? extraGuidance,
  List<String>? extraAvoidPhrases,
}) {
  if (!profile.injectable) {
    return '';
  }
  final m = profile.metrics;
  // 画像给的避用词并进同一条清单：先去重再截上限，堆太多禁词只会让模型为绕词而扭曲句子。
  final avoid = <String>[];
  final avoidSeen = <String>{};
  for (final phrase in <String>[
    ...profile.avoidPhrases,
    ...?extraAvoidPhrases,
  ]) {
    final trimmed = phrase.trim();
    if (trimmed.isEmpty || !avoidSeen.add(trimmed)) {
      continue;
    }
    avoid.add(trimmed);
    if (avoid.length >= styleAvoidPhraseMax) {
      break;
    }
  }
  final buffer = StringBuffer();
  buffer.writeln('## 文风（依据作者样文本地统计，照这个腔调写，不要换成别的语气）');
  buffer.writeln(
    '- 句子：平均 ${m.avgSentenceLength.toStringAsFixed(1)} 字/句，中位数 ${m.medianSentenceLength.toStringAsFixed(0)}；≤8 字短句占 ${(m.shortSentenceRatio * 100).toStringAsFixed(0)}%，长句用逗号串接，别堆定语。',
  );
  buffer.writeln(
    '- 段落：平均 ${m.avgParagraphLength.toStringAsFixed(0)} 字/段，段末以动作或环境收束，不做总结升华。',
  );
  buffer.writeln(
    '- 对白：引号内文本约 ${(m.dialogueCharRatio * 100).toStringAsFixed(0)}%，短促，信息从对话里漏出而不是旁白交代。',
  );
  buffer.writeln(
    '- 标点：省略号 ${m.ellipsisPerKilo.toStringAsFixed(1)} 次/千字（用于停顿），感叹号 ${m.exclamationPerKilo.toStringAsFixed(1)} 次/千字，顿号 ${m.dunCommaPerKilo.toStringAsFixed(1)} 次/千字；引号样式：${_quoteLabel(m.quotePreference)}。',
  );
  if (avoid.isNotEmpty) {
    final mergedExtra =
        extraAvoidPhrases != null &&
        extraAvoidPhrases.any((phrase) => phrase.trim().isNotEmpty);
    buffer.writeln(
      '- 尽量避用：${avoid.join(' / ')}'
      '（${mergedExtra ? '样文里不见这些说法，深度画像也判定它们出戏' : '样文中没有出现，出现即出戏'}）。',
    );
  }
  if (profile.exemptPhrases.isNotEmpty) {
    buffer.writeln('- 作者口癖，保留勿改：${profile.exemptPhrases.join('、')}。');
  }
  if (m.signatureBigrams.isNotEmpty) {
    buffer.writeln('- 常见复现词头：${m.signatureBigrams.join('、')}（自然沿用即可，勿刻意堆叠）。');
  }
  if (extraGuidance != null && extraGuidance.trim().isNotEmpty) {
    buffer.writeln('- 补充画像：${extraGuidance.trim()}');
  }
  final out = buffer.toString().trimRight();
  return out.length > maxCharacters ? out.substring(0, maxCharacters) : out;
}

String _quoteLabel(StyleQuotePreference pref) {
  switch (pref) {
    case StyleQuotePreference.corner:
      return '「」';
    case StyleQuotePreference.curly:
      return '“”';
    case StyleQuotePreference.straight:
      return '英文直引号';
    case StyleQuotePreference.mixed:
      return '混用';
    case StyleQuotePreference.none:
      return '样文无对白';
  }
}
