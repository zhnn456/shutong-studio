// 职责: 免费版额度用尽时的提示文案——按作品库（小说 / 剧本 / 画布）点名。
// 关联文件:
//   lib/shared/models/license.dart      （NovelFreeLimitException.contentKind）
//   lib/shared/models/content_kind.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/{zh-CN,en}/settings.json

import 'package:flutter/widgets.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/content_kind.dart';
import '../../../shared/models/license.dart';

/// 取该库额度用尽的文案 key。
String freeLimitMessageKey(String contentKind) => switch (contentKind) {
  contentKindScreenplay => LocaleKeys.settingsLicenseFreeLimitReachedScreenplay,
  contentKindCanvas => LocaleKeys.settingsLicenseFreeLimitReachedCanvas,
  _ => LocaleKeys.settingsLicenseFreeLimitReached,
};

/// 拿到可直接展示的额度提示（已按库点名、带入真实额度数字）。
String freeLimitMessage(BuildContext context, NovelFreeLimitException error) {
  return context.t(
    freeLimitMessageKey(error.contentKind),
    namedArgs: <String, String>{'limit': '${error.limit}'},
  );
}
