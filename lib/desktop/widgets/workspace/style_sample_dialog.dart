// 职责: 「写作样文」对话框 — 输入样文（≤8000 字）并防抖 300ms 本机实时预览文风档案、
//         可展开的写章注入内容与 P3「AI 深度画像」预留卡；保存动作仍由调用方完成。
// 关联文件:
//   lib/shared/services/novel_style.dart（novelStylePromptSectionV2 / styleSampleMaxCharacters）
//   lib/shared/services/novel_style_analyzer.dart（analyzeStyleSample）
//   lib/shared/services/novel_style_ai_profile.dart（StyleAiProfile / 过期判断）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（唯一调用方，负责读写与 toast）
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/workspace.json
// 遵循的 Rules:
//   .agents/rules/search-debounce.md（useDebounced 300ms，不在 onKeyDown 里做计算）
//   .agents/rules/i18n.md / .agents/rules/design-system.md

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/novel_style.dart';
import '../../../shared/services/novel_style_ai_profile.dart';
import '../../../shared/services/novel_style_analyzer.dart';
import '../../../shared/theme/theme.dart';

/// 样文编辑 + 实时预览对话框。[onSave] 收到文本后由调用方落库并决定是否关闭。
///
/// [onGenerateProfile] / [onAdoptProfile] 齐备时「AI 深度画像」卡片被激活：
/// 只有点了按钮才发一次请求，不点就只是本地预览，不打扰也不偷跑额度。
class StyleSampleDialog extends HookWidget {
  const StyleSampleDialog({
    super.key,
    required this.initialText,
    required this.onSave,
    this.initialProfile,
    this.onGenerateProfile,
    this.onAdoptProfile,
    this.onClearProfile,
  });

  final String initialText;

  /// 返回 true 表示已保存（外层据此关对话框），false/异常保持打开。
  final Future<bool> Function(String text) onSave;

  /// 已采纳过的画像；进来就直接展示，不重新请求。
  final StyleAiProfile? initialProfile;

  /// 调用模型做一次深度画像，收到的是**当前输入框里的样文**，
  /// 这样改了没保存也能读到新内容。失败抛异常由卡片内联展示。
  final Future<StyleAiProfile> Function(String sample)? onGenerateProfile;

  /// 采纳画像（写档案 + 让注入生效），返回 true 表示落库成功。
  final Future<bool> Function(StyleAiProfile profile)? onAdoptProfile;

  /// 清除已采纳的画像（删档），返回 true 表示删掉了。
  final Future<bool> Function()? onClearProfile;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final controller = useTextEditingController(text: initialText);
    final raw = useState(initialText);
    final saving = useState(false);
    // 防抖后只做本机统计，不调网络；落定前沿用上一份文本，预览不闪空。
    final preview = useState(initialText);
    final debounced = useDebounced(
      raw.value,
      const Duration(milliseconds: 300),
    );
    useEffect(() {
      if (debounced != null) {
        preview.value = debounced;
      }
      return null;
    }, [debounced]);
    final sample = preview.value;
    final profile = useMemoized(
      () => analyzeStyleSample(sample),
      [sample],
    );
    // 深度画像：已采纳的存档先展示，新生成的结果等用户点「采纳」。
    final generated = useState<StyleAiProfile?>(null);
    final analyzing = useState(false);
    final adopting = useState(false);
    final failure = useState<String?>(null);
    final activeProfile = generated.value ?? initialProfile;
    final injection = useMemoized(
      () => novelStylePromptSectionV2(
        sample,
        aiProfileSummary: activeProfile?.supplement,
        aiProfileBans: (activeProfile?.extraBans.isEmpty ?? true)
            ? null
            : activeProfile?.extraBans,
      ),
      [sample, activeProfile],
    );

    return AlertDialog(
      title: Text(context.t(LocaleKeys.flowStyleDialogTitle)),
      content: SizedBox(
        width: 640,
        height: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.t(LocaleKeys.flowStyleDialogBody),
              style: typography.uiSmall.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: RevericSpacing.md),
            SizedBox(
              height: 168,
              child: TextField(
                controller: controller,
                onChanged: (value) {
                  raw.value = value;
                },
                maxLength: styleSampleMaxCharacters,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: typography.ui,
                decoration: InputDecoration(
                  hintText: context.t(LocaleKeys.flowStyleHint),
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const SizedBox(height: RevericSpacing.md),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _LivePreview(profile: profile, sample: sample),
                    const SizedBox(height: RevericSpacing.lg),
                    _InjectionPreview(
                      injection: injection,
                      sampleInjectable: profile.injectable,
                    ),
                    const SizedBox(height: RevericSpacing.lg),
                    _ProfileCard(
                      stored: initialProfile,
                      generated: generated.value,
                      analyzing: analyzing.value,
                      adopting: adopting.value,
                      failure: failure.value,
                      stale: styleAiProfileLooksStale(
                        initialProfile,
                        styleProfileSampleBaseline(initialText),
                      ),
                      enabled: onGenerateProfile != null &&
                          onAdoptProfile != null,
                      canClear: onClearProfile != null,
                      // 样文还空着就别让画像按钮偷跑一次模型调用。
                      hasSample: raw.value.trim().isNotEmpty,
                      onGenerate: () async {
                        final request = onGenerateProfile;
                        if (request == null) {
                          return;
                        }
                        final sample = controller.text;
                        analyzing.value = true;
                        failure.value = null;
                        generated.value = null;
                        try {
                          final produced = await request(sample);
                          generated.value = produced;
                        } on StyleProfileUnavailableException catch (error) {
                          failure.value = error.reason == 'parse'
                              ? LocaleKeys.styleProfileErrParse
                              : LocaleKeys.styleProfileErrUnconfigured;
                        } on TimeoutException {
                          failure.value = LocaleKeys.styleProfileErrTimeout;
                        } on Object {
                          failure.value = LocaleKeys.styleProfileErrRequest;
                        } finally {
                          analyzing.value = false;
                        }
                      },
                      onAdopt: (profile) async {
                        final persist = onAdoptProfile;
                        if (persist == null) {
                          return;
                        }
                        adopting.value = true;
                        try {
                          await persist(profile);
                        } finally {
                          adopting.value = false;
                        }
                      },
                      onClear: () async {
                        final clear = onClearProfile;
                        if (clear == null) {
                          return;
                        }
                        adopting.value = true;
                        try {
                          if (await clear()) {
                            // 删干净后连本地这份未采纳的结果一起丢掉，别留个假存档。
                            generated.value = null;
                            failure.value = null;
                          }
                        } finally {
                          adopting.value = false;
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.t(LocaleKeys.flowGoalCancel)),
        ),
        FilledButton(
          onPressed: saving.value
              ? null
              : () async {
                  saving.value = true;
                  final ok = await onSave(controller.text);
                  if (context.mounted) {
                    saving.value = false;
                    if (ok) {
                      Navigator.of(context).pop(true);
                    }
                  }
                },
          child: Text(context.t(LocaleKeys.commonSave)),
        ),
      ],
    );
  }
}

/// 输入防抖后的本机统计预览。
class _LivePreview extends StatelessWidget {
  const _LivePreview({required this.profile, required this.sample});

  final StyleProfile profile;
  final String sample;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    if (sample.trim().isEmpty) {
      return Text(
        context.t(LocaleKeys.styleEmptyGuide),
        style: typography.uiSmall.copyWith(color: colors.textMuted),
      );
    }
    final metrics = profile.metrics;
    // 样文里出现过（≥1 次）但未到口癖档（<2 次）的套话 = 命中但未豁免。
    final exempt = profile.exemptPhrases.toSet();
    final hits = <String, int>{};
    metrics.flavorCounts.forEach((id, count) {
      if (count >= 1 && !exempt.contains(id)) {
        hits[id] = count;
      }
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              context.t(
                LocaleKeys.styleCharCount,
                namedArgs: {'count': '${metrics.charCount}'},
              ),
              style: typography.uiSmallSemibold,
            ),
            const SizedBox(width: RevericSpacing.sm),
            _TierBadge(tier: profile.tier),
          ],
        ),
        const SizedBox(height: RevericSpacing.md),
        Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.sm,
          children: [
            _MetricCard(
              label: context.t(LocaleKeys.styleMetricAvgSentence),
              value: context.t(
                LocaleKeys.styleAvgSentenceValue,
                namedArgs: {
                  'value': metrics.avgSentenceLength.toStringAsFixed(1),
                  'median': metrics.medianSentenceLength.toStringAsFixed(1),
                },
              ),
            ),
            _MetricCard(
              label: context.t(LocaleKeys.styleMetricShortRatio),
              value: context.t(
                LocaleKeys.stylePercent,
                namedArgs: {
                  'value': (metrics.shortSentenceRatio * 100).toStringAsFixed(0),
                },
              ),
            ),
            _MetricCard(
              label: context.t(LocaleKeys.styleMetricDialogue),
              value: context.t(
                LocaleKeys.stylePercent,
                namedArgs: {
                  'value': (metrics.dialogueCharRatio * 100).toStringAsFixed(0),
                },
              ),
            ),
            _MetricCard(
              label: context.t(LocaleKeys.styleMetricEllipsis),
              value: metrics.ellipsisPerKilo.toStringAsFixed(1),
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.md),
        if (hits.isNotEmpty) ...[
          _ChipGroup(
            title: context.t(LocaleKeys.styleFlavorHits),
            items: [for (final e in hits.entries) '${e.key}×${e.value}'],
            color: colors.error,
          ),
          const SizedBox(height: RevericSpacing.sm),
        ],
        if (profile.exemptPhrases.isNotEmpty) ...[
          _ChipGroup(
            title: context.t(LocaleKeys.styleExemptHits),
            items: profile.exemptPhrases,
            color: colors.success,
          ),
          const SizedBox(height: RevericSpacing.sm),
        ],
        _ChipGroup(
          title: context.t(LocaleKeys.styleConstraintsTitle),
          items: _constraintTexts(context, metrics),
          color: colors.accent,
        ),
      ],
    );
  }

  List<String> _constraintTexts(BuildContext context, StyleMetrics metrics) {
    final sentenceLimit = (metrics.avgSentenceLength * 2.6).ceil();
    final paragraphLimit = (metrics.avgParagraphLength * 2.4).ceil();
    return [
      context.t(
        LocaleKeys.styleConstraintSentence,
        namedArgs: {'limit': '$sentenceLimit'},
      ),
      context.t(
        LocaleKeys.styleConstraintParagraph,
        namedArgs: {'limit': '$paragraphLimit'},
      ),
      context.t(
        LocaleKeys.styleConstraintPunctuation,
        namedArgs: {
          'ellipsis': metrics.ellipsisPerKilo.toStringAsFixed(1),
          'exclamation': metrics.exclamationPerKilo.toStringAsFixed(1),
        },
      ),
      context.t(LocaleKeys.styleConstraintQuote),
    ];
  }
}

class _TierBadge extends StatelessWidget {
  const _TierBadge({required this.tier});

  final StyleConfidenceTier tier;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final (label, color) = switch (tier) {
      StyleConfidenceTier.tooShort => (
        context.t(LocaleKeys.styleTierTooShort),
        colors.textMuted,
      ),
      StyleConfidenceTier.usable => (
        context.t(LocaleKeys.styleTierUsable),
        colors.accentAmber,
      ),
      StyleConfidenceTier.strong => (
        context.t(LocaleKeys.styleTierStrong),
        colors.success,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.sm,
        vertical: RevericSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(RevericRadius.small),
      ),
      child: Text(
        label,
        style: typography.uiTinySemibold.copyWith(color: color),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    return Container(
      width: 142,
      padding: const EdgeInsets.all(RevericSpacing.md),
      decoration: BoxDecoration(
        color: colors.canvas.withValues(
          alpha: Theme.of(context).brightness == Brightness.dark ? 0.16 : 0.7,
        ),
        borderRadius: BorderRadius.circular(RevericRadius.small),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: typography.uiTiny.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.xxs),
          Text(value, style: typography.uiSmallSemibold),
        ],
      ),
    );
  }
}

class _ChipGroup extends StatelessWidget {
  const _ChipGroup({
    required this.title,
    required this.items,
    required this.color,
  });

  final String title;
  final List<String> items;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: typography.uiTiny.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: RevericSpacing.xxs),
        Wrap(
          spacing: RevericSpacing.xs,
          runSpacing: RevericSpacing.xs,
          children: [
            for (final item in items)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(RevericRadius.pill),
                  border: Border.all(color: color.withValues(alpha: 0.4)),
                ),
                child: Text(
                  item,
                  style: typography.uiTiny.copyWith(color: color),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 可展开的「查看写章时注入的内容」：完整 V2 注入段，等宽小字可复制。
class _InjectionPreview extends HookWidget {
  const _InjectionPreview({
    required this.injection,
    required this.sampleInjectable,
  });

  final String injection;
  final bool sampleInjectable;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final expanded = useState(false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              expanded.value = !expanded.value;
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xs),
              child: Row(
                children: [
                  Icon(
                    expanded.value
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    size: 16,
                    color: colors.textMuted,
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Text(
                    context.t(LocaleKeys.styleInjectionToggle),
                    style: typography.uiSmall.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded.value)
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 220),
            padding: const EdgeInsets.all(RevericSpacing.md),
            decoration: BoxDecoration(
              color: colors.canvas,
              borderRadius: BorderRadius.circular(RevericRadius.small),
              border: Border.all(color: colors.border),
            ),
            child: sampleInjectable
                ? SingleChildScrollView(
                    child: SelectableText(
                      injection,
                      style: typography.mono,
                    ),
                  )
                : Text(
                    context.t(LocaleKeys.styleInjectionEmpty),
                    style: typography.uiSmall.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
          ),
      ],
    );
  }
}

/// AI 深度画像卡片：未点按钮时只是一张待激活的卡片，点了才转圈、成功才列八维。
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.stored,
    required this.generated,
    required this.analyzing,
    required this.adopting,
    required this.failure,
    required this.stale,
    required this.enabled,
    required this.canClear,
    required this.hasSample,
    required this.onGenerate,
    required this.onAdopt,
    required this.onClear,
  });

  final StyleAiProfile? stored;
  final StyleAiProfile? generated;

  /// 请求进行中。
  final bool analyzing;

  /// 采纳 / 清除写库进行中。
  final bool adopting;

  /// 失败原因对应的 LocaleKeys（服务层只报类型，文案由界面决定）。
  final String? failure;

  /// 存档画像所依据的样文与当前样文差过三成，只提醒、不拦人。
  final bool stale;
  final bool enabled;

  /// 存在已采纳的画像且调用方支持删档时，才给「清除画像」。
  final bool canClear;

  /// 输入框里有没有样文。空着的时候「生成画像」置灰，免得点了只浪费一次调用。
  final bool hasSample;
  final Future<void> Function() onGenerate;
  final Future<void> Function(StyleAiProfile profile) onAdopt;
  final Future<void> Function() onClear;

  /// 正在展示的那份画像：新结果优先，其次已采纳的存档。
  StyleAiProfile? get _shown => generated ?? stored;

  bool get _adopted => stored != null && generated == null;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final shown = _shown;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            RevericIcon(
              RevericIcons.auto_fix_high_outlined,
              size: 18,
              color: enabled ? colors.accent : colors.textMuted,
            ),
            const SizedBox(width: RevericSpacing.sm),
            Expanded(
              child: Text(
                context.t(LocaleKeys.styleProfileCardTitle),
                style: typography.uiSmallSemibold,
              ),
            ),
            if (analyzing)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (_adopted)
              Text(
                context.t(LocaleKeys.styleProfileAdopted),
                style: typography.uiTiny.copyWith(color: colors.success),
              ),
          ],
        ),
        const SizedBox(height: RevericSpacing.xxs),
        Text(
          analyzing
              ? context.t(LocaleKeys.styleProfileAnalyzing)
              : context.t(LocaleKeys.styleProfileCardBody),
          style: typography.uiTiny.copyWith(color: colors.textMuted),
        ),
        if (shown != null) ...[
          if (shown.generatedAt != null) ...[
            const SizedBox(height: RevericSpacing.xxs),
            Text(
              context.t(
                LocaleKeys.styleProfileGeneratedAt,
                namedArgs: {'time': _formatGeneratedAt(shown.generatedAt)},
              ),
              style: typography.uiTiny.copyWith(color: colors.textSubtle),
            ),
          ],
          if (stale && _adopted) ...[
            const SizedBox(height: RevericSpacing.xxs),
            Row(
              children: [
                RevericIcon(
                  RevericIcons.warning_amber_rounded,
                  size: 13,
                  color: colors.accentAmber,
                ),
                const SizedBox(width: RevericSpacing.xxs),
                Expanded(
                  child: Text(
                    context.t(LocaleKeys.styleProfileStale),
                    style: typography.uiTiny.copyWith(
                      color: colors.accentAmber,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
        if (failure != null) ...[
          const SizedBox(height: RevericSpacing.sm),
          Text(
            context.t(failure!),
            style: typography.uiTiny.copyWith(color: colors.error),
          ),
        ],
        if (shown != null) ...[
          const SizedBox(height: RevericSpacing.md),
          _dimList(context, shown),
          if (shown.extraBans.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.sm),
            _ChipGroup(
              title: context.t(LocaleKeys.styleProfileBansTitle),
              items: shown.extraBans,
              color: colors.error,
            ),
          ],
        ],
        if (enabled && !analyzing) ...[
          const SizedBox(height: RevericSpacing.md),
          Row(
            children: [
              if (generated != null) ...[
                RevericButton.primary(
                  label: context.t(
                    adopting
                        ? LocaleKeys.styleProfileAdopting
                        : LocaleKeys.styleProfileAdopt,
                  ),
                  size: RevericButtonSize.compact,
                  onPressed: adopting ? null : () => onAdopt(generated!),
                ),
                const SizedBox(width: RevericSpacing.sm),
              ],
              RevericButton.secondary(
                label: context.t(
                  shown == null
                      ? LocaleKeys.styleProfileGenerate
                      : LocaleKeys.styleProfileRegenerate,
                ),
                size: RevericButtonSize.compact,
                onPressed: hasSample ? () => onGenerate() : null,
              ),
              if (canClear && _adopted) ...[
                const SizedBox(width: RevericSpacing.sm),
                RevericButton.text(
                  label: context.t(LocaleKeys.styleProfileClear),
                  size: RevericButtonSize.compact,
                  onPressed: adopting ? null : () => onClear(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
    if (!enabled || (shown == null && failure == null && !analyzing)) {
      return _DashedBorder(
        color: colors.border.withValues(alpha: 0.9),
        child: Container(padding: const EdgeInsets.all(RevericSpacing.lg), child: body),
      );
    }
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.border),
      ),
      child: body,
    );
  }

  /// 八维列表：只列模型真给出内容的维度，缺的那行直接跳过。
  Widget _dimList(BuildContext context, StyleAiProfile profile) {
    final typography = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    final entries = <MapEntry<String, String>>[
      for (final key in styleAiProfileDimKeys)
        if ((profile.dims[key] ?? '').isNotEmpty)
          MapEntry(key, profile.dims[key]!.trim()),
    ];
    if (entries.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.xxs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 76,
                  child: Text(
                    styleProfileDimLabel(context, entry.key),
                    style: typography.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ),
                Expanded(
                  child: Text(
                    entry.value,
                    style: typography.uiTiny,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 维度键 → 本地化标签。未知键原样返回，不让模型多给的字段变成空白。
String styleProfileDimLabel(BuildContext context, String key) {
  final localeKey = switch (key) {
    'perspective' => LocaleKeys.styleProfileDimPerspective,
    'tone' => LocaleKeys.styleProfileDimTone,
    'rhetoric' => LocaleKeys.styleProfileDimRhetoric,
    'dialogue' => LocaleKeys.styleProfileDimDialogue,
    'sensory' => LocaleKeys.styleProfileDimSensory,
    'structure' => LocaleKeys.styleProfileDimStructure,
    'vocabulary' => LocaleKeys.styleProfileDimVocabulary,
    'chapterEnd' => LocaleKeys.styleProfileDimChapterEnd,
    _ => null,
  };
  if (localeKey == null) {
    return key;
  }
  return context.t(localeKey);
}

/// 采纳时把八维渲染成写章注入用的「补充画像」行。
///
/// 在采纳那一刻按当前界面语言定稿并随画像一起存盘，之后每次写章都能直接复用，
/// 不必在纯字符串的 briefing 层再找一个 BuildContext。
String styleProfileSupplementText(BuildContext context, StyleAiProfile profile) {
  final parts = <String>[
    for (final key in styleAiProfileDimKeys)
      if ((profile.dims[key] ?? '').trim().isNotEmpty)
        '${styleProfileDimLabel(context, key)}：${profile.dims[key]!.trim()}',
  ];
  if (parts.isEmpty) {
    return '';
  }
  return context.t(
    LocaleKeys.styleProfileSupplementLine,
    namedArgs: {'items': parts.join('；')},
  );
}

/// 画像生成时间显示成本地「月-日 时:分」；没有时间就不显示。
String _formatGeneratedAt(DateTime? at) {
  final local = at?.toLocal();
  if (local == null) {
    return '';
  }
  String pad(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${pad(local.month)}-${pad(local.day)} '
      '${pad(local.hour)}:${pad(local.minute)}';
}

/// 虚线描边框（P3 预留位专用）：先由父级裁剪到圆角矩形，再沿路径分段画线。
class _DashedBorder extends StatelessWidget {
  const _DashedBorder({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedBorderPainter(color: color),
      child: child,
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(RevericRadius.large),
        ),
      );
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = distance + 5 < metric.length ? distance + 5 : metric.length;
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 9;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
