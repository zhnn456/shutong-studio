// 职责: 更新源降级包装 — 主源不可用时切到备用源
// 关联文件:
//   lib/shared/services/update/update_source.dart
//   lib/shared/services/update/sources/site_manifest_source.dart
//   lib/shared/services/update/sources/github_releases_source.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import '../../../logger/app_logger.dart';
import '../models.dart';
import '../update_source.dart';

final _log = AppLogger.forModule('UpdateSourceFallback');

/// 先问主源，主源"检查失败"时才问备用源。
///
/// 只对 [UpdateCheckFailed] 降级 —— [UpdateUpToDate] 与 [UpdateAvailable]
/// 是确定答案，再去问备用源只会多一次网络请求和一份不一致的风险。
class FallbackUpdateSource implements UpdateSource {
  final UpdateSource primary;
  final UpdateSource secondary;

  const FallbackUpdateSource({required this.primary, required this.secondary});

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    final first = await primary.checkForUpdate(currentVersion);
    if (first is! UpdateCheckFailed) {
      return first;
    }
    _log.warning('primary update source failed, trying fallback');
    return secondary.checkForUpdate(currentVersion);
  }
}
