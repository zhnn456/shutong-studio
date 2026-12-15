// 职责: 制作画布多选后一次性提交生成 — 只收已配置好的镜头，逐条入队由并发闸门节流
// 关联文件:
//   lib/desktop/features/production/selection_actions.dart
//   lib/shared/services/ai/concurrency/generation_gate.dart
//   lib/shared/services/production/image_generate_orchestrator.dart
//   lib/shared/services/production/audio_generate_orchestrator.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/production.json
//   assets/translations/en/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/providers/production_audio.dart';
import '../../../shared/providers/production_images.dart';
import '../../../shared/services/production/audio_generate_orchestrator.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/image_generate_orchestrator.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../third/flow/vyuh_node_flow.dart' as flow;
import 'support.dart';

final _log = AppLogger.forModule('SelectionGenerate');

/// 把本批图片的规格压成一句人话，例如 `2K · 9:16 ×6，1K · 1:1 ×3`。
///
/// 批量出图最容易失控的不是张数而是档位 —— 同一批里混着 1K 和 2K 时，
/// 用户看到的张数会低估花费，所以规格必须摆在确认框里。
String _imageSpecSummary(List<ProductionImagePreview> images) {
  if (images.isEmpty) {
    return '—';
  }
  final counts = <String, int>{};
  for (final preview in images) {
    final parts = [
      preview.request.resolution,
      preview.request.ratio,
    ].where((part) => part.trim().isNotEmpty);
    final label = parts.isEmpty ? 'default' : parts.join(' · ');
    counts[label] = (counts[label] ?? 0) + 1;
  }
  final ordered = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return ordered.map((entry) => '${entry.key} ×${entry.value}').join('，');
}

/// 把选中的镜头一次性提交生成。
///
/// 只提交"已经配好"的镜头（有 provider + 模型 + 提示词，能通过 preview 的那些），
/// 没配好的计入跳过数并在确认框里说清楚 —— 批量生成不该悄悄把一个空镜头改成
/// 默认模型再花钱。
///
/// 提交阶段全部并发发起，真正的节流在 [GenerationGate]：它保证同时只有 N 条在跑，
/// 其余的排队。所以这里不能 `await` 每一个 submit，否则就退化成串行。
class ProductionSelectionGenerate extends HookConsumerWidget {
  const ProductionSelectionGenerate({
    super.key,
    required this.service,
    required this.controller,
  });

  final ProductionCanvasService service;
  final flow.NodeFlowController<String, String> controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final imageJobs = ref.watch(imageTaskServiceProvider);
    final audioJobs = ref.watch(audioTaskServiceProvider);
    final busy = useState(false);

    Future<void> submitSelection() async {
      final selected = controller.selectedNodeIds.toSet();
      if (busy.value || selected.isEmpty || controller.isDrawingSelection) {
        return;
      }
      await productionRun(context, () async {
        busy.value = true;
        try {
          final images = <ProductionImagePreview>[];
          final audios = <ProductionAudioPreview>[];
          var skipped = 0;
          for (final id in selected) {
            final node = await service.requireNode(id);
            if (node.clipId == null) {
              skipped++;
              continue;
            }
            switch (node.type) {
              case canvasNodeTypeImage:
                try {
                  images.add(
                    await ProductionImageGenerateOrchestrator().preview(
                      service,
                      id,
                    ),
                  );
                } catch (error) {
                  _log.warning('Skip image node=$id error=$error');
                  skipped++;
                }
              case canvasNodeTypeAudio:
                try {
                  audios.add(
                    await ProductionAudioGenerateOrchestrator().preview(
                      service,
                      id,
                    ),
                  );
                } catch (error) {
                  _log.warning('Skip audio node=$id error=$error');
                  skipped++;
                }
              default:
                skipped++;
            }
          }
          if (!context.mounted) {
            return;
          }
          if (images.isEmpty && audios.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  context.t(LocaleKeys.productionSelectionGenerateEmpty),
                ),
              ),
            );
            return;
          }
          final confirmed = await showConfirmDialog(
            context,
            title: context.t(LocaleKeys.productionSelectionGenerate),
            message: context.t(
              LocaleKeys.productionSelectionGenerateConfirm,
              namedArgs: {
                'images': '${images.length}',
                'audios': '${audios.length}',
                'skipped': '$skipped',
                'specs': _imageSpecSummary(images),
              },
            ),
            confirmLabel: context.t(LocaleKeys.productionGenerate),
          );
          if (!confirmed || !context.mounted) {
            return;
          }
          for (final preview in images) {
            unawaited(
              imageJobs
                  .submit(
                    novelId: preview.novelId,
                    sourceType: preview.sourceType,
                    sourceId: preview.sourceId,
                    request: preview.request,
                  )
                  .catchError((Object error) {
                    _log.error(
                      'Batch image submit failed source=${preview.sourceId}',
                      error: error,
                    );
                    return '';
                  }),
            );
          }
          for (final preview in audios) {
            unawaited(
              audioJobs
                  .submit(
                    novelId: preview.novelId,
                    sourceType: preview.sourceType,
                    sourceId: preview.sourceId,
                    request: preview.request,
                  )
                  .catchError((Object error) {
                    _log.error(
                      'Batch audio submit failed source=${preview.sourceId}',
                      error: error,
                    );
                    return '';
                  }),
            );
          }
          if (!context.mounted) {
            return;
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.t(
                  LocaleKeys.productionSelectionGenerateSubmitted,
                  namedArgs: {
                    'count': '${images.length + audios.length}',
                  },
                ),
              ),
            ),
          );
        } finally {
          if (context.mounted) {
            busy.value = false;
          }
        }
      });
    }

    return Observer(
      builder: (_) {
        final selected = controller.selectedNodeIds.toSet();
        if (selected.length < 2 || controller.isDrawingSelection) {
          return const SizedBox.shrink();
        }
        return RevericButton.text(
          key: const ValueKey('production-generate-selection'),
          label: context.t(LocaleKeys.productionSelectionGenerate),
          icon: RevericIcons.auto_awesome,
          size: RevericButtonSize.compact,
          onPressed: busy.value ? null : submitSelection,
        );
      },
    );
  }
}
