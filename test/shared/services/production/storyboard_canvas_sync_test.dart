// 职责: 验证短剧分镜与生产画布双向链路：幂等投影、过期检测、采用/回退/重生成后续段、
// 脚本节点交给短剧自动制作、画布统计与 AI 工具入口。
// 关联文件:
//   lib/shared/services/production/storyboard_canvas_sync.dart
//   lib/shared/services/ai/tools_storyboard.dart
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/video/request.dart' show VideoInputRole;
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/novel_actions.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/storyboard_canvas_sync.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/working_overlay.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase main;
  late ScreenplayService screenplay;
  late StoryboardService shots;
  late ProductionCanvasService canvas;
  late Directory root;
  late String episodeId;
  late String sceneId;

  const sync = StoryboardCanvasSyncService();

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    main = app.AppDatabase.forTest(NativeDatabase.memory());
    root = Directory.systemTemp.createTempSync('storyboard-sync-');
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
      MediaLibraryService(main, MediaService(FfmpegRunner()), root),
      'work',
    );
  });

  tearDown(() async {
    await db.close();
    await main.close();
    root.deleteSync(recursive: true);
  });

  Future<void> addAsset(String id, String type) async {
    final relative = 'file_workspaces/work/$id.${type == 'video' ? 'mp4' : 'png'}';
    final file = File('${root.path}/$relative');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(const [1, 2, 3, 4, 5, 6, 7, 8]);
    await main.assetDao.insertAsset(
      app.AssetsCompanion.insert(
        id: id,
        type: type,
        name: Value(id),
        path: Value(relative),
        content: Value(
          type == 'video'
              ? const VideoAssetContent(mimeType: 'video/mp4')
              : const ImageAssetContent(mimeType: 'image/png'),
        ),
        novelId: const Value('work'),
        purpose: 'production_generated',
      ),
    );
  }

  Future<ProductionClipRow> addClip(
    String title,
    String prompt,
    int order,
  ) => shots.createVideo(
    episodeId,
    values: {
      'title': title,
      'prompt': prompt,
      'duration_ms': 4000,
      'ratio': '9:16',
      'resolution': '720p',
      'scene_id': sceneId,
      'sort_order': order,
    },
  );

  Future<CanvasNode?> roleNode(String clipId, String role) async {
    final entry = await shots.ensureCanvas(episodeId);
    final content = await canvas.content(entry.id);
    return content.nodes
        .where(
          (node) =>
              node.metadata?['storyboardClipId'] == clipId &&
              node.metadata?['storyboardRole'] == role,
        )
        .firstOrNull;
  }

  test('sync projects clips idempotently and detects stale clips without touching others', () async {
    final clip1 = await addClip('镜头 1', '雨夜街道', 1);
    final clip2 = await addClip('镜头 2', '清晨码头', 2);

    final first = await sync.syncEpisode(
      service: canvas,
      shots: shots,
      episodeId: episodeId,
    );
    expect(first.segmentNodeIds.keys.toSet(), {clip1.id, clip2.id});
    expect(first.createdNodeIds.length, 2);
    expect(first.staleClipIds, isEmpty);
    final table1 = (await roleNode(clip1.id, 'shot_table'))!;
    final table2 = (await roleNode(clip2.id, 'shot_table'))!;
    expect(table1.content, contains('雨夜街道'));
    expect(table2.content, contains('清晨码头'));
    final nodeCount = (await canvas.content(first.canvasId)).nodes.length;
    final projection = await canvas.content(first.canvasId);
    for (final clip in [clip1, clip2]) {
      final segmentNodeId = first.segmentNodeIds[clip.id]!;
      final tableNode = (await roleNode(clip.id, 'shot_table'))!;
      expect(
        projection.edges.any(
          (edge) =>
              edge.targetNodeId == segmentNodeId &&
              edge.sourceNodeId == tableNode.id &&
              edge.id.contains(':shot_table:'),
        ),
        isTrue,
        reason: '镜头表应连到片段节点 ${clip.id}',
      );
    }
    final sequenceEdges = projection.edges
        .where((edge) => edge.id.contains(':sequence:'))
        .toList();
    expect(sequenceEdges, hasLength(1));
    expect(sequenceEdges.single.sourceNodeId, first.segmentNodeIds[clip1.id]);
    expect(sequenceEdges.single.targetNodeId, first.segmentNodeIds[clip2.id]);
    final edgeCount = projection.edges.length;

    final second = await sync.syncEpisode(
      service: canvas,
      shots: shots,
      episodeId: episodeId,
    );
    expect(second.createdNodeIds, isEmpty);
    expect(second.segmentNodeIds, first.segmentNodeIds);
    expect(second.staleClipIds, isEmpty);
    expect((await canvas.content(first.canvasId)).nodes.length, nodeCount);
    expect((await canvas.content(first.canvasId)).edges.length, edgeCount);

    await Future<void>.delayed(const Duration(milliseconds: 2));
    final current2 = (await shots.getShot(clip2.id))!;
    await shots.apply(clip2.id, {
      ...shots.snapshot(current2),
      'prompt': '清晨码头的雾',
    });
    expect(
      await sync.staleClipIds(
        service: canvas,
        shots: shots,
        episodeId: episodeId,
      ),
      [clip2.id],
    );

    final third = await sync.syncEpisode(
      service: canvas,
      shots: shots,
      episodeId: episodeId,
    );
    expect(third.createdNodeIds, isEmpty);
    expect(third.staleClipIds, [clip2.id]);
    expect(third.segmentNodeIds, first.segmentNodeIds);
    expect(
      await sync.staleClipIds(
        service: canvas,
        shots: shots,
        episodeId: episodeId,
      ),
      isEmpty,
    );
    expect((await roleNode(clip1.id, 'shot_table'))!.content, contains('雨夜街道'));
    expect((await roleNode(clip2.id, 'shot_table'))!.content, contains('清晨码头的雾'));
  });

  test('adopt writes version stack and revert restores previous result', () async {
    await addAsset('vid-a', 'video');
    await addAsset('vid-b', 'video');
    await addAsset('img-tail', 'image');
    final clip1 = await addClip('镜头 1', '雨夜街道', 1);
    final clip2 = await addClip('镜头 2', '清晨码头', 2);
    final synced = await sync.syncEpisode(
      service: canvas,
      shots: shots,
      episodeId: episodeId,
    );
    final node1 = (await canvas.requireNode(synced.segmentNodeIds[clip1.id]!));

    final adoptedA = await sync.adoptResultToStoryboard(
      service: canvas,
      shots: shots,
      node: node1,
      assetId: 'vid-a',
    );
    expect(adoptedA.clipId, clip1.id);
    expect(adoptedA.assetId, 'vid-a');
    expect(adoptedA.previousAssetId, isNull);
    expect(adoptedA.historyCount, 1);
    expect((await shots.getShot(clip1.id))!.adoptedAssetId, 'vid-a');

    // 同一资产重复采用不追加历史。
    final repeated = await sync.adoptResultToStoryboard(
      service: canvas,
      shots: shots,
      node: await canvas.requireNode(node1.id),
      assetId: 'vid-a',
    );
    expect(repeated.historyCount, 1);

    final adoptedB = await sync.adoptResultToStoryboard(
      service: canvas,
      shots: shots,
      node: await canvas.requireNode(node1.id),
      assetId: 'vid-b',
      regenerateFollowing: true,
    );
    expect(adoptedB.previousAssetId, 'vid-a');
    expect(adoptedB.historyCount, 2);
    expect(adoptedB.regeneratedNextClipId, clip2.id);
    final nextClip = (await shots.getShot(clip2.id))!;
    expect(
      nextClip.inputs.any(
        (input) =>
            input.role == VideoInputRole.first_frame && input.refId == 'vid-b',
      ),
      isTrue,
    );
    // 其他段不被改动。
    expect(nextClip.adoptedAssetId, isNull);

    final reverted = await sync.revertAdoption(
      service: canvas,
      shots: shots,
      nodeId: node1.id,
    );
    expect(reverted, isNotNull);
    expect(reverted!.assetId, 'vid-a');
    expect(reverted.historyCount, 1);
    expect((await shots.getShot(clip1.id))!.adoptedAssetId, 'vid-a');

    final revertedAll = await sync.revertAdoption(
      service: canvas,
      shots: shots,
      nodeId: node1.id,
    );
    expect(revertedAll!.assetId, '');
    expect(revertedAll.historyCount, 0);
    expect((await shots.getShot(clip1.id))!.adoptedAssetId, isNull);

    expect(
      await sync.revertAdoption(
        service: canvas,
        shots: shots,
        nodeId: node1.id,
      ),
      isNull,
    );
  });

  test('script handoff creates missing clips once and stats reflect canvas output', () async {
    await addAsset('vid-a', 'video');
    final entry = await shots.ensureCanvas(episodeId);
    final script = await canvas.addText(
      entry.id,
      title: '脚本',
      content: '第一镜 推门而入\n\n第二镜 回头',
    );
    final first = await sync.sendScriptNodeToStoryboard(
      service: canvas,
      shots: shots,
      nodeId: script.id,
      episodeId: episodeId,
    );
    expect(first.clipIds.length, 2);
    expect(first.createdClipIds.length, 2);
    expect(first.syncResult.createdNodeIds.length, 2);
    final clips = await shots.episodeClips(episodeId);
    expect(clips.map((clip) => clip.prompt).toSet(), {'第一镜 推门而入', '第二镜 回头'});
    final segmentNodeIds = first.syncResult.segmentNodeIds;

    final second = await sync.sendScriptNodeToStoryboard(
      service: canvas,
      shots: shots,
      nodeId: script.id,
      episodeId: episodeId,
    );
    expect(second.createdClipIds, isEmpty);
    expect(second.clipIds, first.clipIds);
    expect((await shots.episodeClips(episodeId)).length, 2);
    expect(second.syncResult.createdNodeIds, isEmpty);
    expect(second.syncResult.segmentNodeIds, segmentNodeIds);

    final node = await canvas.requireNode(segmentNodeIds.values.first);
    await sync.adoptResultToStoryboard(
      service: canvas,
      shots: shots,
      node: node,
      assetId: 'vid-a',
    );
    final stats = await sync.episodeStats(
      service: canvas,
      shots: shots,
      episodeId: episodeId,
    );
    expect(stats.totalClips, 2);
    expect(stats.clipsWithResult, 1);
    expect(stats.canvasGeneratedClips, 1);
    expect(stats.versionCount, 1);
    expect(stats.adoptionCount, 1);
    expect(stats.staleClips, 0);
  });

  test('StoryboardCanvas tool runs sync, stats and handoff with receipts', () async {
    final content = NovelContentService(
      db,
      novelActionsService: NovelActionsService(main),
    );
    final overlay = WorkingOverlayService(
      db,
      content,
      novelActionsService: NovelActionsService(main),
    );
    final tools = AiToolManager(
      content,
      workingOverlayService: overlay,
      contentKind: 'screenplay',
      sessionId: 'test',
      workId: 'work',
      productionStyleServiceBuilder: () async => canvas,
    )..registerAllTools();

    await addClip('镜头 1', '雨夜街道', 1);
    final synced = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {'action': 'sync', 'episode_id': episodeId},
    );
    expect(synced['ok'], isTrue, reason: '$synced');
    expect(synced['type'], 'storyboard_sync');
    expect((synced['created_node_ids'] as List).length, 1);
    expect(synced['receipt'], isA<Map>());

    final again = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {'action': 'sync', 'episode_id': episodeId},
    );
    expect((again['created_node_ids'] as List), isEmpty);

    final stats = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {'action': 'stats', 'episode_id': episodeId},
    );
    expect(stats['ok'], isTrue, reason: '$stats');
    expect((stats['stats'] as Map)['total_clips'], 1);

    final stale = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {'action': 'stale', 'episode_id': episodeId},
    );
    expect(stale['ok'], isTrue);
    expect(stale['stale_clip_ids'], isEmpty);

    final entry = await shots.ensureCanvas(episodeId);
    final script = await canvas.addText(
      entry.id,
      title: '脚本',
      content: '唯一镜头',
    );
    final handoff = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {
        'action': 'handoff',
        'node_id': script.id,
        'episode_id': episodeId,
      },
    );
    expect(handoff['ok'], isTrue, reason: '$handoff');
    expect((handoff['created_clip_ids'] as List).length, 1);

    final missing = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {'action': 'sync'},
    );
    expect(missing['ok'], isFalse);
    expect(missing['error_code'], 'invalid_argument');

    final unknown = await tools.executeTool(
      name: storyboardCanvasToolName,
      input: {'action': 'nope', 'episode_id': episodeId},
    );
    expect(unknown['ok'], isFalse);
    expect(unknown['error_code'], 'invalid_argument');
  });
}
