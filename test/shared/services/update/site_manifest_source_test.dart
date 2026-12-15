// 职责: 验证官网静态清单更新源与降级包装的行为
// 关联文件:
//   lib/shared/services/update/sources/site_manifest_source.dart
//   lib/shared/services/update/sources/fallback_source.dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/services/update.dart';

const _manifestUrl = 'https://debiaoai.com/shutong/update.json';

Map<String, Object> _manifest({
  String version = '0.6.33',
  String? windowsUrl = 'https://debiaoai.com/shutong/download/x-setup.exe',
}) => {
  'version': version,
  'notes': '本次更新说明',
  'assets': {
    'windows': {
      'url': windowsUrl,
      'size': 85366636,
      'mirror_url': 'https://example.com/mirror/x-setup.exe',
    },
  },
};

Future<UpdateCheckResult> _check({
  String current = '0.6.32',
  Map<String, Object>? manifest,
  int statusCode = 200,
  void Function(http.Request request)? onRequest,
}) {
  final source = SiteManifestSource(
    manifestUrl: _manifestUrl,
    operatingSystem: 'windows',
    createClient: () => MockClient((request) async {
      onRequest?.call(request);
      return http.Response.bytes(
        utf8.encode(jsonEncode(manifest ?? _manifest())),
        statusCode,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  return source.checkForUpdate(current);
}

class _FixedSource implements UpdateSource {
  _FixedSource(this.result);
  final UpdateCheckResult result;
  int calls = 0;

  @override
  Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    calls++;
    return result;
  }
}

void main() {
  group('SiteManifestSource', () {
    test('新版本返回下载地址、大小、说明与镜像', () async {
      Uri? seen;
      final result = await _check(onRequest: (request) => seen = request.url);

      expect(result, isA<UpdateAvailable>());
      final info = (result as UpdateAvailable).info;
      expect(info.version, '0.6.33');
      expect(info.downloadUrl, 'https://debiaoai.com/shutong/download/x-setup.exe');
      expect(info.fallbackDownloadUrl, 'https://example.com/mirror/x-setup.exe');
      expect(info.fileSize, 85366636);
      expect(info.releaseNotes, '本次更新说明');

      // 带时间戳绕缓存，并带上当前平台与版本
      expect(seen!.queryParameters['platform'], 'windows');
      expect(seen!.queryParameters['current'], '0.6.32');
      expect(seen!.queryParameters.containsKey('t'), isTrue);
    });

    test('版本相同返回已是最新', () async {
      final result = await _check(manifest: _manifest(version: '0.6.32'));
      expect(result, isA<UpdateUpToDate>());
    });

    test('清单缺少当前平台资产时判为失败', () async {
      final result = await _check(
        manifest: {'version': '0.6.33', 'assets': {}},
      );
      expect(result, isA<UpdateCheckFailed>());
    });

    test('非 200 判为失败', () async {
      final result = await _check(statusCode: 404);
      expect(result, isA<UpdateCheckFailed>());
    });
  });

  group('FallbackUpdateSource', () {
    test('主源失败时切备用源', () async {
      final secondary = _FixedSource(
        const UpdateAvailable(
          UpdateInfo(version: '0.6.33', downloadUrl: 'https://x/y.exe'),
        ),
      );
      final source = FallbackUpdateSource(
        primary: _FixedSource(
          const UpdateCheckFailed('boom'),
        ),
        secondary: secondary,
      );

      final result = await source.checkForUpdate('0.6.32');

      expect(result, isA<UpdateAvailable>());
      expect(secondary.calls, 1);
    });

    test('主源已给出确定答案时不再打扰备用源', () async {
      final secondary = _FixedSource(
        const UpdateAvailable(
          UpdateInfo(version: '9.9.9', downloadUrl: 'https://x/y.exe'),
        ),
      );
      final source = FallbackUpdateSource(
        primary: _FixedSource(const UpdateUpToDate()),
        secondary: secondary,
      );

      final result = await source.checkForUpdate('0.6.32');

      expect(result, isA<UpdateUpToDate>());
      expect(secondary.calls, 0);
    });
  });
}
