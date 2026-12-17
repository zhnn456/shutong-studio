// 职责: 官网静态清单更新源 — 读自建站点上的 update.json 判断新版本
// 关联文件:
//   lib/shared/services/update/models.dart
//   lib/shared/services/update/update_source.dart
//   lib/shared/services/update/sources/fallback_source.dart
//   lib/shared/providers/update_providers.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../logger/app_logger.dart';
import '../../../localization/locale_keys.dart';
import '../models.dart';
import '../update_source.dart';

final _log = AppLogger.forModule('SiteManifest');

/// 官网静态名单地址。改版本号只需换文件内容，不需要发版。
const defaultUpdateManifestUrl = 'https://debiaoai.com/shutong/update.json';

/// 官网静态清单更新源。
///
/// 为什么要有它：GitHub API 的匿名额度按出口 IP 计（每小时 60 次，且国内
/// 直连常常直接不通），用户点"检查更新"报失败的绝大多数原因都在这里。
/// 官网静态文件走 nginx，无额度、无鉴权，是最稳的一条路。
///
/// 清单格式：
/// ```json
/// {
///   "version": "0.6.33",
///   "notes": "本次更新说明",
///   "assets": {
///     "windows": {"url": "...", "size": 85366636, "mirror_url": "..."}
///   }
/// }
/// ```
class SiteManifestSource implements UpdateSource {
  final String manifestUrl;
  final FutureOr<http.Client> Function() createClient;
  final String _operatingSystem;

  SiteManifestSource({
    this.manifestUrl = defaultUpdateManifestUrl,
    this.createClient = http.Client.new,
    String? operatingSystem,
  }) : _operatingSystem = operatingSystem ?? Platform.operatingSystem;

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    http.Client? client;
    try {
      client = await createClient();
      final uri = Uri.parse(manifestUrl).replace(
        queryParameters: {
          'platform': _operatingSystem,
          'current': currentVersion,
          // 绕过 CDN / 浏览器缓存，保证刚发的版本立刻可见。
          't': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      );

      _log.info(
        'site manifest check url=$manifestUrl currentVersion=$currentVersion',
      );

      final response = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        _log.warning(
          'site manifest check http error status=${response.statusCode}',
        );
        return const UpdateCheckFailed(LocaleKeys.settingsAboutCheckFailed);
      }

      final body =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final latestVersion = (body['version'] as String? ?? '').trim();
      if (latestVersion.isEmpty) {
        _log.warning('site manifest missing version field');
        return const UpdateCheckFailed(LocaleKeys.settingsAboutCheckFailed);
      }

      if (!isNewerVersion(latestVersion, currentVersion)) {
        return const UpdateUpToDate();
      }

      final asset = _assetFor(body['assets']);
      final downloadUrl = (asset?['url'] as String? ?? '').trim();
      if (asset == null || downloadUrl.isEmpty) {
        _log.warning(
          'site manifest has no asset for platform=$_operatingSystem version=$latestVersion',
        );
        return const UpdateCheckFailed(LocaleKeys.settingsAboutCheckFailed);
      }

      final mirrorUrl = (asset['mirror_url'] as String? ?? '').trim();
      final highlights = (body['highlights'] as List?)
              ?.whereType<Object?>()
              .map((item) => item?.toString().trim() ?? '')
              .where((item) => item.isNotEmpty)
              .toList() ??
          const <String>[];
      final releaseNotes =
          (body['release_notes'] ?? body['notes'])?.toString();
      return UpdateAvailable(
        UpdateInfo(
          version: latestVersion,
          downloadUrl: downloadUrl,
          fallbackDownloadUrl: mirrorUrl.isEmpty ? null : mirrorUrl,
          fileSize: asset['size'] as int?,
          title: body['title']?.toString(),
          highlights: highlights,
          releaseNotes: releaseNotes,
        ),
      );
    } catch (e) {
      _log.warning('site manifest check failed error=$e');
      return const UpdateCheckFailed(LocaleKeys.settingsAboutCheckFailed);
    } finally {
      client?.close();
    }
  }

  Map<String, dynamic>? _assetFor(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final value = raw[_operatingSystem];
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return value.map((key, value) => MapEntry('$key', value));
    }
    return null;
  }
}
