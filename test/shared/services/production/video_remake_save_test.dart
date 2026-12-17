// 职责: 验证视频复刻/二创草稿保存链路：只写提示词、时长与元数据，不覆盖用户已填内容且不发请求。
// 关联文件:
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/shared/models/production/video_remake.dart
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/production/video_remake.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/video_tool_orchestrator.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase main;
  late ProductionCanvasService canvas;
  late String episodeId;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    main = app.AppDatabase.forTest(NativeDatabase.memory());
    episodeId = (await ScreenplayService(db).createInitialStructure()).episodeId;
    canvas = ProductionCanvasService(
      StoryboardService(db, contentKind: contentKindScreenplay),
      MediaLibraryService(
        main,
        MediaService(FfmpegRunner()),
        Directory.systemTemp,
      ),
      'work',
    );
    await canvas.ensureCanvas(episodeId);
  });

  tearDown(() async {
    await db.close();
    await main.close();
  });

  test('saves remake draft without request and protects existing prompt', () async {
    final orchestrator = VideoToolOrchestrator();
    final source = await canvas.shots.createVideo(
      episodeId,
      values: const {'title': '复刻源', 'prompt': ''},
    );
    final node = await canvas.ensureShotNode(source.id);
    final draft = buildVideoRemakeDraft(
      preset: VideoRemakePreset.remake,
      sourceVideoAssetId: 'video-1',
      references: const [],
      model: const VideoRemakeModelOption(
        providerId: 'p',
        modelId: 'm',
        supportsReferenceVideo: true,
        ratios: {'16:9'},
        resolutions: {'1080p'},
        maxReferenceImages: 2,
      ),
      sourceDurationMs: 8000,
    );
    expect(draft.canSubmit, isTrue);

    final saved = await orchestrator.saveVideoRemakeDraft(
      canvas,
      node.id,
      draft,
    );
    final clip = (await canvas.shots.getShot(source.id))!;
    expect(clip.prompt, draft.prompt);
    expect(clip.durationMs, 8000);
    expect(clip.ratio, '16:9');
    expect((saved.metadata?['videoRemake'] as Map)['preset'], 'remake');
    expect(
      await main.generationTaskDao.watchSource(
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: source.id,
      ).first,
      isEmpty,
    );

    await expectLater(
      orchestrator.saveVideoRemakeDraft(canvas, node.id, draft),
      throwsA(isA<StoryboardException>()),
    );
    expect(
      (await canvas.shots.getShot(source.id))!.prompt,
      draft.prompt,
    );

    final replaced = buildVideoRemakeDraft(
      preset: VideoRemakePreset.styleTransfer,
      sourceVideoAssetId: 'video-2',
      references: const [],
      model: const VideoRemakeModelOption(
        providerId: 'p',
        modelId: 'm',
        supportsReferenceVideo: true,
        ratios: {'16:9'},
        resolutions: {'1080p'},
        maxReferenceImages: 2,
      ),
      sourceDurationMs: 5000,
    );
    await orchestrator.saveVideoRemakeDraft(
      canvas,
      node.id,
      replaced,
      overwritePrompt: true,
    );
    final updated = (await canvas.shots.getShot(source.id))!;
    expect(updated.prompt, replaced.prompt);
    expect(updated.durationMs, 5000);
  });
}
