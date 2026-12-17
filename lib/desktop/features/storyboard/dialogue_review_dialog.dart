// 职责: 对白审稿弹窗：对比剧本原文与集内分镜段对白，展示缺失/多出/重复/顺序/角色问题并定位到段。
// 关联文件:
//   lib/shared/services/storyboard/continuity_service.dart
//   lib/shared/models/production/continuity.dart
//   lib/desktop/features/storyboard/region.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/continuity.dart';
import '../../../shared/services/storyboard/continuity_service.dart';
import '../../../shared/services/storyboard/service.dart';
import '../../../shared/theme/theme.dart';

Future<void> showStoryboardDialogueReviewDialog(
  BuildContext context, {
  required StoryboardService service,
  required String episodeId,
  required ValueChanged<String> onLocate,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _DialogueReviewDialog(
    service: service,
    episodeId: episodeId,
    onLocate: onLocate,
  ),
);

String _kindLabel(BuildContext context, DialogueIssueKind kind) =>
    switch (kind) {
      DialogueIssueKind.missing =>
        context.t(LocaleKeys.storyboardDialogueIssueMissing),
      DialogueIssueKind.extra =>
        context.t(LocaleKeys.storyboardDialogueIssueExtra),
      DialogueIssueKind.duplicate =>
        context.t(LocaleKeys.storyboardDialogueIssueDuplicate),
      DialogueIssueKind.order =>
        context.t(LocaleKeys.storyboardDialogueIssueOrder),
      DialogueIssueKind.characterMismatch =>
        context.t(LocaleKeys.storyboardDialogueIssueCharacter),
    };

String _issueMessage(BuildContext context, DialogueReviewIssue issue) {
  final character = issue.character ?? '';
  return switch (issue.kind) {
    DialogueIssueKind.missing => context.t(
      LocaleKeys.storyboardDialogueIssueMissingMessage,
      namedArgs: {'character': character, 'text': issue.expected ?? ''},
    ),
    DialogueIssueKind.extra => context.t(
      LocaleKeys.storyboardDialogueIssueExtraMessage,
      namedArgs: {'character': character, 'text': issue.actual ?? ''},
    ),
    DialogueIssueKind.duplicate => context.t(
      LocaleKeys.storyboardDialogueIssueDuplicateMessage,
      namedArgs: {'character': character, 'text': issue.actual ?? ''},
    ),
    DialogueIssueKind.order => context.t(
      LocaleKeys.storyboardDialogueIssueOrderMessage,
      namedArgs: {'character': character, 'text': issue.expected ?? ''},
    ),
    DialogueIssueKind.characterMismatch => context.t(
      LocaleKeys.storyboardDialogueIssueCharacterMessage,
      namedArgs: {
        'expected': issue.expected ?? '',
        'actual': issue.actual ?? '',
      },
    ),
  };
}

class _DialogueReviewDialog extends HookConsumerWidget {
  const _DialogueReviewDialog({
    required this.service,
    required this.episodeId,
    required this.onLocate,
  });

  final StoryboardService service;
  final String episodeId;
  final ValueChanged<String> onLocate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final continuity = useMemoized(() => ContinuityService(service), [service]);
    final review = useFuture(
      useMemoized(() async {
        final source = await continuity.scriptSourceForEpisode(episodeId);
        return continuity.reviewEpisode(episodeId, source);
      }, [continuity, episodeId]),
      preserveState: true,
    );
    final result = review.data;
    final Widget body;
    if (review.hasError) {
      body = Text(
        context.t(LocaleKeys.storyboardError),
        style: typo.ui.copyWith(color: colors.error),
      );
    } else if (result == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (result.ok) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.t(
              LocaleKeys.storyboardDialogueReviewSummary,
              namedArgs: {
                'expected': '${result.expectedCount}',
                'actual': '${result.actualCount}',
                'issues': '0',
              },
            ),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(LocaleKeys.storyboardDialogueReviewOk),
            style: typo.bodySmall.copyWith(color: colors.textPrimary),
          ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.t(
              LocaleKeys.storyboardDialogueReviewSummary,
              namedArgs: {
                'expected': '${result.expectedCount}',
                'actual': '${result.actualCount}',
                'issues': '${result.issues.length}',
              },
            ),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.md),
          for (var i = 0; i < result.issues.length; i++) ...[
            Container(
              key: ValueKey('dialogue-review-issue-$i'),
              padding: const EdgeInsets.symmetric(
                horizontal: RevericSpacing.md,
                vertical: RevericSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceDim,
                borderRadius: BorderRadius.circular(RevericRadius.large),
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: colors.warningText.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(RevericRadius.small),
                    ),
                    child: Text(
                      _kindLabel(context, result.issues[i].kind),
                      style: typo.uiTiny.copyWith(color: colors.warningText),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Expanded(
                    child: SelectableText(
                      _issueMessage(context, result.issues[i]),
                      style: typo.bodySmall.copyWith(color: colors.textPrimary),
                    ),
                  ),
                  if (result.issues[i].segmentId != null)
                    RevericButton.text(
                      label: context.t(
                        LocaleKeys.storyboardDialogueReviewLocate,
                      ),
                      size: RevericButtonSize.compact,
                      onPressed: () {
                        final segmentId = result.issues[i].segmentId!;
                        Navigator.of(context).pop();
                        onLocate(segmentId);
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: RevericSpacing.xs),
          ],
        ],
      );
    }
    return RevericDialog(
      title: context.t(LocaleKeys.storyboardDialogueReviewTitle),
      width: 680,
      content: body,
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
