// 职责: 为导演台测试提供真实主题与本地化资源。
// 关联文件:
//   lib/shared/localization/merging_asset_loader.dart
//   lib/shared/theme/theme.dart
//   lib/shared/utils/storage_paths.dart（画布 composer 会读应用目录）
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

Future<void> initializeDirectorTest() async {
  SharedPreferences.setMockInitialValues({});
  await EasyLocalization.ensureInitialized();
  // 画布 composer 会读应用目录（媒体库在构造时解析 file_workspaces），
  // 未初始化时直接抛 StateError，界面整块渲染失败。
  if (!_storagePrepared) {
    final supportRoot = await Directory.systemTemp.createTemp('reveric-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => supportRoot.path,
        );
    await RevericPaths.initialize();
    _storagePrepared = true;
  }
}

bool _storagePrepared = false;

Widget directorTestApp(Widget child, {Locale locale = const Locale('en')}) =>
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
      path: 'assets/translations',
      assetLoader: const MergingAssetLoader(),
      startLocale: locale,
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      child: Builder(
        builder: (context) => MaterialApp(
          localizationsDelegates: context.localizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData(),
          builder: (context, child) =>
              RevericTheme(data: RevericThemeData.reveric, child: child!),
          home: Scaffold(body: child),
        ),
      ),
    );
