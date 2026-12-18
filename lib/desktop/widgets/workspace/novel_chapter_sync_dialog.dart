// 职责: 「按总纲拆章」的差异清单弹窗 — 先把要建多少章、跳多少章、新建哪些卷摆清楚，
//        作者确认后才去落库。解决"AI 直接写库、作者不知道动了什么"。
// 关联文件:
//   lib/shared/services/outline_chapter_skeleton.dart（骨架 / 差异模型）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（调用方）
//   lib/shared/localization/locale_keys.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:flutter/material.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/outline_chapter_skeleton.dart';
import '../../../shared/theme/theme.dart';

/// 打开差异清单；返回 true 表示作者点了「建这 N 章」。
Future<bool> showOutlineChapterSyncDialog(
  BuildContext context, {
  required OutlineSkeletonPlan plan,
  required OutlineSkeletonDiff diff,
  int previewLimit = 14,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => _OutlineChapterSyncDialog(
      plan: plan,
      diff: diff,
      previewLimit: previewLimit,
    ),
  );
  return confirmed ?? false;
}

class _OutlineChapterSyncDialog extends StatelessWidget {
  const _OutlineChapterSyncDialog({
    required this.plan,
    required this.diff,
    required this.previewLimit,
  });

  final OutlineSkeletonPlan plan;
  final OutlineSkeletonDiff diff;
  final int previewLimit;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final preview = diff.toCreate.take(previewLimit).toList();
    final hasCreate = diff.toCreate.isNotEmpty;

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RevericRadius.xl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.x4l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.t(LocaleKeys.workspaceOutlineSplitTitle),
                style: typo.heading2.copyWith(color: colors.textPrimary),
              ),
              const SizedBox(height: RevericSpacing.md),
              Text(
                context.t(
                  LocaleKeys.workspaceOutlineSplitIntro,
                  namedArgs: {
                    'total': '${plan.chapterCount}',
                    'existing': '${diff.alreadyExists}',
                    'create': '${diff.toCreate.length}',
                  },
                ),
                style: typo.body.copyWith(color: colors.textSecondary),
              ),
              if (diff.newVolumes.isNotEmpty) ...[
                const SizedBox(height: RevericSpacing.sm),
                Text(
                  context.t(
                    LocaleKeys.workspaceOutlineSplitNewVolumes,
                    namedArgs: {'volumes': diff.newVolumes.join('、')},
                  ),
                  style: typo.uiSmall.copyWith(color: colors.textSecondary),
                ),
              ],
              if (!hasCreate) ...[
                const SizedBox(height: RevericSpacing.md),
                Text(
                  context.t(LocaleKeys.workspaceOutlineSplitNoCreate),
                  style: typo.body.copyWith(color: colors.textSecondary),
                ),
              ] else ...[
                const SizedBox(height: RevericSpacing.x2l),
                Text(
                  context.t(
                    LocaleKeys.workspaceOutlineSplitPreview,
                    namedArgs: {'count': '${preview.length}'},
                  ),
                  style: typo.uiSmall.copyWith(color: colors.textTertiary),
                ),
                const SizedBox(height: RevericSpacing.sm),
                Flexible(
                  child: Container(
                    decoration: BoxDecoration(
                      color: colors.surfaceDim,
                      borderRadius: BorderRadius.circular(RevericRadius.x2l),
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(
                        vertical: RevericSpacing.sm,
                      ),
                      itemCount: preview.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        color: colors.borderSubtle,
                      ),
                      itemBuilder: (context, index) {
                        final chapter = preview[index];
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: RevericSpacing.md,
                            vertical: RevericSpacing.sm,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 56,
                                child: Text(
                                  '${chapter.num}',
                                  style: typo.uiSmall.copyWith(
                                    color: colors.textTertiary,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      chapter.displayTitle,
                                      style: typo.body.copyWith(
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                    if (chapter.summary.isNotEmpty)
                                      Text(
                                        chapter.summary,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: typo.uiSmall.copyWith(
                                          color: colors.textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (chapter.volume.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: RevericSpacing.sm,
                                  ),
                                  child: Text(
                                    chapter.volume,
                                    style: typo.uiSmall.copyWith(
                                      color: colors.textTertiary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
              const SizedBox(height: RevericSpacing.x3l),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(context.t(LocaleKeys.workspaceOutlineSplitCancel)),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  FilledButton(
                    onPressed: hasCreate
                        ? () => Navigator.of(context).pop(true)
                        : null,
                    child: Text(
                      context.t(
                        LocaleKeys.workspaceOutlineSplitConfirm,
                        namedArgs: {'count': '${diff.toCreate.length}'},
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
