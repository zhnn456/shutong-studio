// 职责: 免费版作品数量门禁的唯一判定入口。
//   所有"新建/种入/恢复"作品的路径都必须经过这里，避免出现绕过门禁的旁路。
// 关联文件:
//   lib/shared/models/license.dart      （LicenseState / kFreeTierWorksPerKind / NovelFreeLimitException）
//   lib/shared/models/content_kind.dart （contentKindNovel / Screenplay / Canvas）
//   lib/shared/services/license_service.dart
//   lib/shared/services/novel_actions.dart
//   lib/shared/services/demo_novel.dart
//   lib/shared/services/app_initialization.dart
//   lib/shared/services/backup_service.dart
//
// 规则（口径见 docs/designs/授权权限与额度规则_2026-12-15.md）:
//   - 小说 / 剧本 / 画布三个库**各算各的**，互不占用额度。
//   - 上限来自 LicenseState.worksLimitFor(kind)：已激活且服务端未下发上限 → 不限。
//   - 未激活：现有同类作品数 + 本次新增数 <= 额度（默认每库 1 部）。
//   - 单部作品内部的章节 / 剧集 / 分镜 / 画板不计额。
//   - 超出即抛 NovelFreeLimitException（带 contentKind），由调用方决定提示方式。
import '../database/app_database.dart';
import '../models/content_kind.dart';
import '../models/license.dart';
import 'license_service.dart';

/// 免费版额度判定。
class NovelQuotaGate {
  const NovelQuotaGate._();

  /// 指定库当前生效的数量上限；null 表示不限。
  static Future<int?> limitFor(String contentKind) async {
    final license = await LicenseService.load();
    return license.worksLimitFor(contentKind);
  }

  /// 校验"还能不能再加 [incoming] 部 [contentKind] 作品"。
  /// 超出抛 [NovelFreeLimitException]；不限额度时直接放行。
  static Future<void> ensureCanAdd(
    AppDatabase database, {
    String contentKind = contentKindNovel,
    int incoming = 1,
  }) async {
    final license = await LicenseService.load();
    final limit = license.worksLimitFor(contentKind);
    if (limit == null) {
      return;
    }
    final existing = (await database.novelDao.getAll())
        .where((novel) => novel.contentKind == contentKind)
        .length;
    if (existing + incoming > limit) {
      throw NovelFreeLimitException(limit, contentKind: contentKind);
    }
  }

  /// 纯计数版本，供不方便拿 AppDatabase 的调用方（如恢复流程）使用。
  /// 只判断"本次新增数量是否已经超额度"，不叠加现有数量。
  static Future<void> ensureIncomingWithinLimit(
    int incoming, {
    String contentKind = contentKindNovel,
  }) async {
    final license = await LicenseService.load();
    final limit = license.worksLimitFor(contentKind);
    if (limit == null) {
      return;
    }
    if (incoming > limit) {
      throw NovelFreeLimitException(limit, contentKind: contentKind);
    }
  }
}
