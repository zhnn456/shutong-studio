// 职责: 导演预演弹窗：按绑定上镜/尾帧接戏/单段试跑三种预设展示试跑计划，不写库、不发起生成。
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
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/continuity.dart';
import '../../../shared/services/storyboard/continuity_service.dart';
import '../../../shared/services/storyboard/service.dart';
import '../../../shared/theme/theme.dart';

Future<void> showStoryboardDirectorRehearsalDialog(
  BuildContext context, {
  required StoryboardService service,
  required ProductionClipRow clip,
  Future<void> Function(String prompt)? onApplyPrompt,
  VoidCallback? onGenerateClip,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _DirectorRehearsalDialog(
    service: service,
    clip: clip,
    onApplyPrompt: onApplyPrompt,
    onGenerateClip: onGenerateClip,
  ),
);

String _presetLabel(BuildContext context, DirectorPreset preset) =>
    switch (preset) {
      DirectorPreset.bindPrevious =>
        context.t(LocaleKeys.storyboardDirectorPresetBindPrevious),
      DirectorPreset.tailFrameMatch =>
        context.t(LocaleKeys.storyboardDirectorPresetTailFrame),
      DirectorPreset.singleSegmentRehearsal =>
        context.t(LocaleKeys.storyboardDirectorPresetSingle),
    };

class _DirectorRehearsalDialog extends HookConsumerWidget {
  const _DirectorRehearsalDialog({
    required this.service,
    required this.clip,
    this.onApplyPrompt,
    this.onGenerateClip,
  });

  final StoryboardService service;
  final ProductionClipRow clip;
  final Future<void> Function(String prompt)? onApplyPrompt;
  final VoidCallback? onGenerateClip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final continuity = useMemoized(() => ContinuityService(service), [service]);
    final preset = useState(DirectorPreset.bindPrevious);
    final applying = useState(false);
    final plan = useFuture(
      useMemoized(
        () => continuity.rehearsalPlan(clip.id, preset.value),
        [continuity, clip.id, preset.value],
      ),
      preserveState: true,
    );
    final data = plan.data;
    final range = [
      if (data?.clipInMs != null) '${data!.clipInMs} ms',
      if (data?.clipOutMs != null) '${data!.clipOutMs} ms',
    ].join(' → ');
    return RevericDialog(
      title: context.t(LocaleKeys.storyboardDirectorRehearsal),
      width: 680,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: RevericSpacing.xs,
            runSpacing: RevericSpacing.xs,
            children: [
              for (final item in DirectorPreset.values)
                RevericButton.text(
                  key: ValueKey('director-preset-${item.value}'),
                  icon: preset.value == item ? RevericIcons.check : null,
                  label: _presetLabel(context, item),
                  size: RevericButtonSize.compact,
                  onPressed: () => preset.value = item,
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(LocaleKeys.storyboardDirectorRehearsalNote),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.md),
          if (plan.hasError)
            Text(
              context.t(LocaleKeys.storyboardError),
              style: typo.ui.copyWith(color: colors.error),
            )
          else if (data == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            _field(
              context,
              LocaleKeys.storyboardDirectorRehearsalContinuity,
              data.continuityFromClipId ?? context.t(LocaleKeys.storyboardDirectorRehearsalNone),
            ),
            _field(
              context,
              LocaleKeys.storyboardDirectorRehearsalFirstFrame,
              data.firstFrameAssetId ?? context.t(LocaleKeys.storyboardDirectorRehearsalNone),
            ),
            _field(
              context,
              LocaleKeys.storyboardDirectorRehearsalInputs,
              '${data.inputs.length}',
            ),
            if (range.isNotEmpty)
              _field(
                context,
                LocaleKeys.storyboardDirectorRehearsalClipRange,
                range,
              ),
            const SizedBox(height: RevericSpacing.xs),
            Text(
              context.t(LocaleKeys.storyboardDirectorRehearsalPrompt),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: RevericSpacing.xs),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(RevericSpacing.sm),
              decoration: BoxDecoration(
                color: colors.surfaceDim,
                borderRadius: BorderRadius.circular(RevericRadius.large),
                border: Border.all(color: colors.borderSubtle),
              ),
              child: SelectableText(
                data.prompt,
                style: typo.bodySmall.copyWith(color: colors.textPrimary),
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (onApplyPrompt != null)
          RevericButton.secondary(
            key: const ValueKey('director-apply-prompt'),
            label: context.t(LocaleKeys.storyboardDirectorApplyPrompt),
            onPressed: data == null || applying.value
                ? null
                : () async {
                    applying.value = true;
                    try {
                      await onApplyPrompt!(data.prompt);
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    } finally {
                      applying.value = false;
                    }
                  },
          ),
        if (onGenerateClip != null)
          RevericButton.primary(
            key: const ValueKey('director-generate-clip'),
            label: context.t(LocaleKeys.storyboardDirectorGenerateClip),
            onPressed: applying.value
                ? null
                : () {
                    Navigator.of(context).pop();
                    onGenerateClip!();
                  },
          ),
        RevericButton.text(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _field(BuildContext context, String labelKey, String value) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(
              context.t(labelKey),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSmall.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
