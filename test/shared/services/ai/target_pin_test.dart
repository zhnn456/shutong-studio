// 职责: 验证发送时固定的 ToolTargetPin 在切页面后仍驱动工具解析到原集/原段，并拒绝不匹配的显式目标。
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/agent_target_pin.dart';
import 'package:reveric/shared/models/canvas_operation.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/services/ai/tool_error_normalize.dart';
import 'package:reveric/shared/services/canvas_operation_protocol.dart';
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
  test(
    'pinned target keeps tools on original episode and rejects mismatched episode/segment',
    () async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final main = app.AppDatabase.forTest(NativeDatabase.memory());
      final root = Directory.systemTemp.createTempSync('target-pin-');
      addTearDown(() async {
        await db.close();
        await main.close();
        root.deleteSync(recursive: true);
      });

      final screenplay = ScreenplayService(db);
      final initial = await screenplay.createInitialStructure();
      final episodeA = initial.episodeId;
      final episodeB = await screenplay.createEpisode(
        seasonId: initial.seasonId,
        title: '第二集',
      );
      final sceneB = await screenplay.createScene(
        screenplayId: (await db.screenplayDao.getRoot())!.id,
        episodeId: episodeB,
        title: 'B 场',
      );
      final shots = StoryboardService(db, contentKind: contentKindScreenplay);
      final clipB = await shots.createVideo(
        episodeB,
        values: {
          'title': 'B 段',
          'prompt': '雨夜街道',
          'duration_ms': 4000,
          'ratio': '9:16',
          'resolution': '720p',
          'scene_id': sceneB,
          'sort_order': 1,
        },
      );
      final canvas = ProductionCanvasService(
        shots,
        MediaLibraryService(main, MediaService(FfmpegRunner()), root),
        'work',
      );
      final content = NovelContentService(
        db,
        novelActionsService: NovelActionsService(main),
      );
      final overlay = WorkingOverlayService(
        db,
        content,
        novelActionsService: NovelActionsService(main),
      );
      // 模拟 UI 仍停留在旧集 episodeA，但发送时固定目标是 episodeB/clipB。
      final tools = AiToolManager(
        content,
        workingOverlayService: overlay,
        contentKind: 'screenplay',
        sessionId: 's1',
        workId: 'work',
        currentEpisodeId: episodeA,
        productionStyleServiceBuilder: () async => canvas,
      )..registerAllTools();
      final context = ToolExecutionContext(
        sessionId: 's1',
        pinnedTarget: ToolTargetPin(
          workId: 'work',
          episodeId: episodeB,
          segmentId: clipB.id,
        ),
      );

      final synced = await tools.executeTool(
        name: storyboardCanvasToolName,
        input: const {'action': 'sync'},
        context: context,
      );
      expect(synced['ok'], isTrue, reason: '$synced');
      expect(synced['episode_id'], episodeB);
      final syncedCanvasId = (synced['canvas_id'] as String?) ?? '';
      expect(syncedCanvasId, isNotEmpty);
      final nodes = await db.select(db.canvasNodes).get();
      expect(
        nodes.any((node) => node.metadata?['storyboardClipId'] == clipB.id),
        isTrue,
      );
      final clipANodes = nodes.where(
        (node) => node.metadata?['storyboardClipId'] == episodeA,
      );
      expect(clipANodes, isEmpty);

      final episodeMismatch = await tools.executeTool(
        name: 'Create',
        input: {
          'path': '/episodes/$episodeA/clips',
          'fields': {'title': '错误集'},
        },
        context: context,
      );
      expect(episodeMismatch['ok'], isFalse);
      expect(episodeMismatch['error_code'], ToolErrorCode.conflict.name);

      final segmentMismatch = await tools.executeTool(
        name: 'Write',
        input: {
          'path': 'production/clips/${clipB.id}',
          'prompt': '改到别的段',
        },
        context: ToolExecutionContext(
          sessionId: 's1',
          pinnedTarget: ToolTargetPin(
            workId: 'work',
            episodeId: episodeB,
            segmentId: 'clip-other',
          ),
        ),
      );
      expect(segmentMismatch['ok'], isFalse);
      expect(segmentMismatch['error_code'], ToolErrorCode.conflict.name);

      // Agent turn 租约：整轮持有期间他人无法抢写，finally 释放后可再次获取。
      final canvasRow = await canvas.ensureCanvas(episodeB);
      final protocol = CanvasOperationProtocol(db);
      final turnLease = await tools.acquireTurnCanvasLease(episodeId: episodeB);
      expect(turnLease, canvasRow.id);
      expect((await protocol.activeLease(canvasRow.id))?.ownerId, 'ai:s1');
      await expectLater(
        protocol.acquireLease(canvasRow.id, 'ai:other'),
        throwsA(
          isA<CanvasOperationException>().having(
            (error) => error.code,
            'code',
            'lease_conflict',
          ),
        ),
      );
      await tools.releaseTurnCanvasLease(turnLease!);
      expect(await protocol.activeLease(canvasRow.id), isNull);
      await protocol.acquireLease(canvasRow.id, 'ai:other');
      await protocol.releaseLease(canvasRow.id, 'ai:other');
    },
  );
}
