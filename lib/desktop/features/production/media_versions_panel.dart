// 职责: 节点媒体版本面板 — 历史版本缩略图条、切换/设主版本/另存新节点/删除非当前版本与图片对比。
// 关联文件:
//   lib/shared/models/production/media_versions.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/node_bar.dart
//   lib/desktop/features/production/history_region.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/widget-decomposition.md

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/database/daos/generation_task_dao.dart'
    show GenerationTaskDao;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/media_versions.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';
import 'history_region.dart';
import 'popover.dart';
import 'support.dart';

class ProductionMediaVersionsPanel extends HookConsumerWidget {
  const ProductionMediaVersionsPanel({
    super.key,
    required this.service,
    required this.node,
    required this.currentAssetId,
    required this.isImage,
    required this.onCreated,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final String? currentAssetId;

  /// 只有图片支持拖动分隔线对比当前版本。
  final bool isImage;
  final ValueChanged<CanvasNode> onCreated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final versions = parseMediaVersions(node.metadata);
    final current = currentMediaVersion(
      node.metadata,
      assetId: currentAssetId,
    );
    final locked = mediaVersionLocked(node.metadata);
    final generating =
        useStream(
          useMemoized(
            () => node.clipId == null
                ? Stream.value(false)
                : service.library.database.generationTaskDao
                      .watchSource(
                        novelId: service.novelId,
                        sourceType: 'production_clip',
                        sourceId: node.clipId!,
                      )
                      .map((tasks) => tasks.any(GenerationTaskDao.blocksSource)),
            [service, node.id, node.clipId],
          ),
        ).data ??
        false;
    final blockedReason = locked
        ? context.t(LocaleKeys.productionVersionLocked)
        : generating
        ? context.t(LocaleKeys.productionVersionGenerating)
        : null;
    final assets =
        useFuture(
          useMemoized(
            () async {
              final result = <String, AssetRow>{};
              for (final version in versions) {
                try {
                  result[version.assetId] = await service.requireAsset(
                    version.assetId,
                  );
                } catch (_) {}
              }
              return result;
            },
            [service, versions.map((version) => version.assetId).join(',')],
          ),
        ).data ??
        const <String, AssetRow>{};
    final busy = useState(false);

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

    return ProductionPopoverPanel(
      width: RevericSizes.productionResultsWidth + 80,
      maxHeight: RevericSizes.productionResultsMaxHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProductionPopoverHead(
            title: context.t(LocaleKeys.productionVersions),
            detail: context.t(
              LocaleKeys.productionVersionsCount,
              namedArgs: {'count': '${versions.length}'},
            ),
          ),
          if (blockedReason != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: RevericSpacing.xs,
                vertical: RevericSpacing.xxs,
              ),
              child: Text(
                blockedReason,
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ),
          if (versions.isEmpty)
            Padding(
              padding: const EdgeInsets.all(RevericSpacing.md),
              child: Text(
                context.t(LocaleKeys.productionVersionsEmpty),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final version in versions.reversed)
                    _VersionRow(
                      service: service,
                      node: node,
                      version: version,
                      asset: assets[version.assetId],
                      base: current,
                      isCurrent: current?.id == version.id,
                      blocked: blockedReason != null || busy.value,
                      isImage: isImage,
                      onAdopt: () => run(
                        () => service.adoptMediaVersion(node.id, version.id),
                      ),
                      onSaveAsNode: () => run(
                        () async => service.saveMediaVersionAsNode(
                          node.id,
                          version.id,
                        ),
                        select: true,
                      ),
                      onRemove: () => run(
                        () => service.removeMediaVersion(node.id, version.id),
                      ),
                      onCompare: () {
                        final baseAsset = current == null
                            ? null
                            : assets[current.assetId];
                        final target = assets[version.assetId];
                        if (baseAsset == null || target == null) return;
                        showProductionVersionCompareDialog(
                          context,
                          basePath: service.library.resolve(baseAsset),
                          targetPath: service.library.resolve(target),
                          baseLabel: 'V${current!.number}',
                          targetLabel: 'V${version.number}',
                        );
                      },
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({
    required this.service,
    required this.node,
    required this.version,
    required this.asset,
    required this.base,
    required this.isCurrent,
    required this.blocked,
    required this.isImage,
    required this.onAdopt,
    required this.onSaveAsNode,
    required this.onRemove,
    required this.onCompare,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final MediaVersion version;
  final AssetRow? asset;
  final MediaVersion? base;
  final bool isCurrent;
  final bool blocked;
  final bool isImage;
  final VoidCallback onAdopt;
  final VoidCallback onSaveAsNode;
  final VoidCallback onRemove;
  final VoidCallback onCompare;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final differences = base == null || base!.id == version.id
        ? const <String>[]
        : mediaVersionDifferences(base!, version);
    final prompt = (version.prompt ?? '').trim();
    final fallback = ColoredBox(
      color: colors.surfaceDim,
      child: Center(
        child: RevericIcon(
          RevericIcons.image_outlined,
          size: 18,
          color: colors.textSubtle,
        ),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: RevericSpacing.xs),
      padding: const EdgeInsets.all(RevericSpacing.xs),
      decoration: BoxDecoration(
        color: isCurrent ? colors.hover : null,
        border: Border.all(
          color: isCurrent ? colors.accent : colors.borderSubtle,
        ),
        borderRadius: BorderRadius.circular(RevericRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(RevericRadius.small),
                child: SizedBox(
                  width: 64,
                  height: 48,
                  child: asset == null
                      ? fallback
                      : Image.file(
                          File(service.library.resolve(asset!)),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'V${version.number}'
                      '${isCurrent ? ' · ${context.t(LocaleKeys.productionVersionCurrent)}' : ''}',
                      style: typo.uiSmallSemibold.copyWith(
                        color: isCurrent ? colors.accent : colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if ((version.modelId ?? '').isNotEmpty) version.modelId!,
                        if (differences.contains('prompt'))
                          context.t(LocaleKeys.productionVersionPromptDiff),
                        if (differences.contains('model'))
                          context.t(LocaleKeys.productionVersionModelDiff),
                        if (differences.contains('duration') ||
                            differences.contains('durationMs'))
                          context.t(LocaleKeys.productionVersionDurationDiff),
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                    if (prompt.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          prompt,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiTiny.copyWith(color: colors.textSubtle),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.xs),
          Wrap(
            spacing: RevericSpacing.xs,
            runSpacing: RevericSpacing.xxs,
            children: [
              if (!isCurrent)
                RevericButton.text(
                  label: context.t(LocaleKeys.productionVersionAdopt),
                  size: RevericButtonSize.compact,
                  onPressed: blocked ? null : onAdopt,
                ),
              if (isImage && !isCurrent && asset != null)
                RevericButton.text(
                  label: context.t(LocaleKeys.productionVersionCompare),
                  size: RevericButtonSize.compact,
                  onPressed: onCompare,
                ),
              RevericButton.text(
                label: context.t(LocaleKeys.productionVersionSaveAsNode),
                size: RevericButtonSize.compact,
                onPressed: blocked ? null : onSaveAsNode,
              ),
              if (!isCurrent)
                RevericButton.text(
                  label: context.t(LocaleKeys.commonDelete),
                  size: RevericButtonSize.compact,
                  onPressed: blocked ? null : onRemove,
                ),
            ],
          ),
        ],
      ),
    );
  }

}

/// 对比当前版本：左右拖动分隔线查看原图/目标版本差异。
Future<void> showProductionVersionCompareDialog(
  BuildContext context, {
  required String basePath,
  required String targetPath,
  required String baseLabel,
  required String targetLabel,
}) => showRevericDialog(
  context: context,
  builder: (_) => _VersionCompareDialog(
    basePath: basePath,
    targetPath: targetPath,
    baseLabel: baseLabel,
    targetLabel: targetLabel,
  ),
);

class _VersionCompareDialog extends HookWidget {
  const _VersionCompareDialog({
    required this.basePath,
    required this.targetPath,
    required this.baseLabel,
    required this.targetLabel,
  });

  final String basePath;
  final String targetPath;
  final String baseLabel;
  final String targetLabel;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final position = useState(0.5);
    final baseImage = Image.file(
      File(basePath),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Center(
        child: Text(
          context.t(LocaleKeys.mediaPreviewFailed),
          style: typo.uiSmall.copyWith(color: colors.error),
        ),
      ),
    );
    final targetImage = Image.file(
      File(targetPath),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    return RevericDialog(
      title: context.t(LocaleKeys.productionVersionCompare),
      width: RevericSizes.productionTrimDialogWidth,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(RevericRadius.medium),
            child: ColoredBox(
              color: colors.surfaceDim,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    fit: StackFit.expand,
                    children: [
                      baseImage,
                      ClipRect(
                        clipper: _RevealClipper(position.value),
                        child: targetImage,
                      ),
                      Positioned(
                        left: box.maxWidth * position.value - 1,
                        top: 0,
                        bottom: 0,
                        child: Container(width: 2, color: colors.accent),
                      ),
                      Positioned(
                        left: 8,
                        top: 8,
                        child: _tag(context, baseLabel),
                      ),
                      Positioned(
                        right: 8,
                        top: 8,
                        child: _tag(context, targetLabel),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Slider(
            value: position.value,
            onChanged: (next) => position.value = next,
            activeColor: colors.accent,
            inactiveColor: colors.border,
          ),
        ],
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _tag(BuildContext context, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: RevericTheme.colorsOf(context).surface.withValues(alpha: .8),
      borderRadius: BorderRadius.circular(RevericRadius.small),
    ),
    child: Text(
      label,
      style: RevericTheme.typographyOf(
        context,
      ).uiTiny.copyWith(color: RevericTheme.colorsOf(context).textPrimary),
    ),
  );
}

class _RevealClipper extends CustomClipper<Rect> {
  const _RevealClipper(this.fraction);
  final double fraction;
  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * fraction, size.height);
  @override
  bool shouldReclip(_RevealClipper oldClipper) => oldClipper.fraction != fraction;
}
