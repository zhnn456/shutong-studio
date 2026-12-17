// 职责: AI 艺术评审对话框：抽取图片/视频帧、调用视觉模型、展示结构化报告并一键回填建议。
// 关联文件:
//   lib/shared/services/ai/art_critique_service.dart
//   lib/shared/services/production/art_critique_records.dart
//   lib/shared/providers/production_prompt_assistant.dart
//   lib/desktop/features/production/node_bar.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/art_critique.dart';
import '../../../shared/providers/production_prompt_assistant.dart';
import '../../../shared/services/ai/art_critique_service.dart';
import '../../../shared/services/production/art_critique_records.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';

Future<void> showProductionArtCritiqueDialog(
  BuildContext context, {
  required ProductionCanvasService service,
  required CanvasNode node,
  required String prompt,
  required String? assetPath,
  required String? assetType,
  Future<void> Function(String prompt)? onApplyPrompt,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _ArtCritiqueDialog(
    service: service,
    node: node,
    prompt: prompt,
    assetPath: assetPath,
    assetType: assetType,
    onApplyPrompt: onApplyPrompt,
  ),
);

class _ArtCritiqueDialog extends HookConsumerWidget {
  const _ArtCritiqueDialog({
    required this.service,
    required this.node,
    required this.prompt,
    required this.assetPath,
    required this.assetType,
    required this.onApplyPrompt,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final String prompt;
  final String? assetPath;
  final String? assetType;
  final Future<void> Function(String prompt)? onApplyPrompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final opener = ref.watch(promptAssistantClientOpenerProvider);
    final serviceCritique = useMemoized(
      () => ArtCritiqueService(openClient: opener),
      [opener],
    );
    final loading = useState(false);
    final saving = useState(false);
    final available = useState<bool?>(null);
    final error = useState<String?>(null);
    final report = useState<ArtCritiqueReport?>(null);
    final instruction = useTextEditingController();

    useEffect(() {
      serviceCritique.checkAvailability().then((reason) {
        if (available.value == null) available.value = reason == null;
      });
      return null;
    }, [serviceCritique]);

    Future<Uint8List?> loadImage() async {
      final path = assetPath;
      if (path == null || path.isEmpty) return null;
      final file = File(path);
      if (!await file.exists()) return null;
      if (assetType == 'video') {
        final frame = await service.library.media.extractFrame(
          path,
          at: const Duration(milliseconds: 500),
        );
        try {
          return await frame.file.readAsBytes();
        } finally {
          await frame.dispose();
        }
      }
      return file.readAsBytes();
    }

    Future<void> runCritique() async {
      if (loading.value) return;
      loading.value = true;
      error.value = null;
      try {
        final bytes = await loadImage();
        if (bytes == null) {
          throw const FormatException('asset_unavailable');
        }
        final mime = assetType == 'video'
            ? 'image/png'
            : (assetPath!.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
        final result = await serviceCritique.critique(
          imageBytes: bytes,
          mimeType: mime,
          prompt: prompt,
          mediaKind: assetType ?? 'image',
          extraInstruction: instruction.text,
        );
        report.value = result;
        await ArtCritiqueRecords(service).save(node.id, result);
      } on ArtCritiqueUnavailableException catch (e) {
        error.value = context.t(
          LocaleKeys.productionArtCritiqueUnavailable,
          namedArgs: {'reason': e.reason},
        );
      } catch (e) {
        error.value = context.t(
          LocaleKeys.productionArtCritiqueFailed,
          namedArgs: {'reason': '$e'},
        );
      } finally {
        loading.value = false;
      }
    }

    Future<void> applySuggestion(String suggestion) async {
      final apply = onApplyPrompt;
      if (apply == null || saving.value) return;
      saving.value = true;
      try {
        final next = ArtCritiqueReport.applySuggestionToPrompt(
          prompt,
          suggestion,
        );
        await apply(next);
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      } finally {
        saving.value = false;
      }
    }

    final current = report.value;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return RevericDialog(
      title: context.t(LocaleKeys.productionArtCritique),
      width: 560,
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                prompt.trim().isEmpty
                    ? context.t(LocaleKeys.productionArtCritiqueNoPrompt)
                    : prompt.trim(),
                style: typo.bodySmall.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: 10),
              RevericTextField(
                fieldKey: const ValueKey('art-critique-instruction'),
                controller: instruction,
                hintText: context.t(
                  LocaleKeys.productionArtCritiqueInstructionHint,
                ),
              ),
              const SizedBox(height: 10),
              if (available.value == false)
                Text(
                  context.t(LocaleKeys.productionArtCritiqueUnavailableTitle),
                  style: typo.bodySmall.copyWith(color: colors.error),
                ),
              if (error.value != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error.value!,
                    style: typo.bodySmall.copyWith(color: colors.error),
                  ),
                ),
              if (loading.value)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: LinearProgressIndicator(),
                ),
              if (current != null) ...[
                const SizedBox(height: 12),
                if (current.summary.isNotEmpty)
                  Text(
                    current.summary,
                    style: typo.body,
                  ),
                for (final entry in [
                  (
                    context.t(LocaleKeys.productionArtCritiqueStrengths),
                    current.strengths,
                  ),
                  (
                    context.t(LocaleKeys.productionArtCritiqueProblems),
                    current.problems,
                  ),
                ])
                  if (entry.$2.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(entry.$1, style: typo.uiMedium),
                    const SizedBox(height: 4),
                    for (final item in entry.$2)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('· $item', style: typo.bodySmall),
                      ),
                  ],
                if (current.suggestions.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    context.t(LocaleKeys.productionArtCritiqueSuggestions),
                    style: typo.uiMedium,
                  ),
                  const SizedBox(height: 4),
                  for (final suggestion in current.suggestions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              '· $suggestion',
                              style: typo.bodySmall,
                            ),
                          ),
                          if (onApplyPrompt != null)
                            RevericButton.text(
                              label: context.t(
                                LocaleKeys.productionArtCritiqueApply,
                              ),
                              size: RevericButtonSize.compact,
                              onPressed: saving.value
                                  ? null
                                  : () => applySuggestion(suggestion),
                            ),
                        ],
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.productionArtCritiqueRun),
          onPressed: loading.value || available.value == false
              ? null
              : runCritique,
        ),
      ],
    );
  }
}
