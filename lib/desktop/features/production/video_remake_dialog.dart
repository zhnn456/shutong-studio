// 职责: 视频复刻 / 视频二创一键预设对话框 — 选择预设与支持参考视频的模型，预览草稿提示词、
//       时长与画幅，覆盖用户已有提示词前需确认；只保存草稿不发起请求。
// 关联文件:
//   lib/shared/models/production/video_remake.dart
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/desktop/features/production/node_bar.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
//   .agents/rules/error-handling.md
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/video_remake.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/video_tool_orchestrator.dart';
import '../../../shared/theme/theme.dart';
import 'history_region.dart';
import 'support.dart';

Future<void> showProductionVideoRemakeDialog(
  BuildContext context, {
  required ProductionCanvasService service,
  required CanvasNode node,
  required List<VideoRemakeModelOption> models,
  required List<VideoRemakeReference> references,
  int? sourceDurationMs,
  List<VideoRemakeCue> cues = const [],
  String existingPrompt = '',
  ValueChanged<CanvasNode>? onCreated,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _VideoRemakeDialog(
    service: service,
    node: node,
    models: models,
    references: references,
    sourceDurationMs: sourceDurationMs,
    cues: cues,
    existingPrompt: existingPrompt,
    onCreated: onCreated,
  ),
);

class _VideoRemakeDialog extends ConsumerStatefulWidget {
  const _VideoRemakeDialog({
    required this.service,
    required this.node,
    required this.models,
    required this.references,
    required this.sourceDurationMs,
    required this.cues,
    required this.existingPrompt,
    this.onCreated,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final List<VideoRemakeModelOption> models;
  final List<VideoRemakeReference> references;
  final int? sourceDurationMs;
  final List<VideoRemakeCue> cues;
  final String existingPrompt;
  final ValueChanged<CanvasNode>? onCreated;

  @override
  ConsumerState<_VideoRemakeDialog> createState() => _VideoRemakeDialogState();
}

class _VideoRemakeDialogState extends ConsumerState<_VideoRemakeDialog> {
  VideoRemakePreset _preset = VideoRemakePreset.remake;
  late List<VideoRemakeModelOption> _models;
  VideoRemakeModelOption? _model;
  late final List<VideoRemakeReferenceRole?> _roleOverrides;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _models = videoRemakeModels(widget.models);
    _model = _models.firstOrNull;
    _roleOverrides = [for (final reference in widget.references) reference.role];
  }

  List<VideoRemakeReference> _references() => [
    for (var i = 0; i < widget.references.length; i++)
      VideoRemakeReference(
        assetId: widget.references[i].assetId,
        name: widget.references[i].name,
        role: _roleOverrides[i],
        tags: widget.references[i].tags,
      ),
  ];

  VideoRemakeDraft _draft() => buildVideoRemakeDraft(
    preset: _preset,
    sourceVideoAssetId: widget.node.mediaAssetId ?? widget.node.clipId ?? '',
    references: _references(),
    cues: widget.cues,
    model: _model,
    sourceDurationMs: widget.sourceDurationMs,
  );

  Future<void> _save() async {
    if (_busy) return;
    final draft = _draft();
    if (!draft.canSubmit) return;
    if (widget.existingPrompt.trim().isNotEmpty) {
      final confirmed = await showRevericDialog<bool>(
        context: context,
        builder: (dialogContext) => RevericDialog(
          title: dialogContext.t(LocaleKeys.productionRemakeConfirmTitle),
          content: Text(
            dialogContext.t(LocaleKeys.productionRemakeConfirmBody),
            style: RevericTheme.typographyOf(dialogContext).uiSmall,
          ),
          actions: [
            RevericButton.text(
              label: dialogContext.t(LocaleKeys.commonCancel),
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            RevericButton.primary(
              label: dialogContext.t(LocaleKeys.productionRemakeConfirmOverwrite),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await productionRun(context, () async {
        final saved = await recordProductionChange<CanvasNode>(
          context,
          [widget.node.id],
          () => VideoToolOrchestrator().saveVideoRemakeDraft(
            widget.service,
            widget.node.id,
            draft,
            overwritePrompt: true,
          ),
        );
        if (mounted) {
          widget.onCreated?.call(saved);
          Navigator.of(context).pop();
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final draft = _draft();
    final hasModel = _models.isNotEmpty;
    return RevericDialog(
      title: context.t(LocaleKeys.productionVideoRemake),
      width: 640,
      content: SizedBox(
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: RevericSpacing.xs,
              children: [
                for (final preset in VideoRemakePreset.values)
                  ChoiceChip(
                    label: Text(
                      context.t(_presetKey(preset)),
                      style: typo.uiTiny,
                    ),
                    selected: _preset == preset,
                    onSelected: (_) => setState(() => _preset = preset),
                  ),
              ],
            ),
            const SizedBox(height: RevericSpacing.sm),
            if (!hasModel)
              Text(
                context.t(LocaleKeys.productionRemakeNoModel),
                style: typo.uiSmall.copyWith(color: colors.error),
              )
            else
              DropdownButtonFormField<VideoRemakeModelOption>(
                initialValue: _model,
                isExpanded: true,
                items: [
                  for (final model in _models)
                    DropdownMenuItem(
                      value: model,
                      child: Text(
                        model.label.isEmpty
                            ? model.modelId
                            : '${model.label} · ${model.modelId}',
                        style: typo.uiSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _model = value),
              ),
            const SizedBox(height: RevericSpacing.sm),
            if (draft.canSubmit)
              Text(
                '${draft.durationSeconds ?? '-'}s · ${draft.ratio ?? '-'} · ${draft.resolution ?? '-'}',
                style: typo.uiTiny.copyWith(color: colors.textSubtle),
              ),
            for (final warning in draft.warnings)
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.xxs),
                child: Text(
                  _warningText(warning),
                  style: typo.uiTiny.copyWith(color: colors.textSubtle),
                ),
              ),
            if (widget.references.isNotEmpty) ...[
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.productionRemakeReferencesTitle),
                style: typo.uiTiny.copyWith(color: colors.textSubtle),
              ),
              const SizedBox(height: RevericSpacing.xxs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 96),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < widget.references.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.references[i].name,
                                  style: typo.uiSmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: RevericSpacing.xs),
                              SizedBox(
                                width: 132,
                                child: DropdownButton<VideoRemakeReferenceRole?>(
                                  value: _roleOverrides[i],
                                  hint: Text(
                                    context.t(
                                      LocaleKeys.productionRemakeRoleAuto,
                                    ),
                                    style: typo.uiTiny,
                                  ),
                                  isExpanded: true,
                                  isDense: true,
                                  items: [
                                    DropdownMenuItem<VideoRemakeReferenceRole?>(
                                      value: null,
                                      child: Text(
                                        context.t(
                                          LocaleKeys.productionRemakeRoleAuto,
                                        ),
                                        style: typo.uiTiny,
                                      ),
                                    ),
                                    for (final role
                                        in VideoRemakeReferenceRole.values)
                                      DropdownMenuItem<VideoRemakeReferenceRole?>(
                                        value: role,
                                        child: Text(
                                          _roleLabel(role),
                                          style: typo.uiTiny,
                                        ),
                                      ),
                                  ],
                                  onChanged: (value) =>
                                      setState(() => _roleOverrides[i] = value),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            if (draft.assignments.isNotEmpty) ...[
              const SizedBox(height: RevericSpacing.sm),
              Wrap(
                spacing: RevericSpacing.xs,
                runSpacing: RevericSpacing.xs,
                children: [
                  for (final entry in draft.assignments.entries)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${_roleLabel(entry.key)}: ${entry.value.join('、')}',
                        style: typo.uiTiny,
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: RevericSpacing.sm),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(RevericSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(RevericRadius.card),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    draft.prompt.isEmpty
                        ? context.t(LocaleKeys.productionRemakeUnavailable)
                        : draft.prompt,
                    style: typo.uiSmall.copyWith(color: colors.textPrimary),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.productionRemakeSaveDraft),
          onPressed: draft.canSubmit && !_busy ? _save : null,
        ),
      ],
    );
  }

  String _warningText(String warning) {
    if (warning == 'missing_source_video') {
      return context.t(LocaleKeys.productionRemakeWarningMissingSource);
    }
    if (warning == 'no_reference_video_model') {
      return context.t(LocaleKeys.productionRemakeWarningNoModel);
    }
    if (warning == 'reference_video_unsupported') {
      return context.t(LocaleKeys.productionRemakeWarningUnsupported);
    }
    if (warning == 'no_role_assigned_references') {
      return context.t(LocaleKeys.productionRemakeWarningNoRole);
    }
    const unassignedPrefix = 'unassigned_reference:';
    if (warning.startsWith(unassignedPrefix)) {
      return context.t(
        LocaleKeys.productionRemakeWarningUnassigned,
        namedArgs: {'name': warning.substring(unassignedPrefix.length)},
      );
    }
    const limitPrefix = 'reference_image_limit:';
    if (warning.startsWith(limitPrefix)) {
      return context.t(
        LocaleKeys.productionRemakeWarningLimit,
        namedArgs: {'name': warning.substring(limitPrefix.length)},
      );
    }
    return context.t(
      LocaleKeys.productionRemakeWarning,
      namedArgs: {'warning': warning},
    );
  }

  String _presetKey(VideoRemakePreset preset) => switch (preset) {
    VideoRemakePreset.remake => LocaleKeys.productionRemakePresetRemake,
    VideoRemakePreset.elementReplace =>
      LocaleKeys.productionRemakePresetElement,
    VideoRemakePreset.styleTransfer => LocaleKeys.productionRemakePresetStyle,
  };

  String _roleLabel(VideoRemakeReferenceRole role) => switch (role) {
    VideoRemakeReferenceRole.character =>
      context.t(LocaleKeys.productionRemakeRoleCharacter),
    VideoRemakeReferenceRole.scene =>
      context.t(LocaleKeys.productionRemakeRoleScene),
    VideoRemakeReferenceRole.prop =>
      context.t(LocaleKeys.productionRemakeRoleProp),
    VideoRemakeReferenceRole.style =>
      context.t(LocaleKeys.productionRemakeRoleStyle),
  };
}
