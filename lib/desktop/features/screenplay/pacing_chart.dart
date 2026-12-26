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

class ScreenplayPacingCard extends ConsumerStatefulWidget {
  const ScreenplayPacingCard({
    super.key,
    required this.databasePath,
    required this.episodes,
    this.currentEpisodeId,
    this.onSelectEpisode,
  });

  final String databasePath;
  final List<ScreenplayEpisodeRow> episodes;
  final String? currentEpisodeId;
  final ValueChanged<String>? onSelectEpisode;

  @override
  ConsumerState<ScreenplayPacingCard> createState() =>
      _ScreenplayPacingCardState();
}

class _ScreenplayPacingCardState extends ConsumerState<ScreenplayPacingCard> {
  Future<List<EpisodePacingPoint>>? _future;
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

  Future<List<EpisodePacingPoint>> _load() async {
    if (widget.episodes.isEmpty) {
      return const [];
    }
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath));
    final dao = db.screenplayDao;
    const params = ScriptGateParams();
    final points = <EpisodePacingPoint>[];
    for (final ep in widget.episodes) {
      final scenes = await dao.getSceneRows(ep.id);
      final elements = await dao.getDocumentElements(ep.id);
      var dialogueChars = 0;
      var dialogueLines = 0;
      var actionCount = 0;
      for (final el in elements) {
        if (el.type == ScreenplayElementType.dialogue) {
          dialogueLines += 1;
          dialogueChars += el.text.replaceAll(RegExp(r'\s+'), '').length;
        } else if (el.type == ScreenplayElementType.action) {
          actionCount += 1;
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
    return points;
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
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          FutureBuilder<List<EpisodePacingPoint>>(
            future: _future,
            builder: (context, snapshot) {
              final points = snapshot.data;
              if (points == null) {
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
              final maxSeconds = math.max(
                120.0,
                points.fold<double>(
                  0,
                  (prev, p) => math.max(prev, p.estimatedSeconds),
                ),
              );
              return SingleChildScrollView(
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
