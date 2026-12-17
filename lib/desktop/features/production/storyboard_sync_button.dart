// 职责: 画布标题栏的短剧分镜同步入口：提示过期段落并一键把短剧分镜投影到画布。
// 关联文件:
//   lib/desktop/features/production/canvas_work_header.dart
//   lib/shared/services/production/storyboard_canvas_sync.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/storyboard_canvas_sync.dart';
import '../../../shared/theme/theme.dart';
import '../storyboard/support.dart' show shotError;

class ProductionStoryboardSyncButton extends HookConsumerWidget {
  const ProductionStoryboardSyncButton({
    super.key,
    required this.service,
    required this.canvasId,
  });

  final ProductionCanvasService service;
  final String canvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tick = useState(0);
    final busy = useState(false);
    final episodeId = useFuture(
      useMemoized(
        () => service.episodeForCanvas(canvasId),
        [service, canvasId],
      ),
      preserveState: true,
    ).data;
    final stale = useFuture(
      useMemoized(() async {
        if (episodeId == null || episodeId.isEmpty) {
          return const <String>[];
        }
        return const StoryboardCanvasSyncService().staleClipIds(
          service: service,
          shots: service.shots,
          episodeId: episodeId,
        );
      }, [service, episodeId, tick.value]),
      preserveState: true,
    ).data ?? const <String>[];
    if (episodeId == null || episodeId.isEmpty) {
      return const SizedBox.shrink();
    }
    Future<void> sync() async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      try {
        final result = await const StoryboardCanvasSyncService().syncEpisode(
          service: service,
          shots: service.shots,
          episodeId: episodeId,
        );
        if (!context.mounted) {
          return;
        }
        tick.value++;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.t(
                LocaleKeys.productionStoryboardSyncDone,
                namedArgs: {
                  'created': '${result.createdNodeIds.length}',
                  'stale': '${result.staleClipIds.length}',
                },
              ),
            ),
          ),
        );
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(shotError(context, error))));
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stale.isNotEmpty)
          Tooltip(
            message: context.t(
              LocaleKeys.productionStoryboardSyncStale,
              namedArgs: {'count': '${stale.length}'},
            ),
            child: Padding(
              padding: const EdgeInsets.only(right: RevericSpacing.xs),
              child: Text(
                context.t(
                  LocaleKeys.productionStoryboardStaleCount,
                  namedArgs: {'count': '${stale.length}'},
                ),
                style: typo.uiTiny.copyWith(color: colors.warningText),
              ),
            ),
          ),
        RevericIconButton(
          key: const ValueKey('storyboard-canvas-sync'),
          icon: RevericIcons.redo,
          tooltip: context.t(LocaleKeys.productionStoryboardSync),
          onPressed: busy.value ? null : sync,
        ),
        const SizedBox(width: RevericSpacing.xs),
      ],
    );
  }
}
