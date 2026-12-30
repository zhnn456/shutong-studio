// 职责: 授权（License）领域模型与常量 — 授权等级、授权状态、免费版限额、超限异常、购买落点。
//   - 授权数据来自 Keygate 自托管许可服务签发的 Ed25519 token，客户端只持公钥验签。
//   - 客户端不再持有任何对称密钥，本地无法伪造授权。
// 关联文件:
//   lib/shared/services/license_service.dart
//   lib/shared/services/keygate/keygate_client.dart
//   lib/shared/services/keygate/keygate_token.dart
//   lib/desktop/widgets/license/license_pricing_view.dart
//   lib/shared/services/novel_actions.dart
//

import 'content_kind.dart';

/// 授权等级。
enum LicenseTier { free, standard, pro, studio }

/// 免费版本地作品数量上限：小说 / 剧本 / 画布三个库**各算各的**。
const int kFreeTierWorksPerKind = 1;

/// 兼容旧名：免费版小说上限（与 [kFreeTierWorksPerKind] 同值）。
const int kFreeTierNovelLimit = kFreeTierWorksPerKind;

/// Keygate 许可服务地址（自托管）。
/// 服务器上线后改用 `--dart-define=KEYGATE_BASE_URL=https://your-domain` 覆盖，
/// 或直接改这里默认值。
const String kKeygateBaseUrl = String.fromEnvironment(
  'KEYGATE_BASE_URL',
  defaultValue: 'https://keygate.de5.net',
);

/// Keygate 授权 token 验签公钥（Ed25519，hex 编码）。
/// 取自 `GET {base}/api/v1/license/pubkey`，一次性内置进客户端。
/// 为空时无法验签，视为未激活（服务器上线前保持为空是预期行为）。
const String kKeygatePublicKeyHex = String.fromEnvironment(
  'KEYGATE_PUBKEY',
  defaultValue:
      '5c345f515036ee78a1e4efe749edee4705a277acafe5e488c48bf042954e787b',
);

/// 备用接入地址（国内中转域名等）。留空时只走主地址。
/// 主地址网络不可达 / 5xx 时按顺序自动切换，业务错误（授权无效、名额满）不切换。
const List<String> kKeygateFallbackBaseUrls = <String>[];

/// 实际请求候选地址序列：主地址在前，去掉空值与重复项。
List<String> keygateEndpointCandidates() {
  final ordered = <String>[kKeygateBaseUrl, ...kKeygateFallbackBaseUrls];
  final unique = <String>[];
  for (final raw in ordered) {
    final candidate = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (candidate.isEmpty || unique.contains(candidate)) {
      continue;
    }
    unique.add(candidate);
  }
  return unique;
}

/// 离线宽限：token 的 check-in 时间过期后，仍允许离线使用的天数。
/// 超过宽限且无法联网刷新时判定为未授权。
/// 取值偏宽：国内访问境外授权服务器偶有跨境抖动，宁可多给几天，
/// 也不要让正版用户在连续几次网络失败后被误降级成免费版。
const int kKeygateOfflineGraceDays = 7;

/// 购买/升级落地入口。当前没有独立商城，走邮件下单：
/// 客户发邮件说明要买的套餐 → 回授权码。有商城页后只需替换这一行的 URL。
const String kPurchasePageUrl = 'mailto:282063152@qq.com';

/// 免费版超出作品上限时抛出，UI 层据此引导升级，而不是显示通用失败。
class NovelFreeLimitException implements Exception {
  const NovelFreeLimitException(
    this.limit, {
    this.contentKind = contentKindNovel,
  });

  /// 触发时的免费额度。
  final int limit;

  /// 触发额度的库（novel / screenplay / canvas），用于提示文案点名。
  final String contentKind;

  @override
  String toString() =>
      'NovelFreeLimitException(limit: $limit, contentKind: $contentKind)';
}

/// 当前授权状态。只承载数据，校验与持久化在 LicenseService。
class LicenseState {
  const LicenseState({
    required this.tier,
    this.expiresAt,
    this.licenseKey,
    this.token,
    this.checkInAt,
    this.planName,
    this.deviceId,
    this.licenseId,
    this.features = const <String, dynamic>{},
  });

  const LicenseState.free()
    : tier = LicenseTier.free,
      expiresAt = null,
      licenseKey = null,
      token = null,
      checkInAt = null,
      planName = null,
      deviceId = null,
      licenseId = null,
      features = const <String, dynamic>{};

  final LicenseTier tier;

  /// 授权本身到期时间（token 的 `vun`）；为空表示永久授权。
  final DateTime? expiresAt;

  /// 用户输入的授权码（Keygate 的 `KG-...`）。
  final String? licenseKey;

  /// Keygate 签发的 Ed25519 token，启动时本地验签。
  final String? token;

  /// token 的 `exp`：到这个时间需要联网 verify 刷新。
  final DateTime? checkInAt;

  /// 服务端套餐名（如 Standard / 专业版），用于展示。
  final String? planName;

  /// 可直接展示的套餐名：服务端偶尔把套餐主键（UUID）当名字下发，
  /// 这种值对用户毫无意义，统一按"没有套餐名"处理，绝不进界面。
  String? get planDisplayName {
    final name = planName?.trim();
    if (name == null || name.isEmpty || looksLikeMachineId(name)) {
      return null;
    }
    return name;
  }

  /// 激活绑定的设备指纹（Keygate `identifier`）。
  final String? deviceId;

  final String? licenseId;

  /// 服务端下发的功能清单（token 的 `ftr`），可包含 tier、max_novels 等。
  final Map<String, dynamic> features;

  bool get isFree => tier == LicenseTier.free;

  bool get isActivated => tier != LicenseTier.free;

  bool get isPermanent => expiresAt == null;

  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);

  /// 是否需要在下次启动时联网刷新 token（过期超过宽限才算问题）。
  bool get needsCheckIn {
    final at = checkInAt;
    if (at == null) {
      return true;
    }
    return DateTime.now().isAfter(at);
  }

  /// 离线宽限是否已用尽（过期超过 kKeygateOfflineGraceDays 天）。
  bool get isCheckInGraceOver {
    final at = checkInAt;
    if (at == null) {
      return true;
    }
    return DateTime.now().isAfter(
      at.add(const Duration(days: kKeygateOfflineGraceDays)),
    );
  }

  /// 读取 features 里的整数值（数字 / 数字字符串），否则 null。
  int? _featureInt(String key) {
    final raw = features[key];
    if (raw is num) {
      return raw.toInt();
    }
    if (raw is String) {
      return int.tryParse(raw.trim());
    }
    return null;
  }

  /// 指定库的作品数量上限；null 表示不限。
  ///
  /// 取值优先级：库专属字段（max_novels / max_screenplays / max_canvases）
  /// > max_works 兜底 > 内置默认（免费版每库 [kFreeTierWorksPerKind]，已激活不限）。
  int? worksLimitFor(String kind) {
    final dedicated = switch (kind) {
      contentKindScreenplay => _featureInt('max_screenplays'),
      contentKindCanvas => _featureInt('max_canvases'),
      _ => _featureInt('max_novels'),
    };
    if (dedicated != null) {
      return dedicated;
    }
    final overall = _featureInt('max_works');
    if (overall != null) {
      return overall;
    }
    return isActivated ? null : kFreeTierWorksPerKind;
  }

  /// 读取 features 里的布尔值（bool / 0-1 / 字符串），否则返回 null。
  bool? _featureBool(String key) {
    final raw = features[key];
    if (raw is bool) {
      return raw;
    }
    if (raw is num) {
      return raw != 0;
    }
    if (raw is String) {
      final normalized = raw.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
        return true;
      }
      if (normalized == 'false' || normalized == '0' || normalized == 'no') {
        return false;
      }
    }
    return null;
  }

  /// 深度质检权限：文风体检 / 剧本体检 / 全季节奏图 / 连续性巡检。
  bool get canUseCraftReview =>
      _featureBool('craft_review') ?? (tier != LicenseTier.free);

  /// 专业交付导出权限：Final Draft (.fdx) / 打印版 HTML / JSON 制片包 / CSV 镜头表。
  bool get canExportPro =>
      _featureBool('export_pro') ??
      (tier == LicenseTier.pro || tier == LicenseTier.studio);

  /// 模板克隆权限：从内置 20 集短剧范本一键新建独立项目。
  bool get canCloneTemplate =>
      _featureBool('template_clone') ??
      (tier == LicenseTier.pro || tier == LicenseTier.studio);

  /// 批量导出与团队工作流权限（工作室版）。
  bool get canBatchExport =>
      _featureBool('batch_export') ?? (tier == LicenseTier.studio);

  /// 作品数量上限（小说库）；null 表示不限。
  int? get novelLimit => worksLimitFor(contentKindNovel);

  /// 可用 = 已激活、未过期，且离线宽限未用尽。
  bool get isUsable => isActivated && !isExpired && !isCheckInGraceOver;

  LicenseState copyWith({
    LicenseTier? tier,
    DateTime? expiresAt,
    String? licenseKey,
    String? token,
    DateTime? checkInAt,
    String? planName,
    String? deviceId,
    String? licenseId,
    Map<String, dynamic>? features,
  }) {
    return LicenseState(
      tier: tier ?? this.tier,
      expiresAt: expiresAt ?? this.expiresAt,
      licenseKey: licenseKey ?? this.licenseKey,
      token: token ?? this.token,
      checkInAt: checkInAt ?? this.checkInAt,
      planName: planName ?? this.planName,
      deviceId: deviceId ?? this.deviceId,
      licenseId: licenseId ?? this.licenseId,
      features: features ?? this.features,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'tier': tier.name,
    'expiresAt': expiresAt?.toIso8601String(),
    'licenseKey': licenseKey,
    'token': token,
    'checkInAt': checkInAt?.toIso8601String(),
    'planName': planName,
    'deviceId': deviceId,
    'licenseId': licenseId,
    'features': features,
  };

  static LicenseState fromJson(Map<String, dynamic> json) {
    final tierName = json['tier'] as String? ?? 'free';
    final tier = LicenseTier.values.firstWhere(
      (value) => value.name == tierName,
      orElse: () => LicenseTier.free,
    );
    final expiresRaw = json['expiresAt'] as String?;
    final checkInRaw = json['checkInAt'] as String?;
    final featuresRaw = json['features'];
    return LicenseState(
      tier: tier,
      expiresAt: expiresRaw == null ? null : DateTime.tryParse(expiresRaw),
      licenseKey: json['licenseKey'] as String?,
      token: json['token'] as String?,
      checkInAt: checkInRaw == null ? null : DateTime.tryParse(checkInRaw),
      planName: json['planName'] as String?,
      deviceId: json['deviceId'] as String?,
      licenseId: json['licenseId'] as String?,
      features: featuresRaw is Map
          ? featuresRaw.map(
              (key, value) => MapEntry(key.toString(), value),
            )
          : const <String, dynamic>{},
    );
  }
}

/// 判断一个字符串是不是机器标识（UUID、长十六进制串等），
/// 这类值可能是服务端把主键当名字下发，不能直接展示给用户。
final _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final _hexIdPattern = RegExp(r'^[0-9a-fA-F]{16,}$');

bool looksLikeMachineId(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  return _uuidPattern.hasMatch(trimmed) || _hexIdPattern.hasMatch(trimmed);
}
