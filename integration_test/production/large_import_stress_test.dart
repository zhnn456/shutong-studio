// 职责: 在真实 Windows 窗口与真实 FFmpegKit 原生插件下验证「大视频导入」这一历史卡死现场：
//       200MB 正常视频必须在时限内导入完成；200MB 残缺文件（缺 moov）必须快速失败，不许挂死。
// 关联文件:
//   lib/shared/services/production/import_orchestrator.dart
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/import_orchestrator.dart';
import 'package:reveric/shared/services/production/media_service.dart';

const _largeVideo = r'D:\shutong studio\测试素材\压测大视频_200MB.mp4';
const _truncated = r'D:\shutong studio\测试素材\压测残缺大视频.mp4';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // 用纯 test 而不是 testWidgets：本仓库现有集成测试在 teardown 会被
  // 「SemanticsHandle was active」判失败，那是框架侧语义句柄泄漏，与业务无关。
  test('200MB 视频在真实原生插件下必须导入成功，残缺大视频必须快速失败', () async {
    final source = File(_largeVideo);
    expect(source.existsSync(), isTrue, reason: '压测素材缺失：$_largeVideo');
    final dir = await Directory.systemTemp.createTemp('reveric_large_');
    final db = AppDatabase.forTest(NativeDatabase.memory());
    final media = MediaService(FfmpegRunner());
    final importer = MediaImportOrchestrator();
    try {
      final watch = Stopwatch()..start();
      final asset = await importer
          .run(
            database: db,
            root: dir,
            media: media,
            file: source,
            name: '压测大视频.mp4',
            novelId: 'stress',
            purpose: AssetPurpose.production_upload,
            cancellation: MediaCancellation(),
          )
          .timeout(const Duration(minutes: 3));
      watch.stop();
      // ignore: avoid_print
      print('[STRESS] 真实原生插件 200MB 导入 ${watch.elapsedMilliseconds} ms id=${asset.id}');
      expect(asset.type, 'video');
      expect(watch.elapsed, lessThan(const Duration(seconds: 90)));

      final broken = File(_truncated);
      expect(broken.existsSync(), isTrue, reason: '压测素材缺失：$_truncated');
      final failWatch = Stopwatch()..start();
      Object? failure;
      try {
        await importer
            .run(
              database: db,
              root: dir,
              media: media,
              file: broken,
              name: '残缺.mp4',
              novelId: 'stress',
              purpose: AssetPurpose.production_upload,
              cancellation: MediaCancellation(),
            )
            .timeout(const Duration(minutes: 2));
      } on Object catch (error) {
        failure = error;
      }
      failWatch.stop();
      // ignore: avoid_print
      print('[STRESS] 残缺 200MB 失败耗时 ${failWatch.elapsedMilliseconds} ms 类型 ${failure.runtimeType}');
      expect(failure, isA<MediaException>());
      expect(failWatch.elapsed, lessThan(const Duration(seconds: 90)));
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}