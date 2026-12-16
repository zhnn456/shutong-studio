// 职责: 图层组节点工具栏 — 图层显隐、逐层去背景/透明裁边/单独导出与可见图层合成。
// 关联文件:
//   lib/shared/services/production/layer_orchestrator.dart
//   lib/shared/models/production/image_layers.dart
//   lib/desktop/features/production/node_bar.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/widget-decomposition.md

import 'dart:typed_data';

import 'dart:isolate';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../shared/components/reveric_button.dart';
import '../../../../shared/components/reveric_popover.dart';
import '../../../../shared/database/novel_content_database.dart';
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/services/production/canvas_service.dart';
import '../../../../shared/services/production/image_edit_orchestrator.dart';
import '../../../../shared/services/production/image_edit_service.dart';
import '../../../../shared/services/production/layer_orchestrator.dart';
import '../../../../shared/theme/theme.dart';
import '../history_region.dart';
import '../popover.dart';
import '../support.dart';
import '../upload.dart';

class ProductionLayerGroupBar extends HookConsumerWidget {
  const ProductionLayerGroupBar({
    super.key,
    required this.service,
    required this.node,
    required this.onCreated,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final ValueChanged<CanvasNode> onCreated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final members =
        useStream(
          useMemoized(
            () => service.watchContent(node.canvasId).map(
              (content) =>
                  content.nodes
                      .where((item) => item.parentId == node.id)
                      .toList()
                    ..sort(
                      (left, right) => LayerOrchestrator.layerIndex(
                        left,
                      ).compareTo(LayerOrchestrator.layerIndex(right)),
                    ),
            ),
            [service, node.id, node.canvasId],
          ),
        ).data ??
        const <CanvasNode>[];
    final busy = useState(false);
    final groupMeta = node.metadata?[layerGroupMetadataKey];
    final degraded = groupMeta is Map && groupMeta['degraded'] == true;

    Future<void> run(
      Future<CanvasNode?> Function() action, {
      bool select = false,
    }) => productionRun(context, () async {
      busy.value = true;
      try {
        final result = await recordProductionChange<CanvasNode?>(
          context,
          [node.id],
          action,
        );
        if (select && result != null && context.mounted) {
          onCreated(result);
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    });

    Future<void> processLayer(CanvasNode layer, String operation) async {
      await run(() async {
        const orchestrator = ImageEditOrchestrator();
        final loaded = await orchestrator.load(service, layer);
        final Uint8List bytes = await Isolate.run(() {
          const editor = ImageEditService();
          return operation == 'cutout'
              ? editor.removeBackground(loaded.bytes)
              : editor.trimTransparent(loaded.bytes);
        });
        return const LayerOrchestrator().replaceLayerPixels(
          service,
          layer,
          bytes,
          name: '${layer.title}_${operation == 'cutout' ? 'cutout' : 'trimmed'}',
        );
      });
    }

    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: 40,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericPopover(
              trigger: (context, open, toggle) => _LayerBarButton(
                icon: RevericIcons.layers_outlined,
                label: context.t(
                  LocaleKeys.productionLayersCount,
                  namedArgs: {'count': '${members.length}'},
                ),
                open: open,
                onTap: toggle,
              ),
              panel: (_, close) => ProductionPopoverPanel(
                width: RevericSizes.productionResultsWidth + 80,
                maxHeight: RevericSizes.productionResultsMaxHeight,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ProductionPopoverHead(
                      title: context.t(LocaleKeys.productionLayers),
                      detail: degraded
                          ? context.t(LocaleKeys.productionLayerDegradedShort)
                          : null,
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final layer in members)
                            _LayerRow(
                              service: service,
                              layer: layer,
                              busy: busy.value,
                              onToggle: () => run(
                                () => const LayerOrchestrator().setLayerVisible(
                                  service,
                                  layer,
                                  !LayerOrchestrator.isLayerVisible(layer),
                                ),
                              ),
                              onCutout: () => processLayer(layer, 'cutout'),
                              onTrim: () => processLayer(layer, 'trim'),
                              onExport: () => productionRun(
                                context,
                                () => exportProductionAsset(
                                  service,
                                  layer.mediaAssetId!,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: RevericSpacing.xxs),
            RevericButton.text(
              icon: RevericIcons.auto_awesome,
              label: context.t(LocaleKeys.productionLayerComposite),
              size: RevericButtonSize.compact,
              onPressed: busy.value || members.isEmpty
                  ? null
                  : () => run(
                      () => const LayerOrchestrator().compositeVisible(
                        service,
                        node,
                        members,
                      ),
                      select: true,
                    ),
            ),
            if (busy.value)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
                child: SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            if (members.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
                child: Text(
                  context.t(LocaleKeys.productionLayersEmpty),
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
              ),
          ],
        ),
      ),
    );
  }

}

class _LayerBarButton extends StatelessWidget {
  const _LayerBarButton({
    required this.icon,
    required this.label,
    required this.open,
    required this.onTap,
  });
  final String icon;
  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.sm,
          vertical: RevericSpacing.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericIcon(icon, size: 15, color: colors.textSecondary),
            const SizedBox(width: RevericSpacing.xxs),
            Text(label, style: typo.uiSmall.copyWith(color: colors.textPrimary)),
            const SizedBox(width: RevericSpacing.xxs),
            ProductionCaret(open: open),
          ],
        ),
      ),
    );
  }
}

class _LayerRow extends StatelessWidget {
  const _LayerRow({
    required this.service,
    required this.layer,
    required this.busy,
    required this.onToggle,
    required this.onCutout,
    required this.onTrim,
    required this.onExport,
  });

  final ProductionCanvasService service;
  final CanvasNode layer;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onCutout;
  final VoidCallback onTrim;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final meta = layer.metadata?[layerMetadataKey];
    final name = meta is Map && meta['name'] is String
        ? meta['name'] as String
        : layer.title;
    final visible = LayerOrchestrator.isLayerVisible(layer);
    return Container(
      margin: const EdgeInsets.only(bottom: RevericSpacing.xs),
      padding: const EdgeInsets.all(RevericSpacing.xs),
      decoration: BoxDecoration(
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(RevericRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmallSemibold.copyWith(
                    color: visible ? colors.textPrimary : colors.textSubtle,
                  ),
                ),
              ),
              RevericButton.text(
                label: context.t(
                  visible
                      ? LocaleKeys.productionLayerHide
                      : LocaleKeys.productionLayerShow,
                ),
                size: RevericButtonSize.compact,
                onPressed: busy ? null : onToggle,
              ),
            ],
          ),
          if (meta is Map && meta['description'] is String)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                meta['description'] as String,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ),
          const SizedBox(height: RevericSpacing.xs),
          Wrap(
            spacing: RevericSpacing.xs,
            children: [
              RevericButton.text(
                label: context.t(LocaleKeys.productionLayerCutout),
                size: RevericButtonSize.compact,
                onPressed: busy ? null : onCutout,
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.productionLayerTrim),
                size: RevericButtonSize.compact,
                onPressed: busy ? null : onTrim,
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.productionLayerExport),
                size: RevericButtonSize.compact,
                onPressed: busy || layer.mediaAssetId == null ? null : onExport,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 供外层判断节点是否为 AI 图层组。
bool isImageLayerGroup(CanvasNode node) =>
    node.metadata?[layerGroupMetadataKey] is Map;

/// 读取图层组里的源节点 id（用于回到原图再次拆图）。
String? layerGroupSourceNodeId(CanvasNode node) {
  final raw = node.metadata?[layerGroupMetadataKey];
  if (raw is Map && raw['sourceNodeId'] is String) {
    return raw['sourceNodeId'] as String;
  }
  return null;
}

/// 图层显隐状态供画布卡片显示半透明效果。
bool imageLayerVisible(CanvasNode node) => LayerOrchestrator.isLayerVisible(node);
