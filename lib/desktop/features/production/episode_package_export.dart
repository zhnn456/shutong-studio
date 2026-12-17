// 职责: 剧集资产包导出入口：选择目录、显示打包进度，复用画布包导出流程提示结果与缺失资产。
// 关联文件:
//   lib/shared/services/production/episode_asset_package.dart
//   lib/desktop/features/production/canvas_work_header.dart
//   lib/desktop/features/production/package_actions.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/i18n.md
//   .agents/rules/file-access.md
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/episode_asset_package.dart';
import '../../../shared/theme/theme.dart';

final _log = AppLogger.forModule('ProductionEpisodeAssetPackage');

class ProductionEpisodeExportButton extends HookConsumerWidget {
  const ProductionEpisodeExportButton({
    super.key,
    required this.service,
    required this.canvasId,
  });

  final ProductionCanvasService service;
  final String canvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = useState(false);
    final episodeId = useFuture(
      useMemoized(
        () => service.episodeForCanvas(canvasId),
        [service, canvasId],
      ),
      preserveState: true,
    ).data;
    if (episodeId == null || episodeId.isEmpty) {
      return const SizedBox.shrink();
    }
    Future<void> export() async {
      if (busy.value) return;
      busy.value = true;
      try {
        await exportEpisodeAssetPackage(
          context,
          service: service,
          episodeId: episodeId,
        );
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return Padding(
      padding: const EdgeInsets.only(right: RevericSpacing.xs),
      child: RevericIconButton(
        key: const ValueKey('episode-asset-package-export'),
        icon: RevericIcons.download,
        tooltip: context.t(LocaleKeys.productionEpisodeExport),
        onPressed: busy.value ? null : export,
      ),
    );
  }
}

/// 选择导出目录并打出剧集资产包（媒体、提示词、字幕、分镜与 sha256 清单）。
Future<void> exportEpisodeAssetPackage(
  BuildContext context, {
  required ProductionCanvasService service,
  required String episodeId,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final parentPath = await getDirectoryPath(
    confirmButtonText: context.t(LocaleKeys.productionEpisodeExportPickDir),
  );
  if (parentPath == null || !context.mounted) return;
  final outcome = await showRevericDialog<_EpisodeExportOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _EpisodeExportProgressDialog(
      run: () => const EpisodeAssetPackageExporter().export(
        shots: service.shots,
        library: service.library,
        episodeId: episodeId,
        parentDirectory: Directory(parentPath),
      ),
    ),
  );
  if (!context.mounted || outcome == null) return;
  final error = outcome.error;
  if (error is EpisodeAssetPackageException) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          context.t(switch (error.code) {
            'package_exists' => LocaleKeys.productionEpisodeExportExists,
            _ => LocaleKeys.productionEpisodeExportFailed,
          }),
        ),
      ),
    );
    return;
  }
  if (error != null) {
    _log.error(
      'episode export stage=action result=failed',
      error: error,
      stackTrace: outcome.stackTrace,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(context.t(LocaleKeys.productionEpisodeExportFailed)),
      ),
    );
    return;
  }
  final result = outcome.result;
  if (result == null) return;
  final path = result.zipFile.path;
  final missing = result.missingAssets.length;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        missing == 0
            ? context.t(
                LocaleKeys.productionEpisodeExportSaved,
                namedArgs: {'path': path},
              )
            : context.t(
                LocaleKeys.productionEpisodeExportSavedMissing,
                namedArgs: {'path': path, 'count': '$missing'},
              ),
      ),
    ),
  );
}

class _EpisodeExportOutcome {
  const _EpisodeExportOutcome({this.result, this.error, this.stackTrace});

  final EpisodeAssetPackageResult? result;
  final Object? error;
  final StackTrace? stackTrace;
}

class _EpisodeExportProgressDialog extends StatefulWidget {
  const _EpisodeExportProgressDialog({required this.run});

  final Future<EpisodeAssetPackageResult> Function() run;

  @override
  State<_EpisodeExportProgressDialog> createState() =>
      _EpisodeExportProgressDialogState();
}

class _EpisodeExportProgressDialogState
    extends State<_EpisodeExportProgressDialog> {
  @override
  void initState() {
    super.initState();
    unawaited(_execute());
  }

  Future<void> _execute() async {
    _EpisodeExportOutcome outcome;
    try {
      outcome = _EpisodeExportOutcome(result: await widget.run());
    } catch (error, stackTrace) {
      outcome = _EpisodeExportOutcome(error: error, stackTrace: stackTrace);
    }
    if (!mounted) return;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return PopScope(
      canPop: false,
      child: RevericDialog(
        title: context.t(LocaleKeys.productionEpisodeExport),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.t(LocaleKeys.productionEpisodeExportExporting),
              style: typo.uiMedium.copyWith(color: colors.textPrimary),
            ),
            const SizedBox(height: RevericSpacing.sm),
            LinearProgressIndicator(
              minHeight: 4,
              borderRadius: BorderRadius.circular(RevericRadius.small),
              color: colors.accent,
              backgroundColor: colors.surfaceDim,
            ),
          ],
        ),
      ),
    );
  }
}
