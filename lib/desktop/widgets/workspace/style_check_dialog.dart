// 职责: 文风体检对话框 — 评分环、五维对比条、问题清单、豁免说明与纯文本报告复制；纯展示层，数据由 runStyleCheck 产出。
// 关联文件:
//   lib/shared/services/novel_style_check.dart（StyleCheckResult 数据源）
//   lib/shared/services/novel_style_analyzer.dart（样文 StyleProfile，画对比条要用）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（唯一入口；审校摘要也复用本文件的文案助手）
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/workspace.json
// 遵循的 Rules:
//   .agents/rules/i18n.md（所有文案走 LocaleKeys，服务层不拼句子）
//   .agents/rules/design-system.md（只用 RevericTheme token 取色/字号）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/novel_style_analyzer.dart';
import '../../../shared/services/novel_style_check.dart';
import '../../../shared/theme/theme.dart';

/// 弹出文风体检对话框。[sampleProfile] 为空或统计为 0 字视为「未设置样文」态。
/// [onLocate] 传 1 起始段落号（同 [StyleFinding.paragraphIndex]，0 不出定位按钮）；
/// 宿主用 [TextFindReplaceScope.revealRange] 把段首滚进视口，正文已换章时静默忽略。
/// [onSendToChat] 非空且有分数时，底部渲染「把建议发给 AI 修订」主按钮。
Future<void> showStyleCheckDialog(
  BuildContext context, {
  required StyleCheckResult result,
  StyleProfile? sampleProfile,
  ValueChanged<int>? onLocate,
  VoidCallback? onSendToChat,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => StyleCheckDialog(
      result: result,
      sampleProfile: sampleProfile,
      onLocate: onLocate,
      onSendToChat: onSendToChat,
    ),
  );
}

// ── 对外文案助手（对话框与「审校本章」摘要共用，避免两处各拼一遍）──

/// 五维之一的本地化名称。
String styleCheckDimensionLabel(
  BuildContext context,
  StyleCheckDimension dimension,
) {
  final key = switch (dimension) {
    StyleCheckDimension.sentenceRhythm =>
      LocaleKeys.styleCheckDimSentenceRhythm,
    StyleCheckDimension.paragraphRhythm =>
      LocaleKeys.styleCheckDimParagraphRhythm,
    StyleCheckDimension.dialogueDensity =>
      LocaleKeys.styleCheckDimDialogueDensity,
    StyleCheckDimension.punctuationHabit =>
      LocaleKeys.styleCheckDimPunctuationHabit,
    StyleCheckDimension.aiFlavor => LocaleKeys.styleCheckDimAiFlavor,
  };
  return context.t(key);
}

/// 分档 / 偏离状态词的本地化文案。
String styleCheckBandLabel(BuildContext context, StyleCheckBand band) {
  final key = switch (band) {
    StyleCheckBand.close => LocaleKeys.styleCheckBandClose,
    StyleCheckBand.slight => LocaleKeys.styleCheckBandSlight,
    StyleCheckBand.far => LocaleKeys.styleCheckBandFar,
  };
  return context.t(key);
}

/// 维度偏离度（0–1）映射到与总分一致的分档口径（0.2 / 0.35 与体检层阈值对齐）。
StyleCheckBand styleCheckBandForDeviation(double deviation) {
  if (deviation < 0.2) {
    return StyleCheckBand.close;
  }
  if (deviation < 0.35) {
    return StyleCheckBand.slight;
  }
  return StyleCheckBand.far;
}

/// 样文侧「非口癖」套话命中总数（口癖 ≥2 次豁免，不计入）。
int styleSampleFlavorHits(StyleProfile profile) {
  final exempt = profile.exemptPhrases.toSet();
  var total = 0;
  profile.metrics.flavorCounts.forEach((id, count) {
    if (!exempt.contains(id)) {
      total += count;
    }
  });
  return total;
}

/// 正文侧套话命中总数（从体检清单汇总）。
int styleProseFlavorHits(StyleCheckResult result) {
  var total = 0;
  for (final finding in result.findings) {
    if (finding.kind == StyleFindingKind.flavorPhrase) {
      total += finding.occurrences;
    }
  }
  return total;
}

/// 某一维在某一档案上的展示值（带本地化单位）。
String styleCheckMetricText(
  BuildContext context,
  StyleCheckDimension dimension,
  StyleMetrics? metrics, {
  int? flavorHits,
}) {
  if (metrics == null) {
    return '—';
  }
  switch (dimension) {
    case StyleCheckDimension.sentenceRhythm:
      return context.t(
        LocaleKeys.styleCheckUnitChars,
        namedArgs: {'value': metrics.avgSentenceLength.toStringAsFixed(1)},
      );
    case StyleCheckDimension.paragraphRhythm:
      return context.t(
        LocaleKeys.styleCheckUnitChars,
        namedArgs: {'value': metrics.avgParagraphLength.toStringAsFixed(0)},
      );
    case StyleCheckDimension.dialogueDensity:
      return context.t(
        LocaleKeys.styleCheckUnitPercent,
        namedArgs: {
          'value': (metrics.dialogueCharRatio * 100).toStringAsFixed(0),
        },
      );
    case StyleCheckDimension.punctuationHabit:
      return context.t(
        LocaleKeys.styleCheckUnitPerKilo,
        namedArgs: {'value': metrics.ellipsisPerKilo.toStringAsFixed(1)},
      );
    case StyleCheckDimension.aiFlavor:
      return context.t(
        LocaleKeys.styleCheckUnitHits,
        namedArgs: {'value': '$flavorHits'},
      );
  }
}

/// 单条问题的本地化描述文本（对话框清单与复制报告共用）。
String styleCheckFindingText(
  BuildContext context,
  StyleFinding finding, {
  StyleProfile? sampleProfile,
  StyleCheckResult? result,
}) {
  String dim(StyleMetrics? m, {int? hits}) => styleCheckMetricText(
    context,
    finding.dimension ?? StyleCheckDimension.sentenceRhythm,
    m,
    flavorHits: hits,
  );
  switch (finding.kind) {
    case StyleFindingKind.flavorPhrase:
      return context.t(
        LocaleKeys.styleCheckFindingFlavor,
        namedArgs: {
          'phrase': finding.phrase ?? finding.flavorRuleId ?? '',
          'count': '${finding.occurrences}',
        },
      );
    case StyleFindingKind.longSentence:
      return context.t(
        LocaleKeys.styleCheckFindingLongSentence,
        namedArgs: {
          'index': '${finding.paragraphIndex}',
          'prose': (finding.proseValue ?? 0).toStringAsFixed(0),
          'sample': (finding.sampleValue ?? 0).toStringAsFixed(0),
        },
      );
    case StyleFindingKind.longParagraph:
      return context.t(
        LocaleKeys.styleCheckFindingLongParagraph,
        namedArgs: {
          'index': '${finding.paragraphIndex}',
          'prose': (finding.proseValue ?? 0).toStringAsFixed(0),
          'sample': (finding.sampleValue ?? 0).toStringAsFixed(0),
        },
      );
    case StyleFindingKind.quoteStyle:
      return context.t(
        LocaleKeys.styleCheckFindingQuote,
        namedArgs: {
          'sample': '${finding.sampleValue ?? ''}',
          'prose': '${finding.proseValue ?? ''}',
        },
      );
    case StyleFindingKind.dimension:
      final dimension = finding.dimension;
      final sample = sampleProfile?.metrics;
      final prose = result?.proseMetrics;
      final hits = result == null ? null : styleProseFlavorHits(result);
      final sampleHits = sampleProfile == null
          ? null
          : styleSampleFlavorHits(sampleProfile);
      return context.t(
        LocaleKeys.styleCheckFindingDimension,
        namedArgs: {
          'dimension': dimension == null
              ? '—'
              : styleCheckDimensionLabel(context, dimension),
          'sample': dim(
            sample,
            hits: dimension == StyleCheckDimension.aiFlavor ? sampleHits : null,
          ),
          'prose': dim(
            prose,
            hits: dimension == StyleCheckDimension.aiFlavor ? hits : null,
          ),
        },
      );
  }
}

/// 组装可复制的纯文本体检报告（本地化）。
String buildStyleCheckReport(
  BuildContext context,
  StyleCheckResult result, {
  StyleProfile? sampleProfile,
}) {
  final buffer = StringBuffer();
  buffer.writeln(
    context.t(
      LocaleKeys.styleCheckReportTitle,
      namedArgs: {
        'score': '${result.score ?? 0}',
        'band': result.band == null
            ? '—'
            : styleCheckBandLabel(context, result.band!),
      },
    ),
  );
  buffer.writeln(context.t(LocaleKeys.styleCheckReportDimensions));
  final proseHits = styleProseFlavorHits(result);
  final sampleHits = sampleProfile == null
      ? null
      : styleSampleFlavorHits(sampleProfile);
  for (final d in result.dimensions) {
    buffer.writeln(
      context.t(
        LocaleKeys.styleCheckReportDimensionLine,
        namedArgs: {
          'dimension': styleCheckDimensionLabel(context, d.dimension),
          'weight': '${d.weight}',
          'sample': styleCheckMetricText(
            context,
            d.dimension,
            sampleProfile?.metrics,
            flavorHits: d.dimension == StyleCheckDimension.aiFlavor
                ? sampleHits
                : null,
          ),
          'prose': styleCheckMetricText(
            context,
            d.dimension,
            result.proseMetrics,
            flavorHits: d.dimension == StyleCheckDimension.aiFlavor
                ? proseHits
                : null,
          ),
          'deviation': styleCheckBandLabel(
            context,
            styleCheckBandForDeviation(d.deviation),
          ),
        },
      ),
    );
  }
  if (result.findings.isNotEmpty) {
    buffer.writeln(context.t(LocaleKeys.styleCheckReportFindings));
    for (final finding in result.findings) {
      buffer.writeln(
        context.t(
          LocaleKeys.styleCheckReportFindingLine,
          namedArgs: {
            'severity': styleCheckSeverityLabel(context, finding.severity),
            'detail': styleCheckFindingText(
              context,
              finding,
              sampleProfile: sampleProfile,
              result: result,
            ),
          },
        ),
      );
    }
  }
  if (result.exemptedPhrases.isNotEmpty) {
    buffer.writeln(
      context.t(
        LocaleKeys.styleCheckExemptNote,
        namedArgs: {'phrases': result.exemptedPhrases.join('、')},
      ),
    );
  }
  return buffer.toString().trimRight();
}

String styleCheckSeverityLabel(
  BuildContext context,
  StyleFindingSeverity severity,
) {
  final key = switch (severity) {
    StyleFindingSeverity.hint => LocaleKeys.styleCheckSeverityHint,
    StyleFindingSeverity.suggestion => LocaleKeys.styleCheckSeveritySuggestion,
    StyleFindingSeverity.major => LocaleKeys.styleCheckSeverityMajor,
  };
  return context.t(key);
}

// ── 对话框本体 ─────────────────────────────────────────────

class StyleCheckDialog extends HookWidget {
  const StyleCheckDialog({
    super.key,
    required this.result,
    this.sampleProfile,
    this.onLocate,
    this.onSendToChat,
  });

  final StyleCheckResult result;
  final StyleProfile? sampleProfile;
  final ValueChanged<int>? onLocate;
  final VoidCallback? onSendToChat;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final copied = useState(false);
    final profile = sampleProfile;
    final hasSample = profile != null && profile.metrics.charCount > 0;

    Widget body;
    if (!hasSample) {
      body = _EmptyState(text: context.t(LocaleKeys.styleCheckNoSample));
    } else if (result.proseEmpty) {
      body = _EmptyState(text: context.t(LocaleKeys.styleCheckProseEmpty));
    } else if (result.sampleTooShort) {
      body = _EmptyState(text: context.t(LocaleKeys.styleCheckSampleTooShort));
    } else {
      body = _buildReport(context, colors, typography);
    }

    return AlertDialog(
      title: Text(context.t(LocaleKeys.styleCheckTitle)),
      content: SizedBox(width: 560, height: 520, child: body),
      actions: [
        if (onSendToChat != null && result.hasScore)
          // 只有拿到分数才值得让 AI 改；空清单发过去只会浪费一次调用。
          RevericButton.primary(
            label: context.t(LocaleKeys.styleCheckSendToChat),
            size: RevericButtonSize.compact,
            onPressed: () {
              onSendToChat!();
              // 发完就收场：修订来回都发生在右侧对话里，报告已经复制进消息了。
              Navigator.of(context).pop();
            },
          ),
        RevericButton.secondary(
          label: context.t(
            copied.value
                ? LocaleKeys.styleCheckReportCopied
                : LocaleKeys.styleCheckCopyReport,
          ),
          icon: RevericIcons.copy,
          size: RevericButtonSize.compact,
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(
                text: buildStyleCheckReport(
                  context,
                  result,
                  sampleProfile: sampleProfile,
                ),
              ),
            );
            if (context.mounted) {
              copied.value = true;
              Future<void>.delayed(const Duration(seconds: 2), () {
                if (context.mounted) {
                  copied.value = false;
                }
              });
            }
          },
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t(LocaleKeys.commonClose)),
        ),
      ],
    );
  }

  Widget _buildReport(
    BuildContext context,
    RevericColors colors,
    RevericTypography typography,
  ) {
    final band = result.band ?? StyleCheckBand.close;
    final bandColor = _bandColor(context, band);
    return ListView(
      padding: const EdgeInsets.only(right: RevericSpacing.xs),
      children: [
        Row(
          children: [
            _ScoreRing(score: result.score ?? 0, color: bandColor),
            const SizedBox(width: RevericSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: RevericSpacing.sm,
                      vertical: RevericSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: bandColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(RevericRadius.small),
                    ),
                    child: Text(
                      styleCheckBandLabel(context, band),
                      style: typography.uiSmallSemibold.copyWith(
                        color: bandColor,
                      ),
                    ),
                  ),
                  const SizedBox(height: RevericSpacing.sm),
                  Text(
                    context.t(LocaleKeys.styleCheckScoreCaption),
                    style: typography.uiSmall.copyWith(color: colors.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.styleCheckDimensionsTitle),
          style: typography.uiSmallSemibold,
        ),
        const SizedBox(height: RevericSpacing.sm),
        for (final d in result.dimensions) _dimensionRow(context, d),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.styleCheckFindingsTitle),
          style: typography.uiSmallSemibold,
        ),
        const SizedBox(height: RevericSpacing.sm),
        if (result.findings.isEmpty)
          Text(
            context.t(LocaleKeys.styleCheckNoFindings),
            style: typography.uiSmall.copyWith(color: colors.textMuted),
          ),
        for (final finding in result.findings) _findingRow(context, finding),
        if (result.exemptedPhrases.isNotEmpty) ...[
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(
              LocaleKeys.styleCheckExemptNote,
              namedArgs: {'phrases': result.exemptedPhrases.join('、')},
            ),
            style: typography.uiTiny.copyWith(color: colors.success),
          ),
        ],
      ],
    );
  }

  Widget _dimensionRow(BuildContext context, StyleDimensionScore d) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final proseHits = styleProseFlavorHits(result);
    final sampleHits = sampleProfile == null
        ? null
        : styleSampleFlavorHits(sampleProfile!);
    final sampleText = styleCheckMetricText(
      context,
      d.dimension,
      sampleProfile?.metrics,
      flavorHits: d.dimension == StyleCheckDimension.aiFlavor
          ? sampleHits
          : null,
    );
    final proseText = styleCheckMetricText(
      context,
      d.dimension,
      result.proseMetrics,
      flavorHits: d.dimension == StyleCheckDimension.aiFlavor
          ? proseHits
          : null,
    );
    final deviationBand = styleCheckBandForDeviation(d.deviation);
    final deviationColor = _bandColor(context, deviationBand);
    final maxValue = _maxValue(d.dimension, sampleHits, proseHits);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              '${styleCheckDimensionLabel(context, d.dimension)} ×${d.weight}',
              style: typography.uiSmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _valueBar(
                  context,
                  label: context.t(LocaleKeys.styleCheckSample),
                  value: sampleText,
                  fraction: _fraction(
                    d.dimension,
                    isSample: true,
                    hits: sampleHits,
                    maxValue: maxValue,
                  ),
                  color: colors.textMuted.withValues(alpha: 0.45),
                ),
                const SizedBox(height: 2),
                _valueBar(
                  context,
                  label: context.t(LocaleKeys.styleCheckProse),
                  value: proseText,
                  fraction: _fraction(
                    d.dimension,
                    isSample: false,
                    hits: proseHits,
                    maxValue: maxValue,
                  ),
                  color: colors.accent,
                ),
              ],
            ),
          ),
          SizedBox(
            width: 76,
            child: Text(
              styleCheckBandLabel(context, deviationBand),
              textAlign: TextAlign.end,
              style: typography.uiSmall.copyWith(color: deviationColor),
            ),
          ),
        ],
      ),
    );
  }

  double _maxValue(
    StyleCheckDimension dimension,
    int? sampleHits,
    int? proseHits,
  ) {
    if (dimension == StyleCheckDimension.aiFlavor) {
      final a = sampleHits ?? 0;
      final b = proseHits ?? 0;
      return (a > b ? a : b).toDouble();
    }
    final m = sampleProfile?.metrics;
    final p = result.proseMetrics;
    if (m == null || p == null) {
      return 0;
    }
    final (a, b) = switch (dimension) {
      StyleCheckDimension.sentenceRhythm => (
        m.avgSentenceLength,
        p.avgSentenceLength,
      ),
      StyleCheckDimension.paragraphRhythm => (
        m.avgParagraphLength,
        p.avgParagraphLength,
      ),
      StyleCheckDimension.dialogueDensity => (
        m.dialogueCharRatio,
        p.dialogueCharRatio,
      ),
      StyleCheckDimension.punctuationHabit => (
        m.ellipsisPerKilo,
        p.ellipsisPerKilo,
      ),
      StyleCheckDimension.aiFlavor => (0.0, 0.0),
    };
    return a > b ? a : b;
  }

  double _fraction(
    StyleCheckDimension dimension, {
    required bool isSample,
    required int? hits,
    required double maxValue,
  }) {
    if (maxValue <= 0) {
      return 0;
    }
    final double value;
    if (dimension == StyleCheckDimension.aiFlavor) {
      value = (hits ?? 0).toDouble();
    } else {
      final src = isSample ? sampleProfile?.metrics : result.proseMetrics;
      if (src == null) {
        return 0;
      }
      value = switch (dimension) {
        StyleCheckDimension.sentenceRhythm => src.avgSentenceLength,
        StyleCheckDimension.paragraphRhythm => src.avgParagraphLength,
        StyleCheckDimension.dialogueDensity => src.dialogueCharRatio,
        StyleCheckDimension.punctuationHabit => src.ellipsisPerKilo,
        StyleCheckDimension.aiFlavor => 0.0,
      };
    }
    return (value / maxValue).clamp(0.0, 1.0);
  }

  Widget _valueBar(
    BuildContext context, {
    required String label,
    required String value,
    required double fraction,
    required Color color,
  }) {
    final typography = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    return Row(
      children: [
        SizedBox(
          width: 34,
          child: Text(
            label,
            style: typography.uiTiny.copyWith(color: colors.textMuted),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                children: [
                  Container(
                    height: 6,
                    decoration: BoxDecoration(
                      color: colors.canvas.withValues(
                        alpha: Theme.of(context).brightness == Brightness.dark
                            ? 0.16
                            : 0.9,
                      ),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: colors.border),
                    ),
                  ),
                  Container(
                    height: 6,
                    width: constraints.maxWidth * fraction,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: typography.uiTiny,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _findingRow(BuildContext context, StyleFinding finding) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final dotColor = switch (finding.severity) {
      StyleFindingSeverity.major => colors.error,
      StyleFindingSeverity.suggestion => colors.warningText,
      StyleFindingSeverity.hint => colors.textMuted,
    };
    final locate = onLocate;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Expanded(
            child: Text(
              styleCheckFindingText(
                context,
                finding,
                sampleProfile: sampleProfile,
                result: result,
              ),
              style: typography.uiSmall,
            ),
          ),
          if (locate != null && finding.paragraphIndex > 0)
            RevericButton.text(
              label: context.t(LocaleKeys.styleCheckLocate),
              size: RevericButtonSize.compact,
              onPressed: () {
                locate(finding.paragraphIndex);
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }

  Color _bandColor(BuildContext context, StyleCheckBand band) {
    final colors = RevericTheme.colorsOf(context);
    return switch (band) {
      StyleCheckBand.close => colors.success,
      StyleCheckBand.slight => colors.accentAmber,
      StyleCheckBand.far => colors.error,
    };
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.xl),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: typography.bodySmall.copyWith(color: colors.textMuted),
        ),
      ),
    );
  }
}

/// 顶部评分环：0–100 分数 + 分档色圆弧。
class _ScoreRing extends StatelessWidget {
  const _ScoreRing({required this.score, required this.color});

  final int score;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    return SizedBox(
      width: 84,
      height: 84,
      child: CustomPaint(
        painter: _RingPainter(
          progress: (score / 100).clamp(0.0, 1.0),
          color: color,
          trackColor: colors.border,
        ),
        child: Center(
          child: Text(
            '$score',
            style: typography.uiSmallSemibold.copyWith(
              fontSize: 24,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  final double progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 8) / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5708,
      6.2832 * progress,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
