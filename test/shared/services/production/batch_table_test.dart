// 职责: 验证批量创作表入队：快照冻结、只生成未完成项、失败重试与撤销，以及行状态回读。
// 关联文件:
//   lib/shared/services/production/batch_table_service.dart
//   lib/shared/models/production/batch_table.dart
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/generation/task.dart';
import 'package:reveric/shared/models/production/batch_table.dart';
import 'package:reveric/shared/models/production/image_request.dart';
import 'package:reveric/shared/services/production/batch_table_service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';

void main() {
  late NovelContentDatabase db;
  late app.AppDatabase main;
  late ProductionCanvasService canvas;
  late BatchTableService table;
  late String episodeId;
  late String canvasId;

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
    table = BatchTableService(canvas);
    canvasId = (await canvas.ensureCanvas(episodeId)).id;
  });

  tearDown(() async {
    await db.close();
    await main.close();
  });

  test('enqueue freezes prompt and references, skips finished rows and can be undone', () async {
    final created = await table.create(
      canvasId,
      title: '批量表',
      data: const BatchTableData(
        columns: [
          BatchTableColumn(id: 'prompt', label: '提示词'),
          BatchTableColumn(
            id: 'image',
            label: '参考图',
            kind: 'image',
            defaultAssetIds: ['ref-default'],
          ),
        ],
        rows: [
          BatchTableRow(id: 'r1', title: '镜头 1', prompt: '雨夜街道'),
          BatchTableRow(
            id: 'r2',
            title: '镜头 2',
            prompt: '清晨码头',
            refs: {
              'image': ['ref-row'],
            },
          ),
          BatchTableRow(
            id: 'r3',
            title: '已完成',
            prompt: '旧镜头',
            status: BatchTableRowStatus.done,
          ),
        ],
      ),
    );
    expect(created.type, canvasNodeTypeBatchTable);

    final submitted = <String, ({String prompt, String title, List<String> refs})>{};
    final result = await table.enqueue(
      created.id,
      submit: (child) async {
        final clip = (await canvas.shots.getShot(child.clipId!))!;
        final inputs = await canvas.draftInputs(child.id);
        submitted[child.id] = (
          prompt: clip.prompt,
          title: clip.title,
          refs: [for (final input in inputs) input.refId],
        );
      },
    );
    expect(result.queuedNodeIds.length, 2);
    expect(result.failedRowIds, isEmpty);
    expect(result.skippedRowIds, ['r3']);
    expect(submitted.keys.toSet(), result.queuedNodeIds.toSet());
    final byRow = {
      for (final row in table.read((await canvas.requireNode(created.id))).rows)
        row.id: row,
    };
    final firstChildId = byRow['r1']!.nodeId!;
    final secondChildId = byRow['r2']!.nodeId!;
    expect(submitted[firstChildId]!.prompt, '雨夜街道');
    expect(submitted[firstChildId]!.title, '镜头 1');
    expect(submitted[firstChildId]!.refs, ['ref-default']);
    expect(submitted[secondChildId]!.prompt, '清晨码头');
    expect(submitted[secondChildId]!.refs, ['ref-row']);
    expect(byRow['r1']!.status, BatchTableRowStatus.queued);
    expect(byRow['r2']!.status, BatchTableRowStatus.queued);
    expect(byRow['r3']!.nodeId, isNull);
    expect(byRow['r1']!.snapshot?['prompt'], '雨夜街道');
    expect(byRow['r2']!.snapshot?['reference_asset_ids'], ['ref-row']);

    // 子节点排在表格右侧，不叠在表格节点上。
    final firstChild = (await canvas.requireNode(firstChildId));
    final secondChild = (await canvas.requireNode(secondChildId));
    expect(firstChild.x, greaterThan(created.x));
    expect(secondChild.x, greaterThan(firstChild.x));

    // 入队后改表不污染已入队任务与快照。
    final current = table.read(await canvas.requireNode(created.id));
    await table.update(
      created.id,
      current.copyWith(
        globalPrompt: '全局风格',
        rows: [
          for (final row in current.rows)
            row.id == 'r1' ? row.copyWith(prompt: '改过的提示词') : row,
        ],
      ),
    );
    expect(
      (await canvas.shots.getShot(firstChild.clipId!))!.prompt,
      '雨夜街道',
    );
    final afterEdit = table.read(await canvas.requireNode(created.id));
    expect(afterEdit.rows.first.snapshot?['prompt'], '雨夜街道');
    expect(afterEdit.rows.first.snapshot?['global_prompt'], '');

    // 只生成未完成项：已排队/已完成的行全部跳过。
    var submitCalls = 0;
    final again = await table.enqueue(
      created.id,
      submit: (_) async => submitCalls++,
    );
    expect(again.queuedNodeIds, isEmpty);
    expect(again.skippedRowIds.toSet(), {'r1', 'r2', 'r3'});
    expect(submitCalls, 0);

    // 撤销最近一次入队：恢复行状态并软删除本次新建的子节点。
    final removed = await table.undoLastEnqueue(created.id);
    expect(removed, 2);
    Future<DateTime?> deletedAtOf(String id) async => (await (db.select(
      db.canvasNodes,
    )..where((t) => t.id.equals(id))).getSingleOrNull())?.deletedAt;
    expect(await deletedAtOf(firstChildId), isNot(notDeletedSentinel));
    expect(await deletedAtOf(secondChildId), isNot(notDeletedSentinel));
    final restored = table.read(await canvas.requireNode(created.id));
    expect(restored.undo, isNull);
    expect(restored.rows.map((row) => row.status).toList(), [
      BatchTableRowStatus.pending,
      BatchTableRowStatus.pending,
      BatchTableRowStatus.done,
    ]);
  });

  test('empty prompt and submit failure mark rows failed and retry reuses child node', () async {
    final created = await table.create(
      canvasId,
      data: const BatchTableData(
        rows: [
          BatchTableRow(id: 'r1', prompt: ''),
          BatchTableRow(id: 'r2', title: '失败行', prompt: '会失败'),
        ],
      ),
    );
    final result = await table.enqueue(
      created.id,
      submit: (child) async {
        throw StateError('boom');
      },
    );
    expect(result.queuedNodeIds.length, 1);
    expect(result.failedRowIds.toSet(), {'r1', 'r2'});
    final failed = table.read(await canvas.requireNode(created.id));
    expect(failed.rows[0].status, BatchTableRowStatus.failed);
    expect(failed.rows[0].error, 'empty_prompt');
    expect(failed.rows[0].nodeId, isNull);
    expect(failed.rows[1].status, BatchTableRowStatus.failed);
    expect(failed.rows[1].error, contains('boom'));
    final childId = failed.rows[1].nodeId!;
    final firstEnqueuedAt = failed.rows[1].snapshot?['enqueued_at'];

    await Future<void>.delayed(const Duration(milliseconds: 2));
    final retried = await table.enqueue(
      created.id,
      rowIds: ['r2'],
      submit: (_) async {},
    );
    expect(retried.queuedNodeIds, [childId]);
    expect(retried.skippedRowIds, isEmpty);
    final after = table.read(await canvas.requireNode(created.id));
    expect(after.rows[0].status, BatchTableRowStatus.failed);
    expect(after.rows[1].status, BatchTableRowStatus.queued);
    expect(after.rows[1].nodeId, childId);
    expect(after.rows[1].error, isNull);
    expect(after.rows[1].snapshot?['enqueued_at'], isNot(firstEnqueuedAt));
    final activeChildren = (await canvas.db.canvasDao.getNodesByCanvas(canvasId))
        .where((node) => node.type == canvasNodeTypeImage)
        .toList();
    expect(activeChildren.length, 1);
  });

  test('syncRowStatuses marks rows done from adopted results and failed from tasks', () async {
    final created = await table.create(
      canvasId,
      data: const BatchTableData(
        rows: [
          BatchTableRow(id: 'r1', title: '完成行', prompt: '镜头一'),
          BatchTableRow(id: 'r2', title: '失败行', prompt: '镜头二'),
        ],
      ),
    );
    await table.enqueue(created.id, submit: (_) async {});
    final queued = table.read(await canvas.requireNode(created.id));
    final doneChildId = queued.rows[0].nodeId!;
    final failedChildId = queued.rows[1].nodeId!;
    final doneChild = await canvas.requireNode(doneChildId);
    final failedChild = await canvas.requireNode(failedChildId);

    await (db.update(db.productionClips)
          ..where((t) => t.id.equals(doneChild.clipId!)))
        .write(
          const ProductionClipsCompanion(adoptedAssetId: Value('asset-done')),
        );
    await main
        .into(main.generationTasks)
        .insert(
          app.GenerationTasksCompanion.insert(
            id: 'task-failed',
            novelId: 'work',
            sourceType: 'production_clip',
            sourceId: failedChild.clipId!,
            providerId: 'p',
            providerType: 'openai',
            modelId: 'm',
            kind: GenerationKind.image,
            status: GenerationTaskStatus.failed,
            errorCode: const Value('upstream_failed'),
            errorMessage: const Value('模型拒绝请求'),
            requestJson: ImageGenerationRequest(
              ProductionImageRequest(
                providerId: 'p',
                modelId: 'm',
                originalPrompt: '镜头二',
                prompt: '镜头二',
                ratio: '1:1',
                resolution: '1K',
                size: null,
              ),
            ),
          ),
        );

    await table.syncRowStatuses(created.id);
    final synced = table.read(await canvas.requireNode(created.id));
    expect(synced.rows[0].status, BatchTableRowStatus.done);
    expect(synced.rows[0].snapshot?['adopted_asset_id'], 'asset-done');
    expect(synced.rows[1].status, BatchTableRowStatus.failed);
    expect(synced.rows[1].error, '模型拒绝请求');
    expect(synced.rows[1].nodeId, failedChildId);
  });
}
