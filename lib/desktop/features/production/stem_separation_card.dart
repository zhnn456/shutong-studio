// 职责: 展示人声/伴奏分离的非阻塞浮层任务卡（收起/取消/重试/查看结果），不抢输入焦点。
// 关联文件:
//   lib/shared/models/production/audio_stems.dart
//   lib/shared/providers/production_media.dart
//   lib/desktop/features/production/region.dart
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/audio_stems.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/theme/theme.dart';

class StemSeparationTaskCards extends HookConsumerWidget {
  const StemSeparationTaskCards({
    super.key,
    required this.onViewResult,
  });

  final Future<void> Function(String nodeId) onViewResult;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hub = ref.watch(stemSeparationTaskHubProvider);
    useListenable(hub);
    if (hub.tasks.isEmpty) return const SizedBox.shrink();
    final colors = RevericTheme.colorsOf(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final task in hub.tasks)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _TaskCard(
                  task: task,
                  colors: colors,
                  onViewResult: (result) => onViewResult(result.vocalNodeId),
                  onDismiss: () => hub.remove(task),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.task,
    required this.colors,
    required this.onViewResult,
    required this.onDismiss,
  });

  final StemSeparationTaskController task;
  final RevericColors colors;
  final Future<void> Function(StemSeparationTaskResult result) onViewResult;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: task,
      builder: (context, _) {
        final result = task.result;
        final statusText = switch (task.state) {
          StemTaskState.running => context.t(
            LocaleKeys.productionStemRunning,
          ),
          StemTaskState.done => context.t(LocaleKeys.productionStemDone),
          StemTaskState.failed => task.errorCode == null
              ? context.t(LocaleKeys.productionStemFailed)
              : context.t(
                  LocaleKeys.productionStemFailedWith,
                  namedArgs: {'reason': _reason(context, task.errorCode!)},
                ),
          StemTaskState.cancelled => context.t(
            LocaleKeys.productionStemCancelled,
          ),
        };
        return Material(
          color: colors.surface,
          elevation: 4,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (task.isRunning)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    if (task.isRunning) const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RevericTheme.typographyOf(context).bodySmall,
                      ),
                    ),
                    RevericIconButton(
                      icon: task.collapsed
                          ? RevericIcons.expand_more_rounded
                          : RevericIcons.expand_more,
                      tooltip: task.collapsed
                          ? context.t(LocaleKeys.productionStemExpand)
                          : context.t(LocaleKeys.productionStemCollapse),
                      onPressed: task.toggleCollapsed,
                    ),
                  ],
                ),
                if (!task.collapsed) ...[
                  const SizedBox(height: 4),
                  Text(
                    statusText,
                    style: RevericTheme.typographyOf(context).bodySmall
                        .copyWith(color: colors.textSecondary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.t(LocaleKeys.productionStemCenterNote),
                    style: RevericTheme.typographyOf(context).uiTiny.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (task.isRunning)
                        TextButton(
                          onPressed: task.cancel,
                          child: Text(context.t(LocaleKeys.commonCancel)),
                        ),
                      if (task.canRetry)
                        TextButton(
                          onPressed: task.retry,
                          child: Text(context.t(LocaleKeys.commonRetry)),
                        ),
                      if (task.state == StemTaskState.done && result != null)
                        TextButton(
                          onPressed: () => onViewResult(result),
                          child: Text(
                            context.t(LocaleKeys.productionStemViewResult),
                          ),
                        ),
                      if (!task.isRunning)
                        TextButton(
                          onPressed: onDismiss,
                          child: Text(context.t(LocaleKeys.commonClose)),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  String _reason(BuildContext context, String code) {
    return switch (code) {
      'stem_duration_limit' => context.t(
        LocaleKeys.productionStemTooLong,
      ),
      'stem_size_limit' => context.t(LocaleKeys.productionStemTooLarge),
      'stem_mono_unsupported' => context.t(
        LocaleKeys.productionStemMonoUnsupported,
      ),
      'stem_no_audio' => context.t(LocaleKeys.productionVideoNoAudio),
      'stem_unavailable' => context.t(LocaleKeys.productionStemUnavailable),
      'cancelled' => context.t(LocaleKeys.productionStemCancelled),
      _ => code,
    };
  }
}
