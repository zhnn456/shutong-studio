// 职责: 验证升级后说明按上次运行版本跨版本汇总、已读去重和版本记录落盘。
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/app_config.dart';
import 'package:reveric/shared/services/whats_new_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const assetPath = 'assets/updates/changelog.json';
  final changelog = jsonEncode({
    'releases': [
      {
        'version': appVersion,
        'date': '2026-12-18',
        'title': {'zh': '新版标题'},
        'items': [
          {'zh': '新版要点 A'},
          {'zh': '新版要点 B'},
        ],
      },
      {
        'version': '0.6.37',
        'date': '2026-12-16',
        'title': {'zh': '上一版标题'},
        'items': [
          {'zh': '上一版要点'},
        ],
      },
      {
        'version': '0.6.36',
        'date': '2026-12-15',
        'title': {'zh': '更早版本'},
        'items': [
          {'zh': '不应出现'},
        ],
      },
    ],
  });

  setUp(() {
    rootBundle.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      if (message == null) return null;
      final key = utf8.decode(message.buffer.asUint8List());
      if (key == assetPath) {
        return ByteData.sublistView(
          Uint8List.fromList(utf8.encode(changelog)),
        );
      }
      return null;
    });
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    rootBundle.clear();
  });

  test('从旧版本升级时按新版本到旧版本汇总', () async {
    SharedPreferences.setMockInitialValues({
      'whats_new_last_run_version': '0.6.36',
    });

    final snapshot = await const WhatsNewService().pendingSnapshot();

    expect(snapshot.previousVersion, '0.6.36');
    expect(snapshot.isMultiVersion, isTrue);
    expect(
      snapshot.releases.map((release) => release.version),
      [appVersion, '0.6.37'],
    );
    expect(snapshot.releases.first.items.first['zh'], '新版要点 A');
  });

  test('当前版本已读后不再展示', () async {
    SharedPreferences.setMockInitialValues({
      'whats_new_seen_version': appVersion,
      'whats_new_last_run_version': '0.6.37',
    });

    final snapshot = await const WhatsNewService().pendingSnapshot();

    expect(snapshot.releases, isEmpty);
  });

  test('没有历史版本时只展示当前版本', () async {
    final snapshot = await const WhatsNewService().pendingSnapshot();

    expect(snapshot.previousVersion, isNull);
    expect(snapshot.isMultiVersion, isFalse);
    expect(snapshot.releases.single.version, appVersion);
  });

  test('关闭说明后记录已读版本和最后运行版本', () async {
    SharedPreferences.setMockInitialValues({
      'whats_new_last_run_version': '0.6.36',
    });

    await const WhatsNewService().markSeen();
    final prefs = await SharedPreferences.getInstance();

    expect(prefs.getString('whats_new_seen_version'), appVersion);
    expect(prefs.getString('whats_new_last_run_version'), appVersion);
  });
}
