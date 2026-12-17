// 职责: 写后文风体检 — 拿章节正文与 StyleProfile 做五维对比，产出 0–100 分、分档和带段落定位的结构化问题清单（纯本地，不改正文）。
// 关联文件:
//   lib/shared/services/novel_style_analyzer.dart
//   lib/shared/services/novel_style_lexicon.dart
//   lib/desktop/widgets/workspace/style_check_dialog.dart
// 说明: 本文件只产出数据（枚举 + 数值 + 段落序号），一切用户可见文案由 UI 层按 LocaleKeys 本地化，
//   避免服务层拼中文句子导致双语缺漏。

import 'novel_style_analyzer.dart';
import 'novel_style_lexicon.dart';

/// 体检五维。权重合计 100。
enum StyleCheckDimension {
  sentenceRhythm,
  paragraphRhythm,
  dialogueDensity,
  punctuationHabit,
  aiFlavor,
}

const Map<StyleCheckDimension, int> styleCheckDimensionWeights =
    <StyleCheckDimension, int>{
      StyleCheckDimension.sentenceRhythm: 30,
      StyleCheckDimension.paragraphRhythm: 15,
      StyleCheckDimension.dialogueDensity: 15,
      StyleCheckDimension.punctuationHabit: 15,
      StyleCheckDimension.aiFlavor: 25,
    };

/// 分档：≥80 接近样文，60–79 略有偏差，<60 偏离明显。
enum StyleCheckBand { close, slight, far }

enum StyleFindingSeverity { hint, suggestion, major }

/// 问题类型；dimension 类问题直接给出偏离维度。
enum StyleFindingKind {
  dimension,
  flavorPhrase,
  longSentence,
  longParagraph,
  quoteStyle,
}

class StyleFinding {
  const StyleFinding({
    required this.kind,
    required this.severity,
    this.dimension,
    this.flavorRuleId,
    this.phrase,
    this.paragraphIndex = 0,
    this.occurrences = 0,
    this.sampleValue,
    this.proseValue,
  });

  final StyleFindingKind kind;
  final StyleFindingSeverity severity;
  final StyleCheckDimension? dimension;

  /// kind=flavorPhrase 时的规则 id / 词面。
  final String? flavorRuleId;
  final String? phrase;

  /// 1 起始的段落序号；0 表示全篇性结论，不做定位。
  final int paragraphIndex;
  final int occurrences;

  /// 展示用的样文/正文指标值（可空，dimension 之外可能没有）。
  final double? sampleValue;
  final double? proseValue;
}

class StyleDimensionScore {
  const StyleDimensionScore({
    required this.dimension,
    required this.weight,
    required this.deviation,
    required this.score,
  });

  final StyleCheckDimension dimension;
  final int weight;

  /// 0–1，0 = 与样文一致。
  final double deviation;

  /// 该维度得分（≤weight）。
  final double score;
}

class StyleCheckResult {
  const StyleCheckResult({
    required this.sampleTooShort,
    required this.proseEmpty,
    this.score,
    this.band,
    this.dimensions = const <StyleDimensionScore>[],
    this.findings = const <StyleFinding>[],
    this.exemptedPhrases = const <String>[],
    this.proseMetrics,
  });

  /// 样文 <300 字时无法体检。
  final bool sampleTooShort;
  final bool proseEmpty;
  final int? score;
  final StyleCheckBand? band;
  final List<StyleDimensionScore> dimensions;
  final List<StyleFinding> findings;
  final List<String> exemptedPhrases;

  /// 正文一侧的统计，UI 画五维对比条要用。
  final StyleMetrics? proseMetrics;

  bool get hasScore => score != null;
}

/// 取第 [paragraphIndex] 段（1 起始）正文在 [text] 里的起始字符偏移，供
/// 「定位到原文」落光标用。分段口径与 [runStyleCheck] 完全一致：按 `\n+` 切开、
/// trim 后非空的才算一段。段落号越界或该段是空文本时返回 null。
int? styleParagraphOffset(String text, int paragraphIndex) {
  if (paragraphIndex < 1 || text.trim().isEmpty) {
    return null;
  }
  final separator = RegExp(r'\n+');
  var cursor = 0;
  var ordinal = 0;
  for (final match in separator.allMatches(text)) {
    final offset = _segmentOffset(text, cursor, match.start);
    if (offset != null) {
      ordinal += 1;
      if (ordinal == paragraphIndex) {
        return offset;
      }
    }
    cursor = match.end;
  }
  // 末段后面没有换行符，循环里取不到，单独收尾。
  final tail = _segmentOffset(text, cursor, text.length);
  if (tail != null && ordinal + 1 == paragraphIndex) {
    return tail;
  }
  return null;
}

/// 原始片段 trim 后非空才算一段；返回该段第一个实义字符的下标。
int? _segmentOffset(String text, int start, int end) {
  final segment = text.substring(start, end);
  final trimmed = segment.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  // 段首可能夹着空格/制表符，光标要落在正文上而不是空白上。
  return start + segment.indexOf(trimmed);
}

/// 入口：纯函数，同步执行（5000 字正文 <10ms 量级）。
StyleCheckResult runStyleCheck({
  required StyleProfile profile,
  required String chapterText,
}) {
  final text = chapterText.trim();
  if (text.isEmpty) {
    return const StyleCheckResult(sampleTooShort: false, proseEmpty: true);
  }
  if (!profile.injectable) {
    return StyleCheckResult(
      sampleTooShort: true,
      proseEmpty: false,
      exemptedPhrases: profile.exemptPhrases,
    );
  }
  final prose = analyzeStyleSample(text).metrics;
  final sample = profile.metrics;

  // ── 五维偏离 ──
  final sentenceDev = _clampedSum(<double>[
    _relDiff(prose.avgSentenceLength, sample.avgSentenceLength) * 0.6,
    (prose.shortSentenceRatio - sample.shortSentenceRatio).abs() * 0.4,
  ]);
  final paragraphDev = _clampedSum(<double>[
    _relDiff(prose.avgParagraphLength, sample.avgParagraphLength) * 0.5,
    (prose.longParagraphRatio - sample.longParagraphRatio).abs() * 0.5,
  ]);
  final dialogueDev = _clampedSum(<double>[
    (prose.dialogueCharRatio - sample.dialogueCharRatio).abs() /
        (sample.dialogueCharRatio > 0.15 ? sample.dialogueCharRatio : 0.15),
  ]);
  final punctParts = <double>[
    _relDiff(prose.ellipsisPerKilo, sample.ellipsisPerKilo) * 0.5,
    _relDiff(prose.exclamationPerKilo, sample.exclamationPerKilo) * 0.25,
  ];
  if (sample.quotePreference != StyleQuotePreference.none &&
      prose.quotePreference != StyleQuotePreference.none &&
      sample.quotePreference != prose.quotePreference) {
    punctParts.add(0.25);
  }
  final punctDev = _clampedSum(punctParts);

  final flavor = _flavorDeviation(profile, text, prose.charCount);

  final deviations = <StyleCheckDimension, double>{
    StyleCheckDimension.sentenceRhythm: sentenceDev,
    StyleCheckDimension.paragraphRhythm: paragraphDev,
    StyleCheckDimension.dialogueDensity: dialogueDev,
    StyleCheckDimension.punctuationHabit: punctDev,
    StyleCheckDimension.aiFlavor: flavor.deviation,
  };

  final dimensions = <StyleDimensionScore>[];
  var total = 0.0;
  for (final entry in deviations.entries) {
    final weight = styleCheckDimensionWeights[entry.key]!.toDouble();
    // 完全一致拿满权重；完全偏离保底 15%，避免“0 分”这种打击性输出。
    final score = weight * (1 - entry.value * 0.85);
    total += score;
    dimensions.add(
      StyleDimensionScore(
        dimension: entry.key,
        weight: styleCheckDimensionWeights[entry.key]!,
        deviation: entry.value,
        score: score,
      ),
    );
  }

  final score = total.round().clamp(0, 100);
  final band = score >= 80
      ? StyleCheckBand.close
      : (score >= 60 ? StyleCheckBand.slight : StyleCheckBand.far);

  // ── 问题清单 ──
  final findings = <StyleFinding>[];
  for (final d in dimensions) {
    final ratio = d.deviation;
    if (ratio >= 0.55) {
      findings.add(
        StyleFinding(
          kind: StyleFindingKind.dimension,
          severity: StyleFindingSeverity.major,
          dimension: d.dimension,
        ),
      );
    } else if (ratio >= 0.35) {
      findings.add(
        StyleFinding(
          kind: StyleFindingKind.dimension,
          severity: StyleFindingSeverity.suggestion,
          dimension: d.dimension,
        ),
      );
    } else if (ratio >= 0.2) {
      findings.add(
        StyleFinding(
          kind: StyleFindingKind.dimension,
          severity: StyleFindingSeverity.hint,
          dimension: d.dimension,
        ),
      );
    }
  }

  // 长句定位：超过样文中位数 2.2 倍（且 ≥24 字）的句子所在段落。
  final longSentenceThreshold = sample.medianSentenceLength * 2.2;
  findings.addAll(
    _locateParagraphs(
      text,
      threshold: longSentenceThreshold < 24 ? 24 : longSentenceThreshold,
      kind: StyleFindingKind.longSentence,
      severity: StyleFindingSeverity.suggestion,
      measure: (paragraph) {
        var maxLen = 0;
        for (final s in paragraph.split(RegExp(r'[。！？…]+'))) {
          final len = s.replaceAll(RegExp(r'\s+'), '').length;
          if (len > maxLen) {
            maxLen = len;
          }
        }
        return maxLen.toDouble();
      },
      sampleValue: sample.medianSentenceLength,
      limit: 4,
    ),
  );

  // 长段定位：超过样文平均段长 2.5 倍（且 ≥200 字）。
  findings.addAll(
    _locateParagraphs(
      text,
      threshold: sample.avgParagraphLength * 2.5 < 200
          ? 200
          : sample.avgParagraphLength * 2.5,
      kind: StyleFindingKind.longParagraph,
      severity: StyleFindingSeverity.hint,
      measure: (paragraph) =>
          paragraph.replaceAll(RegExp(r'\s+'), '').length.toDouble(),
      sampleValue: sample.avgParagraphLength,
      limit: 3,
    ),
  );

  findings
    ..addAll(flavor.phraseFindings)
    ..sort(_compareFindings);

  return StyleCheckResult(
    sampleTooShort: false,
    proseEmpty: false,
    score: score,
    band: band,
    dimensions: dimensions,
    findings: findings.length > 12 ? findings.sublist(0, 12) : findings,
    exemptedPhrases: profile.exemptPhrases,
    proseMetrics: prose,
  );
}

class _FlavorOutcome {
  const _FlavorOutcome(this.deviation, this.phraseFindings, this.totalHits);
  final double deviation;
  final List<StyleFinding> phraseFindings;
  final int totalHits;
}

/// AI 味偏离：样文里出现 ≥2 次的规则视为作者口癖，整体豁免；
/// 正文命中密度按每千字折算，8 次/千字即满偏离。
_FlavorOutcome _flavorDeviation(
  StyleProfile profile,
  String text,
  int proseChars,
) {
  final sampleCounts = profile.metrics.flavorCounts;
  final exemptIds = <String>{
    for (final entry in sampleCounts.entries)
      if (entry.value >= 2) entry.key,
  };
  var total = 0;
  final perRule = <({String id, int count, int paragraph})>[];
  final paragraphs = text
      .split(RegExp(r'\n+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
  for (final rule in styleFlavorRules) {
    if (exemptIds.contains(rule.id)) {
      continue;
    }
    var count = 0;
    var firstParagraph = 0;
    for (var i = 0; i < paragraphs.length; i++) {
      final c = rule.countIn(paragraphs[i]);
      if (c > 0) {
        count += c;
        if (firstParagraph == 0) {
          firstParagraph = i + 1;
        }
      }
    }
    if (count > 0) {
      perRule.add((id: rule.id, count: count, paragraph: firstParagraph));
      total += count;
    }
  }
  final perKilo = proseChars == 0 ? 0.0 : total * 1000 / proseChars;
  final deviation = (perKilo / 8).clamp(0.0, 1.0);
  perRule.sort((a, b) => b.count.compareTo(a.count));
  final findings = perRule.take(6).map((r) {
    return StyleFinding(
      kind: StyleFindingKind.flavorPhrase,
      severity: r.count >= 3
          ? StyleFindingSeverity.major
          : StyleFindingSeverity.suggestion,
      dimension: StyleCheckDimension.aiFlavor,
      flavorRuleId: r.id,
      phrase: r.id,
      paragraphIndex: r.paragraph,
      occurrences: r.count,
    );
  }).toList();
  return _FlavorOutcome(deviation, findings, total);
}

List<StyleFinding> _locateParagraphs(
  String text, {
  required double threshold,
  required StyleFindingKind kind,
  required StyleFindingSeverity severity,
  required double Function(String paragraph) measure,
  required double sampleValue,
  required int limit,
}) {
  final paragraphs = text
      .split(RegExp(r'\n+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
  final hits = <StyleFinding>[];
  for (var i = 0; i < paragraphs.length && hits.length < limit; i++) {
    final value = measure(paragraphs[i]);
    if (value > threshold) {
      hits.add(
        StyleFinding(
          kind: kind,
          severity: severity,
          paragraphIndex: i + 1,
          sampleValue: sampleValue,
          proseValue: value,
        ),
      );
    }
  }
  return hits;
}

int _compareFindings(StyleFinding a, StyleFinding b) {
  final bySeverity = b.severity.index.compareTo(a.severity.index);
  if (bySeverity != 0) {
    return bySeverity;
  }
  return a.paragraphIndex - b.paragraphIndex;
}

double _relDiff(double value, double base) {
  if (base <= 0.0001) {
    return value > 0.0001 ? 1.0 : 0.0;
  }
  return ((value - base).abs() / base).clamp(0.0, 1.0);
}

double _clampedSum(List<double> parts) {
  var sum = 0.0;
  for (final p in parts) {
    sum += p;
  }
  return sum.clamp(0.0, 1.0);
}
