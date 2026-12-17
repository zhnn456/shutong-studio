// 职责: 展示应用版本、更新检查、本地日志与诊断上传、QQ 群交流与开源署名入口，供桌面和移动端设置使用。
// 关联文件:
//   lib/shared/components/reveric_button.dart
//   lib/shared/providers/update_providers.dart
//   lib/shared/logger/log_manager.dart
//   lib/shared/widgets/settings/diagnostics_upload_button.dart
//   lib/shared/widgets/community_links.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/hooks.md

import 'dart:io';
import '../community_links.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../components/reveric_button.dart';
import '../../app_config.dart'
    show
        appVersion,
        revericAttribution,
        revericUpstreamBaselineVersion,
        revericUpstreamFrozenSince;
import '../../components/dialog_feedback.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/log_manager.dart';
import '../../providers/update_providers.dart';
import '../../services/update.dart';
import '../update/update_release_notes_view.dart';
import '../../theme/theme.dart';

/// 关于设置 section：版本、更新、本地日志与诊断上传、QQ 群交流和开源署名。
class AboutSettingsSection extends HookConsumerWidget {
  const AboutSettingsSection({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final updateResultAsync = ref.watch(latestReleaseProvider);
    final downloadState = ref.watch(updateDownloadProvider);

    final sectionGap = compact ? RevericSpacing.x3l : RevericSpacing.x4l;
    final descriptionGap = compact ? RevericSpacing.sm : RevericSpacing.md;
    final actionGap = compact ? RevericSpacing.md : RevericSpacing.lg;
    final supportsOpeningApplicationDirectory =
        !Platform.isAndroid && !Platform.isIOS;

    return SingleChildScrollView(
      padding: EdgeInsets.all(
        compact ? RevericSpacing.x3l : RevericSpacing.x4l,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSectionTitle(context, typo, colors, LocaleKeys.settingsAbout),
          const SizedBox(height: RevericSpacing.x2l),
          _buildVersionRow(context, colors, typo),
          SizedBox(height: sectionGap),
          _buildUpdateSection(
            context,
            colors,
            typo,
            ref,
            updateResultAsync,
            downloadState,
          ),
          SizedBox(height: sectionGap),
          if (supportsOpeningApplicationDirectory) ...[
            _buildSectionTitle(
              context,
              typo,
              colors,
              LocaleKeys.settingsAboutOpenLogs,
            ),
            SizedBox(height: descriptionGap),
            Text(
              context.t(LocaleKeys.settingsAboutOpenLogsDescription),
              style: _descriptionStyle(typo, colors),
            ),
            SizedBox(height: actionGap),
            _buildOpenApplicationDirectoryButton(context, colors, typo),
            SizedBox(height: sectionGap),
          ],
          _buildLicenseSection(context, colors, typo),
        ],
      ),
    );
  }

  /// 开源与许可：默认只显示一行摘要，点开才展开修改说明、AGPLv3 全文与第三方许可。
  Widget _buildLicenseSection(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    final radius = BorderRadius.circular(RevericRadius.medium);

    return _ExpandableCard(
      colors: colors,
      radius: radius,
      headerBuilder: (context, expanded) => Row(
        children: [
          RevericIcon(
            RevericIcons.shield_check,
            size: 20,
            color: colors.textSecondary,
          ),
          const SizedBox(width: RevericSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t(LocaleKeys.settingsAboutLicense),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  context.t(LocaleKeys.settingsAboutLicenseSummary),
                  style: typo.uiSmall.copyWith(
                    color: colors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Text(
            expanded
                ? context.t(LocaleKeys.settingsAboutLicenseCollapse)
                : context.t(LocaleKeys.settingsAboutLicenseDetail),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
          AnimatedRotation(
            turns: expanded ? 0.25 : 0,
            duration: const Duration(milliseconds: 180),
            child: RevericIcon(
              RevericIcons.chevron_right,
              size: 16,
              color: colors.textSubtle,
            ),
          ),
        ],
      ),
      detailBuilder: (context) => _buildLicenseDetail(context, colors, typo),
    );
  }

  /// 展开后的许可详情：修改说明、版本来源表、AGPLv3 全文入口、第三方许可以及两个仓库链接。
  Widget _buildLicenseDetail(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(height: 1, color: colors.border),
        SizedBox(height: compact ? RevericSpacing.md : RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.settingsAboutLicenseChanges),
          style: typo.uiSemibold.copyWith(color: colors.textPrimary),
        ),
        SizedBox(height: compact ? RevericSpacing.xs : RevericSpacing.sm),
        Text(
          context.t(LocaleKeys.settingsAboutLineageIntro),
          style: _descriptionStyle(typo, colors),
        ),
        const SizedBox(height: RevericSpacing.xs),
        Text(
          revericAttribution,
          style: _descriptionStyle(typo, colors),
        ),
        SizedBox(height: compact ? RevericSpacing.md : RevericSpacing.lg),
        Container(
          decoration: BoxDecoration(
            color: colors.canvas,
            borderRadius: BorderRadius.circular(RevericRadius.medium),
            border: Border.all(color: colors.border),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.lg,
            vertical: RevericSpacing.sm,
          ),
          child: Column(
            children: [
              _buildLineageRow(
                colors,
                typo,
                label: context.t(LocaleKeys.settingsAboutLineageUpstream),
                value: 'looplj/reveric',
              ),
              _buildLineageDivider(colors),
              _buildLineageRow(
                colors,
                typo,
                label: context.t(LocaleKeys.settingsAboutLineageBaseline),
                value: 'Reveric $revericUpstreamBaselineVersion',
              ),
              _buildLineageDivider(colors),
              _buildLineageRow(
                colors,
                typo,
                label: context.t(LocaleKeys.settingsAboutLineageFrozen),
                value: revericUpstreamFrozenSince,
              ),
              _buildLineageDivider(colors),
              _buildLineageRow(
                colors,
                typo,
                label: context.t(LocaleKeys.settingsAboutLineageMaintainer),
                value: context.t(
                  LocaleKeys.settingsAboutLineageMaintainerValue,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: compact ? RevericSpacing.md : RevericSpacing.lg),
        Text(
          context.t(
            LocaleKeys.settingsAboutLineageNotice,
            namedArgs: {'date': revericUpstreamFrozenSince},
          ),
          style: _descriptionStyle(typo, colors),
        ),
        SizedBox(height: compact ? RevericSpacing.md : RevericSpacing.lg),
        Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.sm,
          children: [
            RevericButton.secondary(
              label: context.t(LocaleKeys.settingsAboutLicenseAgpl),
              icon: RevericIcons.file_text,
              onPressed: () => _showLicenseText(context, colors, typo),
            ),
            RevericButton.secondary(
              label: context.t(LocaleKeys.settingsAboutLicenseThirdParty),
              icon: RevericIcons.description_outlined,
              onPressed: () => _showThirdPartyLicenses(context),
            ),
          ],
        ),
        SizedBox(height: compact ? RevericSpacing.md : RevericSpacing.lg),
        _buildExternalLinkButton(
          colors,
          typo,
          label: context.t(LocaleKeys.settingsAboutUpstreamRepository),
          onTap: () => openUpstreamRepo(context),
        ),
        SizedBox(height: compact ? RevericSpacing.sm : RevericSpacing.md),
        _buildExternalLinkButton(
          colors,
          typo,
          label: context.t(LocaleKeys.settingsAboutOwnRepository),
          onTap: () => openGitHubRepo(context),
        ),
      ],
    );
  }

  /// AGPLv3 全文：随包内置，断网也能看，可整体复制。
  Future<void> _showLicenseText(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) async {
    final text = await rootBundle.loadString('assets/licenses/AGPL-3.0.txt');
    if (!context.mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: colors.surfaceDim,
        title: Text(
          'GNU AGPLv3',
          style: typo.uiSemibold.copyWith(color: colors.textPrimary),
        ),
        content: SizedBox(
          width: 720,
          height: 520,
          child: Scrollbar(
            child: SingleChildScrollView(
              child: SelectableText(
                text,
                style: typo.uiSmall.copyWith(
                  color: colors.textSecondary,
                  height: 1.6,
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            child: Text(context.t(LocaleKeys.settingsAboutLicenseCopy)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.t(LocaleKeys.commonClose)),
          ),
        ],
      ),
    );
  }

  /// 第三方组件许可：走 Flutter 自带的许可清单，随包静态生成，不需要联网。
  void _showThirdPartyLicenses(BuildContext context) {
    showLicensePage(
      context: context,
      applicationName: '书童AI写作',
      applicationVersion: 'v$appVersion',
      applicationLegalese: '基于 Reveric（looplj 开发）修改，遵循 AGPLv3。',
    );
  }

  Widget _buildLineageRow(
    RevericColors colors,
    RevericTypography typo, {
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: compact ? 120 : 160,
            child: Text(
              label,
              style: typo.ui.copyWith(color: colors.textSecondary),
            ),
          ),
          const SizedBox(width: RevericSpacing.md),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: typo.uiSemibold.copyWith(
                color: colors.textPrimary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLineageDivider(RevericColors colors) {
    return Container(height: 1, color: colors.border);
  }

  Widget _buildSectionTitle(
    BuildContext context,
    RevericTypography typo,
    RevericColors colors,
    String labelKey,
  ) {
    return Text(context.t(labelKey), style: _sectionTitleStyle(typo, colors));
  }

  TextStyle _sectionTitleStyle(RevericTypography typo, RevericColors colors) {
    if (compact) {
      return typo.uiSemibold.copyWith(color: colors.textPrimary);
    }
    return typo.heading2.copyWith(color: colors.textPrimary);
  }

  TextStyle _descriptionStyle(RevericTypography typo, RevericColors colors) {
    if (compact) {
      return typo.uiSmall.copyWith(color: colors.textSecondary, height: 1.5);
    }
    return typo.ui.copyWith(color: colors.textSecondary);
  }

  Widget _buildVersionRow(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.md,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceDim,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          RevericIcon(RevericIcons.info, size: 20, color: colors.textSecondary),
          const SizedBox(width: RevericSpacing.md),
          Text(
            context.t(LocaleKeys.settingsAboutVersion),
            style: typo.ui.copyWith(color: colors.textPrimary),
          ),
          const Spacer(),
          Text(
            'v$appVersion',
            style: typo.uiSemibold.copyWith(color: colors.textPrimary),
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateSection(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    WidgetRef ref,
    AsyncValue<UpdateCheckResult?> updateResultAsync,
    UpdateProgress downloadState,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(
          context,
          typo,
          colors,
          LocaleKeys.settingsAboutUpdates,
        ),
        SizedBox(height: compact ? RevericSpacing.sm : RevericSpacing.md),
        Text(
          context.t(LocaleKeys.settingsAboutUpdatesDescription),
          style: _descriptionStyle(typo, colors),
        ),
        SizedBox(height: compact ? RevericSpacing.md : RevericSpacing.lg),
        _buildUpdateActions(
          context,
          colors,
          typo,
          ref,
          updateResultAsync,
          downloadState,
        ),
      ],
    );
  }

  Widget _buildUpdateActions(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    WidgetRef ref,
    AsyncValue<UpdateCheckResult?> updateResultAsync,
    UpdateProgress downloadState,
  ) {
    if (downloadState.state == UpdateDownloadState.downloading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(
                  value: downloadState.progress,
                  backgroundColor: colors.border,
                  valueColor: AlwaysStoppedAnimation(colors.accent),
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Text(
                '${(downloadState.progress != null ? (downloadState.progress! * 100).toInt() : 0)}%',
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          Row(
            children: [
              Text(
                context.t(LocaleKeys.settingsAboutDownloadingProgress),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    ref.read(updateDownloadProvider.notifier).cancelDownload(),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.sm,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  context.t(LocaleKeys.commonCancel),
                  style: typo.uiSmall.copyWith(color: colors.error),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (downloadState.state == UpdateDownloadState.applying) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.accent,
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.settingsAboutApplyingUpdate),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ],
      );
    }

    if (downloadState.state == UpdateDownloadState.downloaded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.t(LocaleKeys.settingsAboutDownloadedHint),
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: RevericSpacing.sm),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () => ref
                    .read(updateDownloadProvider.notifier)
                    .applyUpdateAndRestart(),
                icon: const RevericIcon(
                  RevericIcons.system_update_outlined,
                  size: 16,
                ),
                label: Text(
                  context.t(
                    Platform.isAndroid
                        ? LocaleKeys.settingsAboutInstallUpdate
                        : LocaleKeys.settingsAboutRestartToUpdate,
                  ),
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              TextButton(
                onPressed: () =>
                    ref.read(updateDownloadProvider.notifier).clear(),
                child: Text(context.t(LocaleKeys.commonCancel)),
              ),
            ],
          ),
        ],
      );
    }

    if (downloadState.error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(RevericSpacing.md),
            decoration: BoxDecoration(
              color: colors.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(RevericRadius.medium),
            ),
            child: Row(
              children: [
                RevericIcon(
                  RevericIcons.warning_circle,
                  size: 18,
                  color: colors.error,
                ),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Text(
                    _formatUpdateError(context, downloadState.error!),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.md),
          _buildCheckButton(ref),
        ],
      );
    }

    return updateResultAsync.when(
      data: (result) {
        if (result == null) {
          return _buildCheckButton(ref);
        }

        return switch (result) {
          UpdateAvailable(info: var info) => _buildUpdateAvailable(
            context,
            colors,
            typo,
            ref,
            info,
          ),
          UpdateUpToDate() => Wrap(
            spacing: RevericSpacing.md,
            runSpacing: RevericSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildUpToDate(context, colors, typo),
              _buildCheckButton(ref),
            ],
          ),
          UpdateCheckFailed(error: var error) => _buildCheckFailed(
            context,
            colors,
            typo,
            ref,
            error,
          ),
        };
      },
      loading: () => Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.accent,
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.settingsAboutCheckingUpdates),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ],
      ),
      error: (err, _) =>
          _buildCheckFailed(context, colors, typo, ref, err.toString()),
    );
  }

  Widget _buildCheckButton(WidgetRef ref) {
    return HookBuilder(
      builder: (context) {
        final isChecking = useState(false);
        return RevericButton.secondary(
          label: context.t(LocaleKeys.settingsAboutCheckForUpdates),
          icon: RevericIcons.arrows_clockwise,
          loading: isChecking.value,
          onPressed: () async {
            isChecking.value = true;
            try {
              await ref
                  .read(latestReleaseProvider.notifier)
                  .refresh(force: true);
            } finally {
              if (context.mounted) {
                isChecking.value = false;
              }
            }
          },
        );
      },
    );
  }

  Widget _buildUpToDate(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.md),
      decoration: BoxDecoration(
        color: colors.additionBg,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(
            RevericIcons.check_circle,
            size: 18,
            color: colors.additionBorder,
          ),
          const SizedBox(width: RevericSpacing.sm),
          Text(
            context.t(LocaleKeys.settingsAboutUpToDate),
            style: typo.uiSmall.copyWith(color: colors.additionBorder),
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateAvailable(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    WidgetRef ref,
    UpdateInfo info,
  ) {
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surfaceDim,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.accent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              RevericIcon(
                RevericIcons.system_update_outlined,
                size: 20,
                color: colors.accent,
              ),
              const SizedBox(width: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.settingsAboutUpdateAvailable),
                style: typo.uiSemibold.copyWith(color: colors.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          Text(
            'v${info.version}',
            style: (compact ? typo.uiSemibold : typo.heading2).copyWith(
              color: colors.accent,
              fontSize: compact ? null : 18,
            ),
          ),
          if (info.fileSize != null) ...[
            const SizedBox(height: RevericSpacing.xs),
            Text(
              _formatFileSize(info.fileSize!),
              style: typo.uiSmall.copyWith(color: colors.textMuted),
            ),
          ],
          if (info.title != null && info.title!.trim().isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.sm),
            Text(
              info.title!.trim(),
              style: typo.uiSmallSemibold.copyWith(
                color: colors.textPrimary,
                height: 1.45,
              ),
            ),
          ],
          if (info.highlights.isNotEmpty ||
              (info.releaseNotes?.trim().isNotEmpty ?? false)) ...[
            const SizedBox(height: RevericSpacing.md),
            Text(
              context.t(LocaleKeys.settingsAboutReleaseNotes),
              style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
            ),
            const SizedBox(height: RevericSpacing.xs),
            UpdateReleaseNotesView(info: info),
          ],
          const SizedBox(height: RevericSpacing.lg),
          Wrap(
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: () async {
                  await ref
                      .read(updateDownloadProvider.notifier)
                      .startDownload();
                },
                icon: const RevericIcon(
                  RevericIcons.download_outlined,
                  size: 16,
                ),
                label: Text(context.t(LocaleKeys.settingsAboutDownloadUpdate)),
              ),
              _buildCheckButton(ref),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCheckFailed(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
    WidgetRef ref,
    String error,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(RevericSpacing.md),
          decoration: BoxDecoration(
            color: colors.error.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(RevericRadius.medium),
          ),
          child: Row(
            children: [
              RevericIcon(
                RevericIcons.warning_circle,
                size: 18,
                color: colors.error,
              ),
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Text(
                  _formatUpdateError(
                    context,
                    error,
                    fallbackKey: LocaleKeys.settingsAboutCheckFailed,
                  ),
                  style: typo.uiSmall.copyWith(color: colors.error),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: RevericSpacing.md),
        _buildCheckButton(ref),
      ],
    );
  }

  String _formatUpdateError(
    BuildContext context,
    String error, {
    String fallbackKey = LocaleKeys.settingsAboutUpdateApplyFailed,
  }) {
    if (error.startsWith('settings.')) {
      return context.t(error);
    }
    return context.t(fallbackKey);
  }

  Widget _buildOpenApplicationDirectoryButton(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return InkWell(
      onTap: () async {
        final success = await LogManager.instance.openApplicationDirectory();
        if (!success && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: DialogToast(
                variant: DialogToastVariant.error,
                child: Text(
                  context.t(LocaleKeys.settingsAboutOpenStorageFailed),
                ),
              ),
            ),
          );
        }
      },
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.lg,
          vertical: RevericSpacing.md,
        ),
        decoration: BoxDecoration(
          color: colors.surfaceDim,
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            RevericIcon(
              RevericIcons.folder_outlined,
              size: 20,
              color: colors.textSecondary,
            ),
            const SizedBox(width: RevericSpacing.md),
            Expanded(
              child: Text(
                context.t(LocaleKeys.settingsAboutOpenLogs),
                style: typo.ui.copyWith(color: colors.textPrimary),
              ),
            ),
            RevericIcon(
              RevericIcons.chevron_right,
              size: 16,
              color: colors.textSubtle,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExternalLinkButton(
    RevericColors colors,
    RevericTypography typo, {
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.lg,
          vertical: RevericSpacing.md,
        ),
        decoration: BoxDecoration(
          color: colors.surfaceDim,
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            RevericIcon(
              RevericIcons.arrow_square_out,
              size: 20,
              color: colors.textSecondary,
            ),
            const SizedBox(width: RevericSpacing.md),
            Expanded(
              child: Text(
                label,
                style: typo.ui.copyWith(color: colors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatFileSize(int bytes) {
    if (bytes >= 1073741824) {
      return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
    } else if (bytes >= 1048576) {
      return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    } else if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }
}

/// 可折叠卡片：展开状态由自身持有。
/// 之前用 useState 放在 build 的辅助方法里，前面的异步区块重建时 hook 次序会漂移，
/// 导致折叠卡一打开就处于展开态；改成独立 StatefulWidget 后默认一定是收起的。
class _ExpandableCard extends StatefulWidget {
  const _ExpandableCard({
    required this.colors,
    required this.radius,
    required this.headerBuilder,
    required this.detailBuilder,
  });

  final RevericColors colors;
  final BorderRadius radius;
  final Widget Function(BuildContext context, bool expanded) headerBuilder;
  final WidgetBuilder detailBuilder;

  @override
  State<_ExpandableCard> createState() => _ExpandableCardState();
}

class _ExpandableCardState extends State<_ExpandableCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceDim,
        borderRadius: widget.radius,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: widget.radius,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: RevericSpacing.lg,
                vertical: RevericSpacing.md,
              ),
              child: widget.headerBuilder(context, _expanded),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.lg,
                0,
                RevericSpacing.lg,
                RevericSpacing.lg,
              ),
              child: widget.detailBuilder(context),
            ),
        ],
      ),
    );
  }
}
