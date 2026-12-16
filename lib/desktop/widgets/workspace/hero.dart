// 职责: 桌面端小说概览页"继续写作" hero 卡片 — 上次写到的句子预览、继续写按钮、次要入口
// 关联文件:
//   lib/desktop/widgets/workspace/novel_overview.dart
//   lib/shared/models/novel_workspace.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/utils/chapter_last_sentence.dart
//   lib/shared/components/reveric_surfaces.dart
//   lib/shared/theme/theme.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
import 'package:flutter/material.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_surfaces.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/utils/chapter_last_sentence.dart';
import 'overview_palette.dart';

class ContinueWritingHero extends StatelessWidget {
  const ContinueWritingHero({
    super.key,
    required this.chapters,
    this.lastWrittenChapter,
    required this.onSelectionChanged,
    required this.onContinueWriting,
    required this.hasAnyFoundation,
    this.onKickoff,
    this.kickoffLabel,
  });

  final List<Chapter> chapters;
  final Chapter? lastWrittenChapter;
  final ValueSetter<WorkspaceSelection> onSelectionChanged;
  final ValueChanged<String> onContinueWriting;

  /// 是否已有任何创作基础（世界观 / 角色 / 大纲至少一项非空）。
  /// 无章节且无任何基础时进入引导态，主按钮引导用户先定世界观。
  final bool hasAnyFoundation;

  /// 「一键起稿」：还没有正文时，它就是这个页面唯一该按的主按钮。
  /// 分层规则——黑底按钮跟着"当前这一步"走，而不是固定给"继续写作"。
  final VoidCallback? onKickoff;
  final String? kickoffLabel;

  @override
  Widget build(BuildContext context) {
    final typo = RevericTheme.typographyOf(context);
    final palette = OverviewPalette.of(context);
    final latest = _resolveLatestChapter(chapters);
    final lastWritten = lastWrittenChapter;
    final lastSentence = extractLastWrittenSentence(lastWritten?.content);
    final hasChapter = latest != null;
    // 引导态：无章节 且 无任何创作基础（世界观/角色/大纲全空）。
    final isOnboarding = !hasChapter && !hasAnyFoundation;
    final continueLabel = hasChapter
        ? context.t(
            LocaleKeys.workspaceContinueChapter,
            namedArgs: {'number': '${latest.chapterNum ?? "?"}'},
          )
        : context.t(LocaleKeys.workspaceStartFirstChapter);
    // 引导态主按钮：label 与 onPressed 均切换为"先定世界观"引导。
    // 无正文时（且已有简介/基础）主按钮改为「一键起稿」——这是"从零到有骨架"
    // 的当前一步，比"写第一章"更省事，也解决了"找不到起稿入口"。
    final useKickoff = !hasChapter && !isOnboarding && onKickoff != null;
    final primaryLabel = useKickoff
        ? (kickoffLabel ?? context.t(LocaleKeys.flowToolsKickoff))
        : isOnboarding
        ? context.t(LocaleKeys.workspaceOverviewPlanFirst)
        : continueLabel;
    final VoidCallback primaryAction = useKickoff
        ? onKickoff!
        : isOnboarding
        ? () => onSelectionChanged(
            const WorkspaceSelection(section: NovelWorkspaceSection.lore),
          )
        : () => onContinueWriting(continueLabel);
    // 引导态 hint：提示建议创作顺序。
    final hintText = isOnboarding
        ? context.t(LocaleKeys.workspaceOverviewCreationOrder)
        : context.t(LocaleKeys.workspaceContinueWritingHint);
    // 当"上次写到"来源章节不是当前要继续的最新章节时，
    // 在标题里提示用户句子来自更早的一章，避免误以为最新章已写过内容。
    final isLastFromOlderChapter =
        lastWritten != null && latest != null && lastWritten.id != latest.id;
    final lastWroteLabel = isLastFromOlderChapter
        ? context.t(
            LocaleKeys.workspaceLastWroteFromChapter,
            namedArgs: {'number': '${lastWritten.chapterNum ?? "?"}'},
          )
        : context.t(LocaleKeys.workspaceLastWroteText);

    final heroTheme = Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: palette.primary,
            onPrimary: Colors.white,
            outline: palette.line,
          ),
    );

    return Theme(
      data: heroTheme,
      child: LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 600;
        final isWide = constraints.maxWidth > 900;

        return RevericElevatedCard(
          fallback: palette.card,
          borderColor: palette.heroLine,
          clipBehavior: Clip.antiAlias,
          gradientColors: (fill, active) => [
            palette.heroStart,
            palette.heroEnd,
          ],
          child: Stack(
            children: [
              Positioned(
                right: isWide ? constraints.maxWidth * 0.15 : -40,
                top: isCompact ? -50 : -30,
                child: _DecorativeOrb(
                  size: isWide ? 280 : (isCompact ? 180 : 220),
                  color: palette.amber.withValues(alpha: 0.16),
                ),
              ),
              Positioned(
                right: isWide ? constraints.maxWidth * 0.35 : 60,
                bottom: isCompact ? -40 : -60,
                child: _DecorativeOrb(
                  size: isWide ? 200 : (isCompact ? 120 : 160),
                  color: palette.accent.withValues(alpha: 0.10),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  isCompact ? RevericSpacing.x2l : RevericSpacing.x4l,
                  isCompact ? RevericSpacing.x2l : RevericSpacing.x4l,
                  isCompact ? RevericSpacing.x2l : RevericSpacing.x4l,
                  isCompact ? RevericSpacing.x2l : RevericSpacing.x4l,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        RevericIcon(
                          RevericIcons.eco_outlined,
                          size: 18,
                          color: palette.primary,
                        ),
                        const SizedBox(width: RevericSpacing.sm),
                        Text(
                          context.t(LocaleKeys.workspaceContinueWriting),
                          style: typo.uiSemibold.copyWith(
                            color: palette.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: RevericSpacing.x2l),
                    Text(
                      lastWroteLabel,
                      style: typo.uiSmall.copyWith(color: palette.heroMuted),
                    ),
                    const SizedBox(height: RevericSpacing.md),
                    Text(
                      lastSentence ??
                          context.t(LocaleKeys.workspaceLastWroteEmpty),
                      style: palette.serifTitle(
                        typo.heading2.copyWith(
                          color: palette.heroInk,
                          height: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: RevericSpacing.md),
                    Text(
                      hintText,
                      style: typo.uiSmall.copyWith(color: palette.heroMuted),
                    ),
                    const SizedBox(height: RevericSpacing.x2l),
                    if (isCompact)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RevericButton.primary(
                            onPressed: primaryAction,
                            icon: RevericIcons.create_outlined,
                            label: primaryLabel,
                          ),
                          const SizedBox(height: RevericSpacing.sm),
                          Wrap(
                            spacing: RevericSpacing.md,
                            runSpacing: RevericSpacing.xs,
                            children: _secondaryLinks(context, useKickoff),
                          ),
                        ],
                      )
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          RevericButton.primary(
                            onPressed: primaryAction,
                            icon: RevericIcons.create_outlined,
                            label: primaryLabel,
                          ),
                          const SizedBox(width: RevericSpacing.x2l),
                          Expanded(
                            child: Wrap(
                              spacing: RevericSpacing.md,
                              runSpacing: RevericSpacing.xs,
                              children: _secondaryLinks(context, useKickoff),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
      ),
    );
  }

  /// hero 的次要入口统一降为 L3 文字链（分层规则：主按钮之外不再出现白底按钮）。
  /// 起稿成为主按钮时，"自己写第一章"退到这里，仍是可点的，只是不再抢第一眼。
  List<Widget> _secondaryLinks(BuildContext context, bool useKickoff) {
    return [
      if (useKickoff)
        RevericButton.secondary(
          size: RevericButtonSize.compact,
          icon: RevericIcons.edit_outlined,
          label: context.t(LocaleKeys.workspaceStartFirstChapter),
          onPressed: () =>
              onContinueWriting(context.t(LocaleKeys.workspaceStartFirstChapter)),
        ),
      RevericButton.secondary(
        size: RevericButtonSize.compact,
        icon: RevericIcons.list_alt_outlined,
        label: context.t(LocaleKeys.workspaceViewOutline),
        onPressed: () => onSelectionChanged(
          const WorkspaceSelection(
            section: NovelWorkspaceSection.outlines,
            isViewingAllOutlines: true,
          ),
        ),
      ),
      RevericButton.secondary(
        size: RevericButtonSize.compact,
        icon: RevericIcons.public_outlined,
        label: context.t(LocaleKeys.workspaceBrowseSettings),
        onPressed: () => onSelectionChanged(
          const WorkspaceSelection(section: NovelWorkspaceSection.lore),
        ),
      ),
    ];
  }

  Chapter? _resolveLatestChapter(List<Chapter> chapters) {
    final filtered = chapters.where((c) => c.isNumberedChapter).toList();
    if (filtered.isEmpty) {
      return null;
    }
    filtered.sort((a, b) {
      final an = a.chapterNum ?? 0;
      final bn = b.chapterNum ?? 0;
      return bn.compareTo(an);
    });
    return filtered.first;
  }
}

class _DecorativeOrb extends StatelessWidget {
  const _DecorativeOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      ),
    );
  }
}
