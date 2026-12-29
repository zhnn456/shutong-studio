// 职责: 展示全季各集预估时长、场次密度与短剧卡点节奏柱状图，支持点击跳转到对应分集。
// 关联文件:
//   lib/desktop/features/screenplay/overview.dart
//   lib/desktop/features/screenplay/chrome.dart
//   lib/shared/services/review/script_gates.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/screenplay_element.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/review/script_gates.dart';
import '../../../shared/theme/theme.dart';
import 'chrome.dart';

class EpisodePacingPoint {
  const EpisodePacingPoint({
    required this.episodeId,
    required this.episodeNumber,
    required this.title,
    required this.estimatedSeconds,
    required this.sceneCount,
    required this.dialogueLines,
  });

  final String episodeId;
  final int episodeNumber;
  final String title;
  final double estimatedSeconds;
  final int sceneCount;
  final int dialogueLines;
}

class CharacterDialogueShare {
  const CharacterDialogueShare({
    required this.characterId,
    required this.name,
    required this.chars,
    required this.ratio,
  });

  final String characterId;
  final String name;
  final int chars;
  final double ratio;
}

class SeasonPacingSummary {
  const SeasonPacingSummary({
    required this.points,
    required this.interiorCount,
    required this.exteriorCount,
    required this.dayCount,
    required this.nightCount,
    required this.topSpeakers,
  });

  final List<EpisodePacingPoint> points;
  final int interiorCount;
  final int exteriorCount;
  final int dayCount;
  final int nightCount;
  final List<CharacterDialogueShare> topSpeakers;
}

class ScreenplayPacingCard extends ConsumerStatefulWidget {
  const ScreenplayPacingCard({
    super.key,
    required this.databasePath,
    required this.episodes,
    this.currentEpisodeId,
    this.onSelectEpisode,
    this.onSendAiPrompt,
  });

  final String databasePath;
  final List<ScreenplayEpisodeRow> episodes;
  final String? currentEpisodeId;
  final ValueChanged<String>? onSelectEpisode;
  final ValueChanged<String>? onSendAiPrompt;

  @override
  ConsumerState<ScreenplayPacingCard> createState() =>
      _ScreenplayPacingCardState();
}

class _ScreenplayPacingCardState extends ConsumerState<ScreenplayPacingCard> {
  Future<SeasonPacingSummary>? _future;
  String _signature = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ScreenplayPacingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshIfNeeded();
  }

  void _refreshIfNeeded() {
    final nextSig = [
      widget.databasePath,
      for (final ep in widget.episodes) '${ep.id}:${ep.updatedAt.microsecondsSinceEpoch}',
    ].join('|');
    if (nextSig == _signature && _future != null) {
      return;
    }
    _signature = nextSig;
    _future = _load();
  }

  Future<SeasonPacingSummary> _load() async {
    if (widget.episodes.isEmpty) {
      return const SeasonPacingSummary(
        points: [],
        interiorCount: 0,
        exteriorCount: 0,
        dayCount: 0,
        nightCount: 0,
        topSpeakers: [],
      );
    }
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath));
    final dao = db.screenplayDao;
    final profiles = await db.characterProfileDao.getAll();
    final charNames = {for (final p in profiles) p.id: p.name};
    const params = ScriptGateParams();
    final points = <EpisodePacingPoint>[];
    var interiorCount = 0;
    var exteriorCount = 0;
    var dayCount = 0;
    var nightCount = 0;
    final charsBySpeaker = <String, int>{};
    var totalDialogueChars = 0;

    for (final ep in widget.episodes) {
      final scenes = await dao.getSceneRows(ep.id);
      final elements = await dao.getDocumentElements(ep.id);
      var dialogueChars = 0;
      var dialogueLines = 0;
      var actionCount = 0;
      String? activeSpeakerId;
      for (final el in elements) {
        if (el.type == ScreenplayElementType.scene_heading) {
          activeSpeakerId = null;
          if (el.interiorExterior == 'exterior') {
            exteriorCount += 1;
          } else {
            interiorCount += 1;
          }
          final time = (el.timeLabel ?? '').trim();
          if (time.contains('夜') || time.toUpperCase().contains('NIGHT')) {
            nightCount += 1;
          } else {
            dayCount += 1;
          }
        } else if (el.type == ScreenplayElementType.character) {
          activeSpeakerId = el.characterId;
        } else if (el.type == ScreenplayElementType.dialogue) {
          dialogueLines += 1;
          final len = el.text.replaceAll(RegExp(r'\s+'), '').length;
          dialogueChars += len;
          totalDialogueChars += len;
          if (activeSpeakerId != null) {
            charsBySpeaker[activeSpeakerId] =
                (charsBySpeaker[activeSpeakerId] ?? 0) + len;
          }
        } else if (el.type == ScreenplayElementType.action) {
          actionCount += 1;
          activeSpeakerId = null;
        } else if (el.type != ScreenplayElementType.parenthetical) {
          activeSpeakerId = null;
        }
      }
      final seconds =
          dialogueChars / params.charsPerSecond +
          actionCount * params.actionSeconds;
      points.add(
        EpisodePacingPoint(
          episodeId: ep.id,
          episodeNumber: ep.episodeNumber,
          title: ep.title,
          estimatedSeconds: seconds,
          sceneCount: scenes.length,
          dialogueLines: dialogueLines,
        ),
      );
    }

    final sortedSpeakers = charsBySpeaker.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topSpeakers = [
      for (final entry in sortedSpeakers.take(4))
        CharacterDialogueShare(
          characterId: entry.key,
          name: charNames[entry.key] ?? entry.key,
          chars: entry.value,
          ratio: totalDialogueChars == 0 ? 0 : entry.value / totalDialogueChars,
        ),
    ];

    return SeasonPacingSummary(
      points: points,
      interiorCount: interiorCount,
      exteriorCount: exteriorCount,
      dayCount: dayCount,
      nightCount: nightCount,
      topSpeakers: topSpeakers,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.episodes.isEmpty) {
      return const SizedBox.shrink();
    }
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return ScreenplayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.screenplayPacingTitle),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              Text(
                context.t(LocaleKeys.screenplayPacingTargetHint),
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
              if (widget.onSendAiPrompt != null) ...[
                const SizedBox(width: RevericSpacing.sm),
                RevericButton.text(
                  key: const ValueKey('screenplay-pacing-ai-analyze'),
                  size: RevericButtonSize.compact,
                  label: 'AI 诊断',
                  icon: RevericIcons.auto_awesome,
                  onPressed: () {
                    final epSummary = widget.episodes
                        .map((e) => '第${e.episodeNumber}集 ${e.title}')
                        .join('、');
                    widget.onSendAiPrompt!(
                      '请对当前季的短剧节奏与付费卡点做诊断（当前共 ${widget.episodes.length} 集：$epSummary）。\n'
                      '重点检查：1）每集预估时长是否失衡；2）前 3 集钩子与第 10 集左右核心反转是否到位；3）内外景/日夜戏比例是否利于控制拍摄成本；4）给出具体可执行的调整建议。',
                    );
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          FutureBuilder<SeasonPacingSummary>(
            future: _future,
            builder: (context, snapshot) {
              final summary = snapshot.data;
              if (summary == null) {
                return const SizedBox(
                  height: 88,
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
              }
              final points = summary.points;
              final maxSeconds = math.max(
                120.0,
                points.fold<double>(
                  0,
                  (prev, p) => math.max(prev, p.estimatedSeconds),
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final point in points)
                          _PacingBar(
                            point: point,
                            maxSeconds: maxSeconds,
                            selected: point.episodeId == widget.currentEpisodeId,
                            onTap: widget.onSelectEpisode == null
                                ? null
                                : () => widget.onSelectEpisode!(point.episodeId),
                          ),
                      ],
                    ),
                  ),
                  if (summary.interiorCount + summary.exteriorCount > 0 ||
                      summary.topSpeakers.isNotEmpty) ...[
                    const SizedBox(height: RevericSpacing.md),
                    Divider(height: 1, color: colors.borderSubtle),
                    const SizedBox(height: RevericSpacing.md),
                    Wrap(
                      spacing: RevericSpacing.xl,
                      runSpacing: RevericSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${context.t(LocaleKeys.screenplayStatsIeRatio)}: ${summary.interiorCount} / ${summary.exteriorCount}',
                          style: typo.uiTiny.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        Text(
                          '${context.t(LocaleKeys.screenplayStatsDayNight)}: ${summary.dayCount} / ${summary.nightCount}',
                          style: typo.uiTiny.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        if (summary.topSpeakers.isNotEmpty)
                          for (final sp in summary.topSpeakers)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${sp.name} ${(sp.ratio * 100).round()}%',
                                  style: typo.uiTiny.copyWith(
                                    color: colors.textMuted,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                SizedBox(
                                  width: 42,
                                  height: 5,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: LinearProgressIndicator(
                                      value: sp.ratio,
                                      backgroundColor: colors.borderSubtle,
                                      color: colors.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PacingBar extends StatelessWidget {
  const _PacingBar({
    required this.point,
    required this.maxSeconds,
    required this.selected,
    this.onTap,
  });

  final EpisodePacingPoint point;
  final double maxSeconds;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final sec = point.estimatedSeconds.round();
    final isPaywallWindow =
        point.episodeNumber >= 10 && point.episodeNumber <= 20;
    final ratio = (point.estimatedSeconds / maxSeconds).clamp(0.08, 1.0);
    final barColor = sec == 0
        ? colors.borderSubtle
        : sec > 150
        ? colors.warningText
        : sec < 45
        ? colors.error
        : isPaywallWindow
        ? colors.accentWarm
        : colors.accent;

    return Tooltip(
      message:
          'E${point.episodeNumber}${point.title.isEmpty ? '' : ' · ${point.title}'}\n'
          '${sec}s · ${point.sceneCount} 场 · ${point.dialogueLines} 句台词',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RevericRadius.small),
        child: Container(
          width: 34,
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.xxs,
            vertical: RevericSpacing.xs,
          ),
          decoration: selected
              ? BoxDecoration(
                  color: colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(RevericRadius.small),
                )
              : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                sec > 0 ? '${sec}s' : '-',
                style: typo.uiTiny.copyWith(
                  fontSize: 10,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 64,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: 14,
                    height: 64 * ratio,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'E${point.episodeNumber}',
                style: typo.uiTiny.copyWith(
                  fontSize: 10,
                  color: selected ? colors.accent : colors.textSecondary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
