// 职责: 画布资产视图 — 按类型→资产→版本展示节点派生资产，聚合版本栈、批次与图层组，
//       支持重命名、设主版本与定位回节点（不新增表）。
// 关联文件:
//   lib/shared/models/production/canvas_assets.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/canvas_work.dart
//   lib/desktop/features/production/canvas_work_header.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/widget-decomposition.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/canvas_assets.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';
import 'history_region.dart';
import 'support.dart';

class ProductionCanvasAssetsView extends HookConsumerWidget {
  const ProductionCanvasAssetsView({
    super.key,
    required this.service,
    required this.canvasId,
    required this.onLocate,
  });

  final ProductionCanvasService service;
  final String canvasId;

  /// 定位回画布：宿主切回画布视图并平移到该节点。
  final ValueChanged<String> onLocate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final tick = useState(0);
    final loading = useFuture(
      useMemoized(
        () => service.assetView(canvasId),
        [service, canvasId, tick.value],
      ),
      preserveState: true,
    );
    final data = loading.data;

    Future<void> rename(CanvasAssetEntry entry) async {
      final name = await showRevericDialog<String>(
        context: context,
        builder: (_) => _RenameAssetDialog(initialName: entry.name),
      );
      if (name == null || name.trim().isEmpty || !context.mounted) return;
      await productionRun(context, () async {
        await service.renameCanvasAsset(entry.assetId, name);
      });
      tick.value++;
    }

    Future<void> setCurrent(CanvasAssetVersionRef ref0) async {
      await productionRun(context, () async {
        await recordProductionChange<Object?>(
          context,
          [ref0.nodeId],
          () => service.adoptMediaVersion(ref0.nodeId, ref0.version.id),
        );
      });
      tick.value++;
    }

    return Container(
      color: colors.canvas,
      child: loading.hasError
          ? Center(
              child: Text(
                context.t(LocaleKeys.productionAssetsEmpty),
                style: typo.uiSmall.copyWith(color: colors.textSubtle),
              ),
            )
          : data == null
          ? const Center(child: CircularProgressIndicator())
          : data.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RevericIcon(
                    RevericIcons.inventory_2_outlined,
                    size: 32,
                    color: colors.textSubtle,
                  ),
                  const SizedBox(height: RevericSpacing.sm),
                  Text(
                    context.t(LocaleKeys.productionAssetsEmpty),
                    style: typo.uiSmall.copyWith(color: colors.textSubtle),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(RevericSpacing.x2l),
              children: [
                Text(
                  context.t(LocaleKeys.productionAssetsTitle),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: RevericSpacing.md),
                if (data.batches.isNotEmpty) ...[
                  _SectionTitle(
                    text: context.t(LocaleKeys.productionAssetsBatches),
                  ),
                  for (final batch in data.batches)
                    ListTile(
                      dense: true,
                      leading: RevericIcon(
                        batch.kind == 'autoShots'
                            ? RevericIcons.film_slate
                            : RevericIcons.layers_outlined,
                        size: 18,
                        color: colors.textSubtle,
                      ),
                      title: Text(
                        batch.label.isEmpty
                            ? context.t(
                                batch.kind == 'autoShots'
                                    ? LocaleKeys.productionAssetsBatchAuto
                                    : LocaleKeys.productionAssetsBatchLayers,
                              )
                            : batch.label,
                        style: typo.uiSmall.copyWith(color: colors.textPrimary),
                      ),
                      subtitle: Text(
                        '${batch.assetIds.length} · ${context.t(batch.kind == 'autoShots' ? LocaleKeys.productionAutoShots : LocaleKeys.productionLayerSplit)}',
                        style: typo.uiTiny.copyWith(color: colors.textSubtle),
                      ),
                      trailing: RevericButton.text(
                        label: context.t(LocaleKeys.productionAssetsLocate),
                        size: RevericButtonSize.compact,
                        onPressed: () => onLocate(batch.nodeId),
                      ),
                    ),
                  const SizedBox(height: RevericSpacing.md),
                ],
                for (final group in data.groups) ...[
                  _SectionTitle(text: _typeLabel(context, group.type)),
                  for (final entry in group.assets)
                    _AssetCard(
                      entry: entry,
                      onLocate: onLocate,
                      onRename: () => rename(entry),
                      onSetCurrent: setCurrent,
                    ),
                  const SizedBox(height: RevericSpacing.md),
                ],
              ],
            ),
    );
  }

  String _typeLabel(BuildContext context, CanvasAssetType type) => switch (type) {
    CanvasAssetType.image => context.t(LocaleKeys.productionAssetsGroupImage),
    CanvasAssetType.video => context.t(LocaleKeys.productionAssetsGroupVideo),
    CanvasAssetType.audio => context.t(LocaleKeys.productionAssetsGroupAudio),
    CanvasAssetType.other => context.t(LocaleKeys.productionAssetsGroupOther),
  };
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
      child: Text(
        text,
        style: typo.uiTiny.copyWith(
          color: colors.textSubtle,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _AssetCard extends StatelessWidget {
  const _AssetCard({
    required this.entry,
    required this.onLocate,
    required this.onRename,
    required this.onSetCurrent,
  });
  final CanvasAssetEntry entry;
  final ValueChanged<String> onLocate;
  final VoidCallback onRename;
  final ValueChanged<CanvasAssetVersionRef> onSetCurrent;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      margin: const EdgeInsets.only(bottom: RevericSpacing.sm),
      padding: const EdgeInsets.all(RevericSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.card),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.name,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              RevericIconButton(
                icon: RevericIcons.edit,
                tooltip: context.t(LocaleKeys.productionAssetsRename),
                onPressed: onRename,
              ),
            ],
          ),
          if (entry.nodes.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.xs),
            Wrap(
              spacing: RevericSpacing.xs,
              runSpacing: RevericSpacing.xs,
              children: [
                for (final usage in entry.nodes)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      '${context.t(LocaleKeys.productionAssetsLocate)} · ${usage.nodeTitle.isEmpty ? usage.nodeId : usage.nodeTitle}',
                      style: typo.uiTiny,
                    ),
                    onPressed: () => onLocate(usage.nodeId),
                  ),
              ],
            ),
          ],
          if (entry.versions.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.sm),
            Text(
              context.t(LocaleKeys.productionAssetsVersions),
              style: typo.uiTiny.copyWith(color: colors.textSubtle),
            ),
            for (final ref in entry.versions)
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.xs),
                child: Row(
                  children: [
                    Text(
                      'V${ref.version.number}',
                      style: typo.uiTiny.copyWith(
                        color: colors.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: RevericSpacing.xs),
                    Expanded(
                      child: Text(
                        '${ref.nodeTitle}${ref.isCurrent ? ' · ${context.t(LocaleKeys.productionVersionCurrent)}' : ''}',
                        style: typo.uiTiny.copyWith(
                          color: ref.isCurrent
                              ? colors.textPrimary
                              : colors.textSubtle,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!ref.isCurrent)
                      RevericButton.text(
                        label: context.t(LocaleKeys.productionAssetsSetCurrent),
                        size: RevericButtonSize.compact,
                        onPressed: () => onSetCurrent(ref),
                      ),
                    RevericButton.text(
                      label: context.t(LocaleKeys.productionAssetsLocate),
                      size: RevericButtonSize.compact,
                      onPressed: () => onLocate(ref.nodeId),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _RenameAssetDialog extends StatefulWidget {
  const _RenameAssetDialog({required this.initialName});
  final String initialName;

  @override
  State<_RenameAssetDialog> createState() => _RenameAssetDialogState();
}

class _RenameAssetDialogState extends State<_RenameAssetDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RevericDialog(
      title: context.t(LocaleKeys.productionAssetsRename),
      content: RevericTextField(
        fieldKey: const ValueKey('canvas-asset-rename-field'),
        controller: _controller,
        autofocus: true,
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.commonSave),
          onPressed: () => Navigator.of(context).pop(_controller.text),
        ),
      ],
    );
  }
}
