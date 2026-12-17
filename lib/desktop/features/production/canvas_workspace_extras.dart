// 职责: 画布工作区工具：节点搜索、快捷键面板、专注模式开关、画布回收站（恢复软删除节点/画布并校验边）、
//       画布外观（按画布保存背景与隐藏连线）与节点信息弹窗。
// 关联文件:
//   lib/shared/models/production/canvas_workspace.dart
//   lib/shared/services/production/canvas_trash_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/canvas_work.dart
//   lib/desktop/features/production/node_bar.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
//   .agents/rules/data-deletion.md
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/canvas_workspace.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/canvas_trash_service.dart';
import '../../../shared/theme/theme.dart';
import 'support.dart';

Future<void> showProductionCanvasWorkspaceDialog(
  BuildContext context, {
  required ProductionCanvasService service,
  required String canvasId,
  required ValueChanged<String> onLocate,
  bool focusMode = false,
  ValueChanged<bool>? onFocusModeChanged,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _CanvasWorkspaceDialog(
    service: service,
    canvasId: canvasId,
    onLocate: onLocate,
    focusMode: focusMode,
    onFocusModeChanged: onFocusModeChanged,
  ),
);

class _CanvasWorkspaceDialog extends HookWidget {
  const _CanvasWorkspaceDialog({
    required this.service,
    required this.canvasId,
    required this.onLocate,
    required this.focusMode,
    this.onFocusModeChanged,
  });

  final ProductionCanvasService service;
  final String canvasId;
  final ValueChanged<String> onLocate;
  final bool focusMode;
  final ValueChanged<bool>? onFocusModeChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final tab = useState(0);
    final query = useState('');
    final refresh = useState(0);
    final trash = useMemoized(() => CanvasTrashService(service.db), [service]);
    final content = useFuture(
      useMemoized(
        () => service.content(canvasId),
        [service, canvasId, refresh.value],
      ),
      preserveState: true,
    );
    final appearanceFuture = useFuture(
      useMemoized(
        () => service.canvasAppearance(canvasId),
        [service, canvasId, refresh.value],
      ),
      preserveState: true,
    );
    final trashedNodes = useFuture(
      useMemoized(
        () => trash.trashedNodes(canvasId),
        [trash, canvasId, refresh.value],
      ),
      preserveState: true,
    );
    final trashedCanvases = useFuture(
      useMemoized(() => trash.trashedCanvases(), [trash, refresh.value]),
      preserveState: true,
    );
    final appearance = appearanceFuture.data ?? const CanvasAppearance();
    final hits = useMemoized(
      () => content.data == null
          ? const <CanvasSearchHit>[]
          : searchCanvasNodes(
              nodes: [
                for (final node in content.data!.nodes)
                  (
                    id: node.id,
                    title: node.title,
                    type: node.type,
                    content: node.content,
                    metadata: node.metadata,
                  ),
              ],
              query: query.value,
            ),
      [content.data, query.value],
    );

    Future<void> saveAppearance(CanvasAppearance next) async {
      await productionRun(context, () async {
        await service.updateCanvasAppearance(canvasId, next);
      });
      refresh.value++;
    }

    Future<void> restoreNode(CanvasNode node) async {
      await productionRun(context, () async {
        await trash.restoreNode(node.id);
      });
      refresh.value++;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.productionTrashRestored))),
        );
      }
    }

    Future<void> restoreCanvas(String id) async {
      await productionRun(context, () async {
        await trash.restoreCanvas(id);
      });
      refresh.value++;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.productionTrashRestored))),
        );
      }
    }

    Widget searchTab() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          autofocus: true,
          onChanged: (value) => query.value = value,
          decoration: InputDecoration(
            hintText: context.t(LocaleKeys.productionCanvasSearchHint),
            prefixIcon: RevericIcon(
              RevericIcons.search,
              size: 16,
              color: colors.textSubtle,
            ),
          ),
        ),
        const SizedBox(height: RevericSpacing.sm),
        Expanded(
          child: hits.isEmpty
              ? Center(
                  child: Text(
                    context.t(LocaleKeys.productionCanvasSearchEmpty),
                    style: typo.uiSmall.copyWith(color: colors.textSubtle),
                  ),
                )
              : ListView(
                  children: [
                    for (final hit in hits)
                      ListTile(
                        dense: true,
                        title: Text(hit.title, style: typo.uiSmall),
                        subtitle: hit.excerpt.isEmpty
                            ? null
                            : Text(
                                hit.excerpt,
                                style: typo.uiTiny.copyWith(
                                  color: colors.textSubtle,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                        trailing: Text(
                          hit.type,
                          style: typo.uiTiny.copyWith(color: colors.textSubtle),
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          onLocate(hit.nodeId);
                        },
                      ),
                  ],
                ),
        ),
      ],
    );

    Widget shortcutsTab() => ListView(
      children: [
        for (final hint in productionCanvasShortcutHints)
          ListTile(
            dense: true,
            title: Text(context.t(hint.labelKey), style: typo.uiSmall),
            trailing: Text(
              hint.keys,
              style: typo.uiTiny.copyWith(
                color: colors.textSubtle,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );

    Widget trashTab() => ListView(
      children: [
        Text(
          context.t(LocaleKeys.productionTrashNodes),
          style: typo.uiTiny.copyWith(color: colors.textSubtle),
        ),
        if ((trashedNodes.data ?? const []).isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
            child: Text(
              context.t(LocaleKeys.productionTrashEmpty),
              style: typo.uiSmall.copyWith(color: colors.textSubtle),
            ),
          )
        else
          for (final node in trashedNodes.data!)
            ListTile(
              dense: true,
              title: Text(
                node.title.isEmpty ? node.id : node.title,
                style: typo.uiSmall,
              ),
              trailing: RevericButton.text(
                label: context.t(LocaleKeys.productionTrashRestore),
                size: RevericButtonSize.compact,
                onPressed: () => restoreNode(node),
              ),
            ),
        const SizedBox(height: RevericSpacing.md),
        Text(
          context.t(LocaleKeys.productionTrashCanvases),
          style: typo.uiTiny.copyWith(color: colors.textSubtle),
        ),
        for (final canvas in trashedCanvases.data ?? const [])
          if (canvas.id != canvasId)
            ListTile(
              dense: true,
              title: Text(canvas.name, style: typo.uiSmall),
              trailing: RevericButton.text(
                label: context.t(LocaleKeys.productionTrashRestore),
                size: RevericButtonSize.compact,
                onPressed: () => restoreCanvas(canvas.id),
              ),
            ),
      ],
    );

    Widget appearanceTab() => ListView(
      children: [
        SwitchListTile(
          dense: true,
          title: Text(
            context.t(LocaleKeys.productionCanvasHideEdges),
            style: typo.uiSmall,
          ),
          value: !appearance.showEdges,
          onChanged: (hidden) =>
              saveAppearance(appearance.copyWith(showEdges: !hidden)),
        ),
        if (onFocusModeChanged != null)
          SwitchListTile(
            dense: true,
            title: Text(
              context.t(LocaleKeys.productionCanvasFocusMode),
              style: typo.uiSmall,
            ),
            value: focusMode,
            onChanged: (value) {
              onFocusModeChanged!(value);
              Navigator.of(context).pop();
            },
          ),
        Padding(
          padding: const EdgeInsets.only(top: RevericSpacing.sm),
          child: Wrap(
            spacing: RevericSpacing.xs,
            children: [
              for (final style in CanvasBackgroundStyle.values)
                ChoiceChip(
                  label: Text(
                    context.t(_backgroundKey(style)),
                    style: typo.uiTiny,
                  ),
                  selected: appearance.background == style,
                  onSelected: (_) =>
                      saveAppearance(appearance.copyWith(background: style)),
                ),
            ],
          ),
        ),
      ],
    );

    return RevericDialog(
      title: context.t(LocaleKeys.productionCanvasTools),
      width: 620,
      content: SizedBox(
        height: 460,
        child: Column(
          children: [
            Row(
              children: [
                for (final (index, key) in [
                  LocaleKeys.productionCanvasSearch,
                  LocaleKeys.productionCanvasShortcuts,
                  LocaleKeys.productionTrashTitle,
                  LocaleKeys.productionCanvasAppearance,
                ].indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: RevericSpacing.xs),
                    child: ChoiceChip(
                      label: Text(context.t(key), style: typo.uiTiny),
                      selected: tab.value == index,
                      onSelected: (_) => tab.value = index,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: RevericSpacing.sm),
            Expanded(
              child: switch (tab.value) {
                0 => searchTab(),
                1 => shortcutsTab(),
                2 => trashTab(),
                _ => appearanceTab(),
              },
            ),
          ],
        ),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  String _backgroundKey(CanvasBackgroundStyle style) => switch (style) {
    CanvasBackgroundStyle.plain => LocaleKeys.productionCanvasBackgroundPlain,
    CanvasBackgroundStyle.dots => LocaleKeys.productionCanvasBackgroundDots,
    CanvasBackgroundStyle.grid => LocaleKeys.productionCanvasBackgroundGrid,
  };
}

/// 节点信息弹窗：只读展示位置、尺寸、类型、引用资产、版本数与图层序号。
Future<void> showProductionNodeInfoDialog(
  BuildContext context, {
  required CanvasNode node,
}) => showRevericDialog<void>(
  context: context,
  builder: (dialogContext) {
    final colors = RevericTheme.colorsOf(dialogContext);
    final typo = RevericTheme.typographyOf(dialogContext);
    final info = canvasNodeInfo(
      nodeId: node.id,
      title: node.title,
      type: node.type,
      x: node.x,
      y: node.y,
      width: node.width,
      height: node.height,
      mediaAssetId: node.mediaAssetId,
      metadata: node.metadata,
      content: node.content,
      createdAt: node.createdAt,
      updatedAt: node.updatedAt,
    );
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: typo.uiTiny.copyWith(color: colors.textSubtle),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: typo.uiSmall.copyWith(color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
    return RevericDialog(
      title: context.t(LocaleKeys.productionNodeInfo),
      width: 480,
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            row(
              context.t(LocaleKeys.productionNodeInfoTitle),
              info.title.isEmpty ? info.nodeId : info.title,
            ),
            row(context.t(LocaleKeys.productionNodeInfoId), info.nodeId),
            row(context.t(LocaleKeys.productionNodeInfoType), info.type),
            row(
              context.t(LocaleKeys.productionNodeInfoPosition),
              'x ${info.x.toStringAsFixed(1)}, y ${info.y.toStringAsFixed(1)}',
            ),
            row(
              context.t(LocaleKeys.productionNodeInfoSize),
              '${info.width?.toStringAsFixed(0) ?? '—'} × ${info.height?.toStringAsFixed(0) ?? '—'}',
            ),
            row(
              context.t(LocaleKeys.productionNodeInfoVersions),
              '${info.versionCount}',
            ),
            if (info.layerIndex != null)
              row(
                context.t(LocaleKeys.productionNodeInfoLayer),
                '${info.layerIndex}',
              ),
            if (info.modelId != null && info.modelId!.isNotEmpty)
              row(
                context.t(LocaleKeys.productionNodeInfoModel),
                info.modelId!,
              ),
            if (info.durationMs != null)
              row(
                context.t(LocaleKeys.productionNodeInfoDuration),
                '${(info.durationMs! / 1000).toStringAsFixed(1)}s',
              ),
            if (info.prompt != null && info.prompt!.isNotEmpty)
              row(
                context.t(LocaleKeys.productionNodeInfoPrompt),
                info.prompt!,
              ),
            if (info.assetIds.isNotEmpty)
              row(
                context.t(LocaleKeys.productionNodeInfoAssets),
                info.assetIds.join('\n'),
              ),
          ],
        ),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
      ],
    );
  },
);
