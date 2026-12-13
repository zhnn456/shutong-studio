// 职责: 打开 GitHub 仓库与上游项目等社区外链，失败时向用户提示。
// 关联文件:
//   lib/shared/app_config.dart
//   lib/shared/components/dialog_feedback.dart
//   lib/shared/widgets/settings/about_settings_section.dart
//   lib/desktop/widgets/community_row.dart
//   lib/mobile/pages/settings_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_config.dart'
    show revericGitHubRepoUrl, revericUpstreamUrl;
import '../components/dialog_feedback.dart';
import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';

final _log = AppLogger.forModule('CommunityLinks');

Future<void> openGitHubRepo(BuildContext context) => openExternalLink(
  context,
  Uri.parse(revericGitHubRepoUrl),
  LocaleKeys.settingsAboutOpenRepositoryFailed,
);

/// 打开上游原项目 looplj/reveric，用于满足 AGPLv3 第 7 条「保留原项目可见链接」的附加条款。
Future<void> openUpstreamRepo(BuildContext context) => openExternalLink(
  context,
  Uri.parse(revericUpstreamUrl),
  LocaleKeys.settingsAboutOpenUpstreamFailed,
);

/// 用系统默认应用打开外链；打不开时记录日志并用 [failedKey] 提示用户。
Future<void> openExternalLink(
  BuildContext context,
  Uri uri,
  String failedKey,
) async {
  try {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (opened) {
      return;
    }
    _log.warning('URL launch returned false: $uri');
  } catch (error, stackTrace) {
    _log.error(
      'Failed to open URL: $uri',
      error: error,
      stackTrace: stackTrace,
    );
  }
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: DialogToast(
        variant: DialogToastVariant.error,
        child: Text(context.t(failedKey)),
      ),
    ),
  );
}
