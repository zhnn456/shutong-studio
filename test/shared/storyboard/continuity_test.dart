// 职责: 验证连续性出口注入、删除/重排过期失效、对白审稿定位、导演预演预设与正片范围校验。
// 关联文件:
//   lib/shared/services/storyboard/continuity_service.dart
//   lib/shared/models/production/continuity.dart
//   lib/shared/services/production/generate_orchestrator.dart
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/production/continuity.dart';
import 'package:reveric/shared/models/production/input.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/services/novel_actions.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/generate_orchestrator.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/continuity_service.dart';
import 'package:reveric/shared/services/storyboard/edit_orchestrator.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/working_overlay.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase main;
  late ScreenplayService screenplay;
  late StoryboardService shots;
  late ProductionCanvasService canvas;
  late ContinuityService continuity;
  late WorkingOverlayService overlay;
  late String episodeId;
  late String sceneId;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    main = app.AppDatabase.forTest(NativeDatabase.memory());
    screenplay = ScreenplayService(db);
    final initial = await screenplay.createInitialStructure();
    episodeId = initial.episodeId;
    sceneId = await screenplay.createScene(
      screenplayId: (await db.screenplayDao.getRoot())!.id,
      episodeId: episodeId,
      title: '夜雨',
    );
    shots = StoryboardService(db, contentKind: contentKindScreenplay);
    canvas = ProductionCanvasService(
      shots,
      MediaLibraryService(main, MediaService(FfmpegRunner()), Directory.systemTemp),
      'work',
    );
    continuity = ContinuityService(shots);
    final content = NovelContentService(
      db,
      novelActionsService: NovelActionsService(main),
    );
    overlay = WorkingOverlayService(
      db,
      content,
      novelActionsService: NovelActionsService(main),
    );
  });

  tearDown(() async {
    await db.close();
    await main.close();
  });

  Future<ProductionClipRow> addClip(
    String title,
    String prompt,
    int order, {
    String? scene,
  }) => shots.createVideo(
    episodeId,
    values: {
      'title': title,
      'prompt': prompt,
      'duration_ms': 4000,
      'ratio': '9:16',
      'resolution': '720p',
      'scene_id': scene ?? sceneId,
      'sort_order': order,
    },
  );

  test('continuity out injects into next clip prompt and re-stales only on change', () async {
    final clip1 = await addClip('镜头 1', '雨夜街道', 1);
    final clip2 = await addClip('镜头 2', '门口近景', 2);
    const out = ContinuityOut(
      visual: '门缝里透出暖光',
      action: '主角推门',
      dialogue: '“我回来了”',
    );
    await continuity.saveOut(clip1.id, out);
    expect(await continuity.readOut(clip1.id), out);
    expect(ContinuityOut.tryParse((await shots.getShot(clip1.id))!.continuityOut), out);
    final next = (await shots.getShot(clip2.id))!;
    expect(next.continuityStale, isTrue);
    expect(
      await shots.continuitySuffixFor(next),
      '【承接上段】画面结尾：门缝里透出暖光；动作结尾：主角推门；台词收尾：“我回来了”',
    );
    expect(await continuity.effectivePrompt(clip2.id), contains('【承接上段】'));

    await shots.setContinuityStale(clip2.id, false);
    await continuity.saveOut(clip1.id, out);
    expect((await shots.getShot(clip2.id))!.continuityStale, isFalse);
    await continuity.saveOut(
      clip1.id,
      out.copyWith(visual: '灯光熄灭'),
    );
    expect((await shots.getShot(clip2.id))!.continuityStale, isTrue);
    expect(await shots.continuitySuffixFor(next), contains('灯光熄灭'));

    await continuity.saveOut(clip1.id, null);
    expect(await shots.continuitySuffixFor(next), '');
    expect(await continuity.effectivePrompt(clip2.id), '门口近景');
  });

  test('generate preview includes the previous continuity suffix', () async {
    await main
        .into(main.aiProviders)
        .insert(
          app.AiProvidersCompanion.insert(
            id: 'video',
            name: 'Video',
            type: 'doubao',
            enabled: const Value(true),
            apiKey: const Value('test'),
            videoModels: const Value(['doubao-seedance-2-0-260128']),
          ),
        );
    final clip1 = await addClip('镜头 1', '雨夜街道', 1);
    final clip2 = await addClip('镜头 2', 'Body', 2);
    await shots.apply(clip2.id, {
      ...shots.snapshot(clip2),
      'prompt': 'Body',
      'provider_id': 'video',
      'model_id': 'doubao-seedance-2-0-260128',
      'duration_ms': 5000,
    });
    await continuity.saveOut(
      clip1.id,
      const ContinuityOut(visual: '雨夜路灯', action: '回头'),
    );
    final node = await canvas.ensureShotNode(clip2.id);
    final preview = await ProductionGenerateOrchestrator().preview(
      canvas,
      node.id,
    );
    expect(preview.request.prompt, contains('Body'));
    expect(preview.request.prompt, contains('【承接上段】画面结尾：雨夜路灯；动作结尾：回头'));
    expect(preview.request.originalPrompt, contains('Body'));
  });

  test('delete and reorder mark downstream clips stale', () async {
    final clipA = await addClip('镜头 A', 'A', 1);
    final clipB = await addClip('镜头 B', 'B', 2);
    final clipC = await addClip('镜头 C', 'C', 3);
    await continuity.saveOut(clipA.id, const ContinuityOut(visual: '尾帧'));
    await shots.setContinuityStale(clipB.id, false);
    await shots.setContinuityStale(clipC.id, false);

    await shots.softDelete(clipB.id);
    final afterDelete = await shots.sceneShots(sceneId);
    expect(afterDelete.map((c) => c.id).toList(), [clipA.id, clipC.id]);
    expect((await shots.getShot(clipC.id))!.continuityStale, isTrue);

    final scene2 = await screenplay.createScene(
      screenplayId: (await db.screenplayDao.getRoot())!.id,
      episodeId: episodeId,
      title: '另一场',
    );
    final first = await addClip('一', 'P1', 1, scene: scene2);
    final second = await addClip('二', 'P2', 2, scene: scene2);
    await shots.setContinuityStale(first.id, false);
    await shots.setContinuityStale(second.id, false);
    await StoryboardEditOrchestrator().reorder(
      service: shots,
      overlay: overlay,
      ordered: [second, first],
    );
    expect((await shots.getShot(second.id))!.continuityStale, isFalse);
    expect((await shots.getShot(first.id))!.continuityStale, isTrue);
    final reordered = await shots.sceneShots(scene2);
    expect(reordered.map((c) => c.id).toList(), [second.id, first.id]);
  });

  test('dialogue review compares script elements with shot prompts and locates clips', () async {
    await db
        .into(db.characterProfiles)
        .insert(
          CharacterProfilesCompanion.insert(id: 'c1', name: '李默'),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-1',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 1,
            type: 'character',
            characterId: const Value('c1'),
          ),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-2',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 2,
            type: 'dialogue',
            textContent: const Value('你来了'),
          ),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-3',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 3,
            type: 'character',
            characterId: const Value('c1'),
          ),
        );
    await db
        .into(db.screenplaySceneElements)
        .insert(
          ScreenplaySceneElementsCompanion.insert(
            id: 'el-4',
            sceneId: sceneId,
            episodeId: episodeId,
            sortOrder: 4,
            type: 'dialogue',
            textContent: const Value('动手吧'),
          ),
        );
    final source = await continuity.scriptSourceForEpisode(episodeId);
    expect(source, '李默：你来了\n李默：动手吧\n');

    final clip1 = await addClip('镜头 1', '雨夜推门', 1);
    final clip2 = await addClip('镜头 2', '王五：你来了\n李默：多出来的台词', 2);
    final review = await continuity.reviewEpisode(episodeId, source);
    expect(review.expectedCount, 2);
    expect(review.actualCount, 2);
    expect(review.ok, isFalse);
    expect(
      review.issues.map((issue) => issue.kind).toSet(),
      containsAll([
        DialogueIssueKind.missing,
        DialogueIssueKind.extra,
        DialogueIssueKind.characterMismatch,
      ]),
    );
    final extra = review.issues.firstWhere(
      (issue) => issue.kind == DialogueIssueKind.extra,
    );
    expect(extra.segmentId, clip2.id);
    expect(extra.segmentIndex, 1);
    expect(extra.character, '李默');
    expect(extra.actual, '多出来的台词');
    final missing = review.issues.firstWhere(
      (issue) => issue.kind == DialogueIssueKind.missing,
    );
    expect(missing.character, '李默');
    expect(missing.expected, '动手吧');
    expect(review.toJson()['issues'], isA<List>());
    final mismatch = review.issues.firstWhere(
      (issue) => issue.kind == DialogueIssueKind.characterMismatch,
    );
    expect(mismatch.character, '李默');
    expect(mismatch.expected, '李默');
    expect(mismatch.actual, '王五');
    expect(mismatch.segmentId, clip2.id);
    expect(clip1.prompt, '雨夜推门');
  });

  test('director presets build rehearsal plans without writing to the database', () async {
    final clip1 = await addClip('镜头 1', '雨夜街道', 1);
    final clip2 = await addClip('镜头 2', '门口近景', 2);
    await continuity.saveOut(
      clip1.id,
      const ContinuityOut(visual: '门缝透光'),
    );
    final withTail = await addClip('镜头 3', '跨过门槛', 3);
    await (db.update(db.productionClips)
          ..where((t) => t.id.equals(clip1.id)))
        .write(
          const ProductionClipsCompanion(
            adoptedAssetId: Value('tail-asset'),
          ),
        );

    final bind = await continuity.rehearsalPlan(
      clip2.id,
      DirectorPreset.bindPrevious,
    );
    expect(bind.continuityFromClipId, clip1.id);
    expect(bind.prompt, '门口近景\n\n【承接上段】画面结尾：门缝透光');
    expect(bind.firstFrameAssetId, isNull);
    expect(bind.inputs, isEmpty);

    final tail = await continuity.rehearsalPlan(
      clip2.id,
      DirectorPreset.tailFrameMatch,
    );
    expect(tail.firstFrameAssetId, 'tail-asset');
    expect(tail.inputs.length, 1);

    final single = await continuity.rehearsalPlan(
      clip2.id,
      DirectorPreset.singleSegmentRehearsal,
    );
    expect(single.continuityFromClipId, isNull);
    expect(single.prompt, '门口近景');
    expect(single.firstFrameAssetId, isNull);

    // 试跑计划不写库。
    final before = (await shots.getShot(clip2.id))!;
    expect(before.prompt, '门口近景');
    expect(before.inputs, isEmpty);
    expect(before.continuityStale, isTrue);
    expect(withTail.prompt, '跨过门槛');

    // 已有首帧输入时不重复追加。
    await shots.restoreInputs(clip2.id, [
      ProductionInput.asset(
        'existing-frame',
        VideoInputRole.first_frame,
      ).toJson(),
    ]);
    final noDup = await continuity.rehearsalPlan(
      clip2.id,
      DirectorPreset.tailFrameMatch,
    );
    expect(noDup.firstFrameAssetId, isNull);
    expect(noDup.inputs.length, 1);
  });

  test('clip range is persisted and validated', () async {
    final clip = await addClip('镜头', '提示词', 1);
    await shots.apply(clip.id, {
      ...shots.snapshot(clip),
      'clip_in_ms': 500,
      'clip_out_ms': 3500,
    });
    final saved = (await shots.getShot(clip.id))!;
    expect(saved.clipInMs, 500);
    expect(saved.clipOutMs, 3500);
    expect(shots.snapshot(saved)['clip_in_ms'], 500);
    expect(shots.snapshot(saved)['clip_out_ms'], 3500);

    await expectLater(
      shots.apply(clip.id, {
        ...shots.snapshot(saved),
        'clip_in_ms': 3000,
        'clip_out_ms': 2000,
      }),
      throwsA(
        isA<StoryboardException>().having(
          (error) => error.field,
          'field',
          'clip_range',
        ),
      ),
    );
    await expectLater(
      shots.apply(clip.id, {
        ...shots.snapshot(saved),
        'duration_ms': 3000,
        'clip_out_ms': 3500,
      }),
      throwsA(
        isA<StoryboardException>().having(
          (error) => error.field,
          'field',
          'clip_range',
        ),
      ),
    );
  });
}
