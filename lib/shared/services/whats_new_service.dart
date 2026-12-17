// 职责: 读取内置的本地更新说明（assets/updates/changelog.json），判断当前版本
// 或从上次成功运行版本跨越的多个版本是否还没被用户看过。
// 关联文件:
//   lib/desktop/widgets/whats_new/whats_new_host.dart
//   assets/updates/changelog.json
//   pubspec.yaml（assets 需声明 assets/updates/，否则打包后读不到）
//   lib/shared/app_config.dart（appVersion 为当前版本号）
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_config.dart';

/// 一条本地更新说明。文案按语言键存放，缺对应语言时回落中文。
class WhatsNewRelease {
  const WhatsNewRelease({
    required this.version,
    required this.date,
    required this.titles,
    required this.items,
  });

  final String version;
  final String date;
  final Map<String, String> titles;
  final List<Map<String, String>> items;

  String title(String languageCode) => _pick(titles, languageCode);

  String itemAt(int index, String languageCode) =>
      _pick(items[index], languageCode);

  static String _pick(Map<String, String> map, String languageCode) {
    final exact = map[languageCode];
    if (exact != null && exact.isNotEmpty) return exact;
    final zh = map['zh'];
    if (zh != null && zh.isNotEmpty) return zh;
    return map.isEmpty ? '' : map.values.first;
  }

  static Map<String, String> _localizedMap(dynamic raw) {
    if (raw is! Map) return const <String, String>{};
    final result = <String, String>{};
    raw.forEach((key, value) {
      if (value == null) return;
      result[key.toString()] = value.toString();
    });
    return result;
  }

  /// 解析单条 release；字段缺失时用空值兜底，不让一条坏数据挡住整次展示。
  factory WhatsNewRelease.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <Map<String, String>>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        final map = _localizedMap(entry);
        if (map.isNotEmpty) items.add(map);
      }
    }
    return WhatsNewRelease(
      version: json['version']?.toString() ?? '',
      date: json['date']?.toString() ?? '',
      titles: _localizedMap(json['title']),
      items: items,
    );
  }
}

/// 升级后需要展示的一组版本说明。
class WhatsNewSnapshot {
  const WhatsNewSnapshot({
    required this.releases,
    this.previousVersion,
  });

  final List<WhatsNewRelease> releases;
  final String? previousVersion;

  bool get isMultiVersion => releases.length > 1;
}

/// 本地更新说明的读取与「已读」记录。
/// 口径：当前版本未读时展示；跨版本升级时把上次运行版本之后的说明按版本列出。
class WhatsNewService {
  const WhatsNewService();

  static const _seenVersionKey = 'whats_new_seen_version';
  static const _lastRunVersionKey = 'whats_new_last_run_version';
  static const _assetPath = 'assets/updates/changelog.json';

  /// 当前版本存在说明、且用户还没看过时返回该条；任何异常一律静默返回 null。
  Future<WhatsNewRelease?> pendingRelease() async {
    final snapshot = await pendingSnapshot();
    if (snapshot.releases.isEmpty) return null;
    return snapshot.releases.first;
  }

  /// 返回本次启动需要展示的版本说明。
  Future<WhatsNewSnapshot> pendingSnapshot() async {
    try {
      final current = await _releaseForVersion(appVersion);
      if (current == null || current.items.isEmpty) {
        return const WhatsNewSnapshot(releases: []);
      }

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_seenVersionKey) == appVersion) {
        return const WhatsNewSnapshot(releases: []);
      }

      final previousVersion = prefs.getString(_lastRunVersionKey);
      if (previousVersion == null ||
          previousVersion == appVersion ||
          !isNewerVersion(appVersion, previousVersion)) {
        return WhatsNewSnapshot(
          releases: [current],
          previousVersion: previousVersion,
        );
      }

      final all = await _loadReleases();
      final crossed = all
          .where((release) =>
              release.version.isNotEmpty &&
              isNewerVersion(release.version, previousVersion) &&
              !isNewerVersion(release.version, appVersion))
          .toList();

      // 若当前版本说明缺失，不展示半截历史；由调用方静默降级。
      if (!crossed.any((release) => release.version == appVersion)) {
        return WhatsNewSnapshot(
          releases: [current],
          previousVersion: previousVersion,
        );
      }

      crossed.sort((a, b) => compareVersions(b.version, a.version));
      return WhatsNewSnapshot(
        releases: crossed,
        previousVersion: previousVersion,
      );
    } catch (_) {
      return const WhatsNewSnapshot(releases: []);
    }
  }

  /// 用户关掉浮窗后落盘；写失败也不影响主流程，下次最多再弹一次。
  Future<void> markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_seenVersionKey, appVersion);
      await prefs.setString(_lastRunVersionKey, appVersion);
    } catch (_) {
      // 忽略：写不进去只会导致重复展示，不阻塞使用。
    }
  }

  Future<List<WhatsNewRelease>> _loadReleases() async {
    final raw = await rootBundle.loadString(_assetPath);
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const [];
    final list = decoded['releases'];
    if (list is! List) return const [];

    final result = <WhatsNewRelease>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final release = WhatsNewRelease.fromJson(
        Map<String, dynamic>.from(entry),
      );
      if (release.version.isNotEmpty && release.items.isNotEmpty) {
        result.add(release);
      }
    }
    return result;
  }

  Future<WhatsNewRelease?> _releaseForVersion(String version) async {
    final releases = await _loadReleases();
    for (final release in releases) {
      if (release.version == version) return release;
    }
    return null;
  }

  /// 与更新源保持一致的语义化版本比较：a > b 返回 true。
  static bool isNewerVersion(String a, String b) =>
      compareVersions(a, b) > 0;

  static int compareVersions(String a, String b) {
    List<int> parts(String value) {
      final core = value.split('+').first;
      return core
          .split('.')
          .map((part) => int.tryParse(part) ?? 0)
          .toList();
    }

    final left = parts(a);
    final right = parts(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l > r ? 1 : -1;
    }
    return 0;
  }
}
