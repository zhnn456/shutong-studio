// 职责: 验证自动拆镜草稿回填分镜表（幂等/可撤销）、媒体版本资产占用保护与回收站恢复。
// 关联文件:
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/canvas_trash_service.dart
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/canvas_trash_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/video_tool_orchestrator.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase main;
  late ProductionCanvasService canvas;
  late String episodeId;
  late String canvasId;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    main = app.AppDatabase.forTest(NativeDatabase.memory());
    final initial = await ScreenplayService(db).createInitialStructure();
    episodeId = initial.episodeId;
    canvas = ProductionCanvasService(
      StoryboardService(db, contentKind: contentKindScreenplay),
      MediaLibraryService(
        main,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      ),
      'work',
    );
    canvasId = (await canvas.ensureCanvas(episodeId)).id;
  });

  tearDown(() async {
    await db.close();
    await main.close();
  });

  test('auto-shot drafts backfill storyboard idempotently and can be undone', () async {
    final source = await canvas.shots.createVideo(
      episodeId,
      values: const {'title': '源视频', 'prompt': 'p'},
    );
    final node = await canvas.ensureShotNode(source.id);
    await canvas.updateNodeMetadata(
      node.id,
      (metadata) => {
        ...?metadata,
        'autoShots': {
          'drafts': [
            {
              'index': 1,
              'startMs': 0,
              'endMs': 2500,
              'videoAssetId': 'va1',
              'keyframeAssetId': 'ka1',
              'title': '镜头 A',
            },
            {
              'index': 2,
              'startMs': 2500,
              'endMs': 5000,
              'videoAssetId': 'va2',
              'keyframeAssetId': 'ka2',
              'title': '镜头 B',
            },
          ],
        },
      },
    );
    final orchestrator = VideoToolOrchestrator();
    final first = await orchestrator.backfillAutoShots(canvas, node.id);
    expect(first.createdClipIds.length, 2);
    expect(first.skippedTitles, isEmpty);
    final rows =
        await (db.select(db.productionClips)..where(
              (t) =>
                  t.episodeId.equals(episodeId) &
                  t.deletedAt.equals(notDeletedSentinel),
            ))
            .get();
    final created = rows.where((row) => first.createdClipIds.contains(row.id));
    expect(created.map((row) => row.title).toSet(), {'镜头 A', '镜头 B'});
    expect(
      created.firstWhere((row) => row.title == '镜头 A').durationMs,
      2500,
    );
    expect(
      created.firstWhere((row) => row.title == '镜头 B').adoptedAssetId,
      'va2',
    );

    final second = await orchestrator.backfillAutoShots(canvas, node.id);
    expect(second.createdClipIds, isEmpty);
    expect(second.skippedTitles.length, 2);

    final removed = await orchestrator.undoAutoShotBackfill(canvas, node.id);
    expect(removed, 2);
    final afterUndo =
        await (db.select(db.productionClips)
              ..where((t) => t.id.isIn(first.createdClipIds)))
            .get();
    expect(
      afterUndo.every((row) => row.deletedAt != notDeletedSentinel),
      isTrue,
    );
  });

  test('version asset ids are protected until the last referencing node is deleted', () async {
    final a = await canvas.addText(canvasId, title: 'A', content: 'a');
    final b = await canvas.addText(canvasId, title: 'B', content: 'b');
    await canvas.updateNodeMetadata(
      a.id,
      (_) => {
        'mediaVersions': [
          {
            'id': 'v1',
            'assetId': 'shared-asset',
            'number': 1,
            'createdAt': '2026-01-01T00:00:00.000Z',
            'source': 'generate',
          },
          {
            'id': 'v2',
            'assetId': 'only-a',
            'number': 2,
            'createdAt': '2026-01-02T00:00:00.000Z',
            'source': 'generate',
          },
        ],
      },
    );
    await canvas.updateNodeMetadata(
      b.id,
      (_) => {
        'mediaVersions': [
          {
            'id': 'v1',
            'assetId': 'shared-asset',
            'number': 1,
            'createdAt': '2026-01-03T00:00:00.000Z',
            'source': 'generate',
          },
        ],
      },
    );
    final referenced = await canvas.referencedAssetIds(canvasId: canvasId);
    expect(referenced, containsAll(['shared-asset', 'only-a']));

    await canvas.groups.remove(a);
    expect(
      await canvas.isAssetReferenced('only-a', canvasId: canvasId),
      isFalse,
    );
    expect(
      await canvas.isAssetReferenced('shared-asset', canvasId: canvasId),
      isTrue,
    );

    await canvas.groups.remove(b);
    expect(
      await canvas.isAssetReferenced('shared-asset', canvasId: canvasId),
      isFalse,
    );
  });

  test('trash lists and restores soft-deleted nodes and validates edges', () async {
    final node = await canvas.addText(canvasId, title: '回收', content: 'x');
    await canvas.groups.remove(node);
    final trash = CanvasTrashService(db);
    final trashed = await trash.trashedNodes(canvasId);
    expect(trashed.map((row) => row.id), contains(node.id));
    final restored = await trash.restoreNode(node.id);
    expect(restored.deletedAt, notDeletedSentinel);
    expect(await trash.trashedNodes(canvasId), isEmpty);
    expect(await trash.danglingEdges(canvasId), isEmpty);
  });

  test('restoring a soft-deleted node rebuilds its edges from snapshot', () async {
    final a = await canvas.addText(canvasId, title: 'A', content: 'a');
    final b = await canvas.addText(canvasId, title: 'B', content: 'b');
    final now = DateTime.now();
    await db.canvasDao.insertEdge(
      CanvasEdge(
        id: 'edge-ab',
        canvasId: canvasId,
        sourceNodeId: a.id,
        targetNodeId: b.id,
        type: canvasEdgeTypeAssociation,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.canvasDao.softDeleteNode(a.id);
    expect(
      await db.canvasDao.getEdgesByCanvas(canvasId),
      isEmpty,
      reason: '软删节点时端点边暂时移除',
    );

    final trash = CanvasTrashService(db);
    final restored = await trash.restoreNode(a.id);
    expect(restored.deletedAt, notDeletedSentinel);
    expect(restored.metadata?.containsKey('trashEdges') ?? false, isFalse);
    final edges = await db.canvasDao.getEdgesByCanvas(canvasId);
    expect(edges.map((edge) => edge.id), contains('edge-ab'));
    expect(edges.single.sourceNodeId, a.id);
    expect(edges.single.targetNodeId, b.id);
    expect(await trash.danglingEdges(canvasId), isEmpty);
  });

  test('edge snapshot survives restoring endpoints out of order', () async {
    final a = await canvas.addText(canvasId, title: 'A', content: 'a');
    final b = await canvas.addText(canvasId, title: 'B', content: 'b');
    final now = DateTime.now();
    await db.canvasDao.insertEdge(
      CanvasEdge(
        id: 'edge-ab',
        canvasId: canvasId,
        sourceNodeId: a.id,
        targetNodeId: b.id,
        type: canvasEdgeTypeAssociation,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.canvasDao.softDeleteNode(a.id);
    await db.canvasDao.softDeleteNode(b.id);

    final trash = CanvasTrashService(db);
    await trash.restoreNode(a.id);
    expect(await db.canvasDao.getEdgesByCanvas(canvasId), isEmpty);
    expect(
      (await db.canvasDao.getNodeById(a.id))?.metadata?.containsKey('trashEdges'),
      isTrue,
      reason: '另一端未恢复时保留边快照',
    );

    await trash.restoreNode(b.id);
    final edges = await db.canvasDao.getEdgesByCanvas(canvasId);
    expect(edges.map((edge) => edge.id), contains('edge-ab'));
    expect(edges.single.sourceNodeId, a.id);
    expect(edges.single.targetNodeId, b.id);
    expect(
      (await db.canvasDao.getNodeById(a.id))?.metadata?.containsKey('trashEdges') ?? false,
      isFalse,
    );
    expect(
      (await db.canvasDao.getNodeById(b.id))?.metadata?.containsKey('trashEdges') ?? false,
      isFalse,
    );
    expect(await trash.danglingEdges(canvasId), isEmpty);
  });

  test('restoring a soft-deleted canvas rebuilds its edges from snapshot', () async {
    final a = await canvas.addText(canvasId, title: 'A', content: 'a');
    final b = await canvas.addText(canvasId, title: 'B', content: 'b');
    final now = DateTime.now();
    await db.canvasDao.insertEdge(
      CanvasEdge(
        id: 'edge-canvas-ab',
        canvasId: canvasId,
        sourceNodeId: a.id,
        targetNodeId: b.id,
        type: canvasEdgeTypeAssociation,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.canvasDao.softDeleteCanvas(canvasId);
    expect(await db.canvasDao.getEdgesByCanvas(canvasId), isEmpty);

    final trash = CanvasTrashService(db);
    final restored = await trash.restoreCanvas(canvasId);
    expect(restored.deletedAt, notDeletedSentinel);
    final edges = await db.canvasDao.getEdgesByCanvas(canvasId);
    expect(edges.map((edge) => edge.id), contains('edge-canvas-ab'));
    expect(await trash.danglingEdges(canvasId), isEmpty);
  });
}
