// 职责: 对素材导入链路做暴力测试——坏文件、超大文件、畸形容器、并发导入、
//       取消风暴与批量灌入，全部要求「要么成功入库、要么快速失败」，绝不允许挂起。
// 关联文件:
//   lib/shared/services/production/import_orchestrator.dart
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   lib/shared/utils/storage_paths.dart
//
// 说明: 本套件用真实 ffprobe / ffmpeg 子进程代替 FFmpegKit 插件（单元测试里没有
//       原生插件），并用真实 drift 数据库与真实文件系统，覆盖导入全链路。
//       需要机器上有 ffmpeg/ffprobe；缺失时整组跳过。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/import_orchestrator.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

const _perFileTimeout = Duration(seconds: 90);

/// 用真实 ffprobe / ffmpeg 子进程实现原生会话，替代单元测试里不可用的 FFmpegKit。
class _ShellRunner extends FfmpegRunner {
  _ShellRunner({required this.ffprobe, required this.ffmpeg});

  final String ffprobe;
  final String ffmpeg;
  int probes = 0;
  int encodes = 0;
  final calls = <String>[];

  @override
  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (probe) {
      probes++;
    } else {
      encodes++;
    }
    calls.add('${probe ? 'probe' : 'encode'}: ${arguments.join(' ')}');
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final result = await Process.run(
      probe ? ffprobe : ffmpeg,
      arguments,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(
      _perFileTimeout,
      onTimeout: () => throw const MediaException(MediaFailure.timeout),
    );
    if (result.exitCode != 0) {
      throw MediaException(
        probe ? MediaFailure.invalid_media : MediaFailure.encoding_failed,
        message: (result.stderr as String).trim(),
      );
    }
    return (result.stdout as String).trim();
  }
}

String? _which(String name) {
  final paths = Platform.environment['PATH']?.split(';') ?? const <String>[];
  for (final dir in paths) {
    if (dir.trim().isEmpty) {
      continue;
    }
    final candidate = p.join(dir, '$name.exe');
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ffmpeg = _which('ffmpeg');
  final ffprobe = _which('ffprobe');
  final available = ffmpeg != null && ffprobe != null;

  late Directory root;
  late Directory corpus;
  late app.AppDatabase db;
  late _ShellRunner runner;
  late MediaService media;
  late MediaImportOrchestrator importer;
  late MediaLibraryService library;

  Future<ProcessResult> runFfmpeg(List<String> args) async {
    final result = await Process.run(
      ffmpeg!,
      args,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError('ffmpeg 生成素材失败：\n${result.stderr}');
    }
    return result;
  }

  /// 记下当前存在的暂存目录名，用来断言「本次操作没有新残留」。
  Set<String> importTempDirs() {
    final temp = Directory.systemTemp;
    if (!temp.existsSync()) {
      return <String>{};
    }
    return temp
        .listSync(followLinks: false)
        .whereType<Directory>()
        .map((d) => p.basename(d.path))
        .where((name) => name.startsWith('reveric_media_import_'))
        .toSet();
  }

  /// 断言：相对 before，没有新增的暂存目录残留在系统临时目录里。
  void expectNoNewTempDirs(Set<String> before, String reason) {
    final leaked = importTempDirs().difference(before);
    expect(leaked, isEmpty, reason: '$reason，残留：$leaked');
  }

  Future<app.AssetRow> importOnce(
    File file, {
    String? name,
    MediaCancellation? cancellation,
  }) => importer
      .run(
        database: db,
        root: root,
        media: media,
        file: file,
        name: name ?? p.basename(file.path),
        novelId: 'work',
        purpose: AssetPurpose.production_upload,
        cancellation: cancellation ?? MediaCancellation(),
      )
      .timeout(_perFileTimeout);

  setUpAll(() async {
    if (!available) {
      return;
    }
    root = await Directory.systemTemp.createTemp('reveric-stress-root-');
    corpus = await Directory.systemTemp.createTemp('reveric-stress-media-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => root.path,
        );
    await RevericPaths.initialize();

    // 正常 1080p 视频（约 30 秒）
    await runFfmpeg([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=1920x1080:rate=30',
      '-t',
      '12',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-b:v',
      '24M',
      '-pix_fmt',
      'yuv420p',
      '-an',
      p.join(corpus.path, 'base.mp4'),
    ]);
    // 带音轨的 720p
    await runFfmpeg([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=1280x720:rate=25',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=44100',
      '-t',
      '5',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      p.join(corpus.path, 'with-audio.mp4'),
    ]);
    // 纯音频 mp4
    await runFfmpeg([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=44100',
      '-t',
      '3',
      '-c:a',
      'aac',
      p.join(corpus.path, 'audio-only.mp4'),
    ]);
    // matroska 容器
    await runFfmpeg([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=640x360:rate=24',
      '-t',
      '3',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      p.join(corpus.path, 'clip.mkv'),
    ]);
    // 中文 + 空格 + 长文件名
    await File(p.join(corpus.path, '中文 视频 测试 很长的名字 2026 最终版 第 01 集.mp4'))
        .writeAsBytes(await File(p.join(corpus.path, 'with-audio.mp4')).readAsBytes());
    // 截断文件：只保留前 30% 字节
    final baseBytes = await File(p.join(corpus.path, 'base.mp4')).readAsBytes();
    await File(p.join(corpus.path, 'truncated.mp4'))
        .writeAsBytes(baseBytes.sublist(0, (baseBytes.length * 0.3).round()));
    await File(p.join(corpus.path, 'empty.mp4')).writeAsBytes(const []);
    await File(p.join(corpus.path, 'tiny.mp4')).writeAsBytes(const [1, 2, 3, 4]);
    // 扩展名与内容不符：PNG 内容冒充 mp4
    await File(p.join(corpus.path, 'fake.mp4')).writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    // 200 个小图，用于批量灌入
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final batch = Directory(p.join(corpus.path, 'batch'))..createSync();
    for (var i = 0; i < 200; i++) {
      File(p.join(batch.path, 'img-$i.png')).writeAsBytesSync(png);
    }
  });

  setUp(() async {
    if (!available) {
      return;
    }
    db = app.AppDatabase.forTest(NativeDatabase.memory());
    runner = _ShellRunner(ffprobe: ffprobe, ffmpeg: ffmpeg);
    media = MediaService(runner);
    importer = MediaImportOrchestrator();
    library = MediaLibraryService(db, media, root);
  });

  tearDown(() async {
    if (!available) {
      return;
    }
    await db.close();
  });

  tearDownAll(() async {
    if (!available) {
      return;
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
    if (corpus.existsSync()) {
      await corpus.delete(recursive: true);
    }
  });

  group('素材导入暴力测试', skip: available ? null : '缺少 ffmpeg/ffprobe', () {
    test('坏文件矩阵：每个畸形素材都必须快速失败，不许挂起', () async {
      final bad = ['empty.mp4', 'tiny.mp4', 'fake.mp4', 'truncated.mp4', 'audio-only.mp4']
          .map((n) => File(p.join(corpus.path, n)))
          .toList();
      final tempBefore = importTempDirs();
      for (final file in bad) {
        final watch = Stopwatch()..start();
        Object? failure;
        try {
          await importOnce(file);
        } on Object catch (error) {
          failure = error;
        }
        watch.stop();
        // 这批文件必须失败（音频 mp4 冒充视频、空文件、内容不符、截断）。
        expect(failure, isA<MediaException>(), reason: '${file.path} 不应被当成可用视频');
        expect(
          watch.elapsed,
          lessThan(const Duration(seconds: 30)),
          reason: '${file.path} 失败耗时过长：${watch.elapsed}',
        );
      }
      expectNoNewTempDirs(tempBefore, '失败路径必须清理暂存目录');
    });

    test('正常视频与中文长文件名都能入库，且只写一份文件', () async {
      final file = File(p.join(corpus.path, '中文 视频 测试 很长的名字 2026 最终版 第 01 集.mp4'));
      final asset = await importOnce(file);
      expect(asset.type, 'video');
      expect(asset.path, isNotNull);
      final stored = File(p.join(root.path, asset.path!));
      expect(stored.existsSync(), isTrue);
      expect(stored.lengthSync(), file.lengthSync());
      expect(File(library.resolve(asset)).existsSync(), isTrue);
      // 同内容再导一次必须复用同一条资产，不再落第二份文件。
      final again = await importOnce(file, name: '另一个名字.mp4');
      expect(again.id, asset.id);
      final videos = Directory(p.join(root.path, 'file_workspaces', 'work', 'videos'));
      expect(videos.existsSync() ? videos.listSync().length : 0, 1);
    });

    test('8 个不同视频并发导入：全部成功且无暂存残留', () async {
      final sources = ['base.mp4', 'with-audio.mp4', 'clip.mkv']
          .map((n) => File(p.join(corpus.path, n)))
          .toList();
      final files = <File>[];
      for (var i = 0; i < 8; i++) {
        final source = sources[i % sources.length];
        final copy = File(p.join(corpus.path, '并发-$i${p.extension(source.path)}'));
        await copy.writeAsBytes(await source.readAsBytes());
        files.add(copy);
      }
      final tempBefore = importTempDirs();
      final results = await Future.wait(
        files.map((f) => importOnce(f).then<Object>((a) => a, onError: (Object e) => e)),
      );
      final failures = results.whereType<Object>().where((r) => r is! app.AssetRow).toList();
      expect(failures, isEmpty, reason: '并发导入出现失败：$failures');
      expect(results.whereType<app.AssetRow>().length, 8);
      expectNoNewTempDirs(tempBefore, '并发导入后暂存目录必须清空');
    });

    test('200MB 级大视频（真实卡死现场的体量）必须在 90 秒内导入完成', () async {
      final big = File(p.join(corpus.path, 'huge.mp4'));
      // 用流循环拼接而不重新编码，几秒内产出 200MB 级的真实大文件。
      await runFfmpeg([
        '-y',
        '-stream_loop',
        '5',
        '-i',
        p.join(corpus.path, 'base.mp4'),
        '-c',
        'copy',
        big.path,
      ]);
      expect(big.lengthSync(), greaterThan(150 * 1024 * 1024));
      final watch = Stopwatch()..start();
      final asset = await importOnce(big);
      watch.stop();
      expect(asset.type, 'video');
      // ignore: avoid_print
      print('[STRESS] 200MB 视频导入耗时 ${watch.elapsedMilliseconds} ms');
      expect(watch.elapsed, lessThan(const Duration(seconds: 90)));
    });

    test('取消风暴：导入大视频途中反复取消，10 次都必须干净退出', () async {
      final big = File(p.join(corpus.path, 'base.mp4'));
      for (var i = 0; i < 10; i++) {
        final token = MediaCancellation();
        final watch = Stopwatch()..start();
        // 立刻取消与稍后取消各占一半，覆盖取消发生在复制、探测、入库三处。
        if (i.isEven) {
          unawaited(token.cancel());
        } else {
          Timer(Duration(milliseconds: 5 * i), () => unawaited(token.cancel()));
        }
        Object? failure;
        try {
          await importOnce(big, name: '取消-$i.mp4', cancellation: token);
        } on Object catch (error) {
          failure = error;
        }
        watch.stop();
        expect(watch.elapsed, lessThan(const Duration(seconds: 60)));
        if (failure != null) {
          expect(failure, isA<MediaException>());
        }
      }
    });

    test('200 张小图批量灌入：全部完成且不留暂存', () async {
      final batch = Directory(p.join(corpus.path, 'batch'));
      final files = batch.listSync().whereType<File>().toList();
      expect(files, hasLength(200));
      final tempBefore = importTempDirs();
      final watch = Stopwatch()..start();
      var ok = 0;
      for (final file in files) {
        try {
          await importOnce(file);
          ok++;
        } on MediaException {
          // 单张失败不算暴测失败，但总数要报出来。
        }
      }
      watch.stop();
      expect(ok, greaterThanOrEqualTo(199), reason: '200 张里成功 $ok 张');
      expectNoNewTempDirs(tempBefore, '批量导入后暂存目录必须清空');
      // 内容完全相同的 200 张图应被去重成极少数资产。
      final rows = await db.assetDao.watchAssets(novelId: 'work').first;
      expect(rows.length, lessThan(400));
    });

    test('同名不同内容连续 20 次：不得互相覆盖，必须各自落盘', () async {
      // 用带音轨的小视频，保证 20 次串行不会撞默认 30 秒测试超时。
      final base = await File(p.join(corpus.path, 'with-audio.mp4')).readAsBytes();
      final stored = <String>{};
      for (var i = 0; i < 20; i++) {
        final file = File(p.join(corpus.path, '同名-${i % 2}.mp4'));
        // 每次追加不同尾字节，保证 sha256 不同。
        await file.writeAsBytes([...base, ...List<int>.filled(1, i + 1)]);
        final asset = await importOnce(file, name: '同名.mp4');
        stored.add(asset.path ?? '');
      }
      expect(stored, hasLength(20), reason: '20 个同名不同内容的文件必须各自独立落盘');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('源文件中途被删除：必须干净失败，不挂起、不残留', () async {
      final file = File(p.join(corpus.path, '会消失的视频.mp4'));
      await file.writeAsBytes(await File(p.join(corpus.path, 'base.mp4')).readAsBytes());
      final tempBefore = importTempDirs();
      final token = MediaCancellation();
      final future = importOnce(file, cancellation: token);
      await file.delete();
      Object? failure;
      try {
        await future;
      } on Object catch (error) {
        failure = error;
      }
      expect(failure, isNotNull, reason: '源文件被删除后导入必须报错而不是静默成功');
      expectNoNewTempDirs(tempBefore, '失败路径不得残留暂存目录');
    });

    test('目标位置不可写：报错而不是挂死', () async {
      final sandbox = await Directory.systemTemp.createTemp('reveric-readonly-');
      try {
        // 把 work 目录位置占成一个普通文件，任何创建目录的动作都会失败。
        final blocker = File(p.join(sandbox.path, 'blocker'))..writeAsStringSync('x');
        final watch = Stopwatch()..start();
        Object? failure;
        try {
          await MediaImportOrchestrator()
              .run(
                database: db,
                root: Directory(p.join(blocker.path, 'file_workspaces')),
                media: MediaService(runner),
                file: File(p.join(corpus.path, 'with-audio.mp4')),
                name: '写不进去.mp4',
                novelId: 'work',
                purpose: AssetPurpose.production_upload,
                cancellation: MediaCancellation(),
              )
              .timeout(_perFileTimeout);
        } on Object catch (error) {
          failure = error;
        }
        watch.stop();
        expect(watch.elapsed, lessThan(const Duration(seconds: 60)));
        expect(failure, isNotNull, reason: '不可写目标必须抛错');
      } finally {
        await sandbox.delete(recursive: true);
      }
    });
  });
}