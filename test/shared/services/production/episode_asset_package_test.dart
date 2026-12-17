// 职责: 验证剧集资产包导出：媒体/提示词/字幕/分镜/清单 sha256、缺失资产记录、
// zip 内容与重复导出的可复现性。
// 关联文件:
//   lib/shared/services/production/episode_asset_package.dart
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/continuity.dart';
import 'package:reveric/shared/services/production/episode_asset_package.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase main;
  late ScreenplayService screenplay;
  late StoryboardService shots;
  late MediaLibraryService library;
  late Directory root;
  late Directory output;
  late String episodeId;
  late String sceneA;
  late String sceneB;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    main = app.AppDatabase.forTest(NativeDatabase.memory());
    root = Directory.systemTemp.createTempSync('episode-pkg-');
    output = Directory(p.join(root.path, 'out'));
    screenplay = ScreenplayService(db);
    final initial = await screenplay.createInitialStructure();
    episodeId = initial.episodeId;
    final screenplayId = (await db.screenplayDao.getRoot())!.id;
    sceneA = await screenplay.createScene(
      screenplayId: screenplayId,
      episodeId: episodeId,
      title: '夜雨',
    );
    sceneB = await screenplay.createScene(
      screenplayId: screenplayId,
      episodeId: episodeId,
      title: '码头',
    );
    shots = StoryboardService(db, contentKind: contentKindScreenplay);
    library = MediaLibraryService(main, MediaService(FfmpegRunner()), root);
  });

  tearDown(() async {
    await db.close();
    await main.close();
    root.deleteSync(recursive: true);
  });

  Future<List<int>> addVideoAsset(String id) async {
    final bytes = utf8.encode('video-bytes-$id');
    final relative = 'file_workspaces/work/$id.mp4';
    final file = File(p.join(root.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    await main.assetDao.insertAsset(
      app.AssetsCompanion.insert(
        id: id,
        type: 'video',
        name: Value(id),
        path: Value(relative),
        content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
        novelId: const Value('work'),
        purpose: 'production_generated',
      ),
    );
    return bytes;
  }

  Future<ProductionClipRow> addClip(
    String title,
    String prompt,
    int order, {
    required String scene,
    String? adopted,
    int? clipInMs,
    int? clipOutMs,
    Map<String, dynamic>? continuityOut,
    String? providerId,
  }) async {
    final clip = await shots.createVideo(
      episodeId,
      values: {
        'title': title,
        'prompt': prompt,
        'duration_ms': 4000,
        'ratio': '9:16',
        'resolution': '720p',
        'scene_id': scene,
        'sort_order': order,
      },
    );
    await shots.apply(clip.id, {
      ...shots.snapshot(clip),
      if (clipInMs != null) 'clip_in_ms': clipInMs,
      if (clipOutMs != null) 'clip_out_ms': clipOutMs,
      if (continuityOut != null) 'continuity_out': continuityOut,
      if (providerId != null) 'provider_id': providerId,
    });
    if (adopted != null) {
      await (db.update(db.productionClips)
            ..where((t) => t.id.equals(clip.id)))
          .write(ProductionClipsCompanion(adoptedAssetId: Value(adopted)));
    }
    return (await shots.getShot(clip.id))!;
  }

  test('exports media, prompts, subtitles, storyboard and checksum manifest', () async {
    final videoBytes = await addVideoAsset('vid-a');
    final clip1 = await addClip(
      '夜雨街道',
      '雨夜街道\n李默：你来了',
      1,
      scene: sceneA,
      adopted: 'vid-a',
      clipInMs: 500,
      clipOutMs: 2500,
      continuityOut: const ContinuityOut(
        visual: '门缝透光',
        action: '推门',
        dialogue: '“我回来了”',
      ).toJson(),
    );
    final clip2 = await addClip(
      '推门',
      '李默：动手吧',
      2,
      scene: sceneA,
      adopted: 'missing-asset',
    );
    final clip3 = await addClip(
      '码头',
      '无人对白',
      1,
      scene: sceneB,
      adopted: 'gone-file',
    );
    // 资产行存在但文件被删。
    await main.assetDao.insertAsset(
      app.AssetsCompanion.insert(
        id: 'gone-file',
        type: 'video',
        name: const Value('gone'),
        path: const Value('file_workspaces/work/gone.mp4'),
        content: const Value(VideoAssetContent(mimeType: 'video/mp4')),
        novelId: const Value('work'),
        purpose: 'production_generated',
      ),
    );
    await shots.setContinuityStale(clip2.id, true);

    final result = await const EpisodeAssetPackageExporter().export(
      shots: shots,
      library: library,
      episodeId: episodeId,
      parentDirectory: output,
      directoryName: 'pkg',
    );
    expect(result.clipCount, 3);
    expect(p.basename(result.directory.path), 'pkg');
    expect(result.zipFile.existsSync(), isTrue);
    expect(result.zipFile.lengthSync(), greaterThan(0));
    expect(result.missingAssets.length, 2);
    expect(
      result.missingAssets.map((item) => '${item['asset_id']}:${item['reason']}').toSet(),
      {'missing-asset:asset_missing', 'gone-file:file_missing'},
    );

    expect(result.files, contains('manifest.json'));
    expect(result.files, contains('storyboard.json'));
    expect(result.files, contains('episode.json'));
    expect(result.files, contains('subtitles/episode.srt'));
    expect(result.files, contains('prompts/001-夜雨街道.txt'));
    expect(result.files, contains('media/001-vid-a.mp4'));

    // 提示词文件：第一段含自身提示词，第二段承接上段连续性出口。
    final prompt1 = File(p.join(result.directory.path, 'prompts/001-夜雨街道.txt'));
    final prompt2 = File(p.join(result.directory.path, 'prompts/002-推门.txt'));
    expect(await prompt1.readAsString(), '雨夜街道\n李默：你来了');
    expect(await prompt2.readAsString(), contains('李默：动手吧'));
    expect(
      await prompt2.readAsString(),
      contains(
        const ContinuityOut(
          visual: '门缝透光',
          action: '推门',
          dialogue: '“我回来了”',
        ).formatForPrompt(),
      ),
    );
    // 跨场不继承上一场出口。
    final prompt3 = File(p.join(result.directory.path, 'prompts/003-码头.txt'));
    expect(await prompt3.readAsString(), '无人对白');

    // 媒体复制字节一致。
    final mediaFile = File(p.join(result.directory.path, 'media/001-vid-a.mp4'));
    expect(mediaFile.readAsBytesSync(), videoBytes);

    // 字幕按正片入出点与对白行切分：第一段 00:00:00,500 → 00:00:02,500。
    final srt = await File(
      p.join(result.directory.path, 'subtitles/episode.srt'),
    ).readAsString();
    expect(srt, contains('00:00:00,500 --> 00:00:02,500'));
    expect(srt, contains('李默：你来了'));
    expect(srt, contains('李默：动手吧'));
    expect(srt, contains('00:00:04,000 --> 00:00:08,000'));

    // storyboard 结构。
    final storyboard =
        jsonDecode(
              await File(
                p.join(result.directory.path, 'storyboard.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(storyboard['episode_id'], episodeId);
    final scenes = storyboard['scenes'] as List;
    expect(scenes.length, 2);
    expect((scenes[0] as Map)['clip_ids'], [clip1.id, clip2.id]);
    expect((scenes[1] as Map)['clip_ids'], [clip3.id]);
    final clipsJson = storyboard['clips'] as List;
    expect(clipsJson.length, 3);
    final firstClip = clipsJson[0] as Map;
    expect(firstClip['id'], clip1.id);
    expect(firstClip['clip_in_ms'], 500);
    expect(firstClip['clip_out_ms'], 2500);
    expect(firstClip['media_file'], 'media/001-vid-a.mp4');
    expect(firstClip['prompt_file'], 'prompts/001-夜雨街道.txt');
    expect((firstClip['continuity_out'] as Map)['visual'], '门缝透光');
    expect((clipsJson[1] as Map)['continuity_stale'], isTrue);
    expect((clipsJson[1] as Map)['media_file'], isNull);

    // episode.json 元信息。
    final episodeJson =
        jsonDecode(
              await File(
                p.join(result.directory.path, 'episode.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(episodeJson['format'], episodeAssetPackageFormat);
    expect(episodeJson['version'], episodeAssetPackageVersion);
    expect((episodeJson['episode'] as Map)['id'], episodeId);
    expect((episodeJson['clips'] as List).length, 3);

    // manifest：sha256 与磁盘字节一致，missing_assets 记录完整。
    final manifest =
        jsonDecode(
              await File(
                p.join(result.directory.path, 'manifest.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(manifest['format'], episodeAssetPackageFormat);
    expect(manifest['episode_id'], episodeId);
    expect(manifest['clip_count'], 3);
    expect(manifest['scene_count'], 2);
    expect(manifest['missing_assets'], result.missingAssets);
    final entries = manifest['files'] as List;
    expect(entries.map((entry) => (entry as Map)['path']).toSet(), {
      for (final path in result.files)
        if (path != 'manifest.json') path,
    });
    for (final raw in entries) {
      final entry = raw as Map;
      final file = File(p.join(result.directory.path, entry['path'] as String));
      expect(file.existsSync(), isTrue, reason: '${entry['path']}');
      final bytes = file.readAsBytesSync();
      expect(entry['bytes'], bytes.length);
      expect(entry['sha256'], sha256.convert(bytes).toString());
    }

    // zip 内包含全部文件，路径带包名。
    final archive = ZipDecoder().decodeBytes(result.zipFile.readAsBytesSync());
    final names = archive.files.map((file) => file.name).toSet();
    expect(names.length, result.files.length);
    expect(names, contains('pkg/manifest.json'));
    expect(names, contains('pkg/media/001-vid-a.mp4'));
  });

  test('repeated exports are byte-for-byte reproducible and refuse overwrite', () async {
    await addVideoAsset('vid-a');
    await addClip(
      '镜头',
      '李默：台词',
      1,
      scene: sceneA,
      adopted: 'vid-a',
    );
    const exporter = EpisodeAssetPackageExporter();
    final first = await exporter.export(
      shots: shots,
      library: library,
      episodeId: episodeId,
      parentDirectory: Directory(p.join(root.path, 'out1')),
      directoryName: 'same',
    );
    final second = await exporter.export(
      shots: shots,
      library: library,
      episodeId: episodeId,
      parentDirectory: Directory(p.join(root.path, 'out2')),
      directoryName: 'same',
    );
    Map<String, List<int>> snapshot(Directory dir) {
      final map = <String, List<int>>{};
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File) {
          map[p.relative(entity.path, from: dir.path).replaceAll('\\', '/')] =
              entity.readAsBytesSync();
        }
      }
      return map;
    }

    final a = snapshot(first.directory);
    final b = snapshot(second.directory);
    expect(a.keys.toList()..sort(), b.keys.toList()..sort());
    for (final key in a.keys) {
      expect(a[key], b[key], reason: key);
    }
    expect(first.files, second.files);

    await expectLater(
      exporter.export(
        shots: shots,
        library: library,
        episodeId: episodeId,
        parentDirectory: Directory(p.join(root.path, 'out1')),
        directoryName: 'same',
      ),
      throwsA(
        isA<EpisodeAssetPackageException>().having(
          (error) => error.code,
          'code',
          'package_exists',
        ),
      ),
    );
    await expectLater(
      exporter.export(
        shots: shots,
        library: library,
        episodeId: 'missing-episode',
        parentDirectory: output,
      ),
      throwsA(
        isA<EpisodeAssetPackageException>().having(
          (error) => error.code,
          'code',
          'source_missing',
        ),
      ),
    );
  });

  test('empty episode exports an empty package with valid manifest', () async {
    final result = await const EpisodeAssetPackageExporter().export(
      shots: shots,
      library: library,
      episodeId: episodeId,
      parentDirectory: output,
      directoryName: 'empty',
    );
    expect(result.clipCount, 0);
    expect(result.missingAssets, isEmpty);
    expect(result.files, contains('manifest.json'));
    expect(File(p.join(result.directory.path, 'subtitles/episode.srt')).existsSync(), isTrue);
    final manifest =
        jsonDecode(
              await File(
                p.join(result.directory.path, 'manifest.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(manifest['clip_count'], 0);
    expect(
      (manifest['files'] as List).map((entry) => (entry as Map)['path']).toSet(),
      {'episode.json', 'storyboard.json', 'subtitles/episode.srt'},
    );
    expect(result.directory.path, isNot(contains('null')));
  });
}
