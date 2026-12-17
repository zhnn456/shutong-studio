// 职责: 真实调用本机 FFmpeg 验证中置提取人声/伴奏滤镜与取消后临时目录清理；缺 ffmpeg 时优雅跳过。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/media_service.dart';

/// 测试用系统 ffmpeg 执行器：走 Process.start 调用本机 ffmpeg，支持取消 kill。
class _SystemFfmpegRunner extends FfmpegRunner {
  @override
  Future<FfmpegExecutionResult> executeCommand(
    List<String> arguments, {
    required MediaCancellation cancellation,
  }) => _run('ffmpeg', arguments, cancellation);

  Future<FfmpegExecutionResult> _run(
    String binary,
    List<String> arguments,
    MediaCancellation cancellation,
  ) async {
    if (cancellation.cancelled) {
      return const FfmpegExecutionResult(exitCode: null, cancelled: true);
    }
    final process = await Process.start(binary, ['-hide_banner', ...arguments]);
    cancellation.addCancelListener(() => process.kill());
    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode;
    final output = '${await stdoutFuture}${await stderrFuture}';
    return FfmpegExecutionResult(
      exitCode: code,
      output: output,
      cancelled: cancellation.cancelled,
    );
  }

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    final result = await _run(
      probe ? 'ffprobe' : 'ffmpeg',
      arguments,
      cancellation,
    );
    if (result.cancelled || cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    if (result.exitCode != 0) {
      throw MediaException(
        MediaFailure.encoding_failed,
        message: result.output,
      );
    }
    return result.output;
  }
}

Future<bool> _ffmpegAvailable() async {
  try {
    final result = await Process.run('ffmpeg', const ['-hide_banner', '-version']);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  test('real ffmpeg separates center vocals and accompaniment and cancels cleanly', () async {
    if (!await _ffmpegAvailable()) {
      markTestSkipped('ffmpeg not available on PATH; skipping real separation test');
      return;
    }
    final dir = await Directory.systemTemp.createTemp('stem-ffmpeg-');
    addTearDown(() => dir.delete(recursive: true));
    final input = File('${dir.path}/stereo.wav');
    // 左声道=中置440Hz+侧声道660Hz，右声道=中置440Hz-侧声道660Hz。
    final generated = await Process.run('ffmpeg', [
      '-y',
      '-hide_banner',
      '-f',
      'lavfi',
      '-i',
      'aevalsrc=0.5*sin(2*PI*440*t)+0.3*sin(2*PI*660*t)|0.5*sin(2*PI*440*t)-0.3*sin(2*PI*660*t):d=1:s=44100',
      input.path,
    ]);
    expect(generated.exitCode, 0, reason: '${generated.stderr}');

    final service = MediaService(_SystemFfmpegRunner());
    expect(await service.isFfmpegAvailable(), isTrue);

    final vocals = await service.extractVocals(input.path);
    addTearDown(vocals.dispose);
    expect(await vocals.file.exists(), isTrue);
    expect(await vocals.file.length(), greaterThan(0));
    expect(vocals.info.hasAudio, isTrue);

    final accompaniment = await service.extractAccompaniment(input.path);
    addTearDown(accompaniment.dispose);
    expect(await accompaniment.file.exists(), isTrue);
    expect(await accompaniment.file.length(), greaterThan(0));
    expect(accompaniment.info.hasAudio, isTrue);

    // 取消：已取消的 token 立即报 cancelled，不遗留临时目录。
    final before = Directory.systemTemp
        .listSync()
        .whereType<Directory>()
        .where((entry) => entry.path.contains('reveric_media_transform_'))
        .map((entry) => entry.path)
        .toSet();
    final cancellation = MediaCancellation();
    await cancellation.cancel();
    await expectLater(
      service.extractVocals(input.path, cancellation: cancellation),
      throwsA(
        isA<MediaException>().having(
          (e) => e.reason,
          'reason',
          MediaFailure.cancelled,
        ),
      ),
    );
    final after = Directory.systemTemp
        .listSync()
        .whereType<Directory>()
        .where((entry) => entry.path.contains('reveric_media_transform_'))
        .map((entry) => entry.path)
        .toSet();
    expect(after.difference(before), isEmpty);
  });
}
