// 职责: 编排批量创作表节点的行入队、提示词/参考快照冻结、只生成未完成项与撤销。
// 关联文件:
//   lib/shared/models/production/batch_table.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/batch_table_node.dart
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';

import '../../database/novel_content_database.dart';
import '../../localization/locale_keys.dart';
import '../../models/generation/task.dart' show GenerationTaskStatus;
import '../../models/production/batch_table.dart';
import '../../models/video/request.dart';
import '../storyboard/service.dart';
import 'canvas_history.dart';
import 'canvas_service.dart';

class BatchEnqueueResult {
  const BatchEnqueueResult({
    required this.queuedNodeIds,
    required this.failedRowIds,
    required this.skippedRowIds,
  });

  final List<String> queuedNodeIds;
  final List<String> failedRowIds;
  final List<String> skippedRowIds;

  bool get isEmpty => queuedNodeIds.isEmpty && failedRowIds.isEmpty;
}

class BatchTableService {
  const BatchTableService(this.service);

  final ProductionCanvasService service;

  BatchTableData read(CanvasNode node) =>
      BatchTableData.fromJson(node.metadata?[batchTableMetadataKey]);

  Future<CanvasNode> create(
    String canvasId, {
    required BatchTableData data,
    String title = '',
    CanvasHistory? history,
  }) => service.addBatchTable(
    canvasId,
    data: data,
    title: title,
    history: history,
  );

  Future<CanvasNode> update(
    String nodeId,
    BatchTableData data, {
    CanvasHistory? history,
  }) async {
    final node = await service.requireNode(nodeId);
    if (node.type != canvasNodeTypeBatchTable) {
      throw const StoryboardException('invalid_config');
    }
    return service.updateNodeMetadata(
      nodeId,
      (metadata) => {...?metadata, batchTableMetadataKey: data.toJson()},
      history: history,
    );
  }

  /// 解析画布上连入批量表的图片节点/素材节点资产作为参考图列默认输入。
  Future<List<String>> upstreamReferenceAssetIds(
    ProductionCanvasService service,
    CanvasNode node,
  ) async {
    final content = await service.content(node.canvasId);
    final byId = {for (final item in content.nodes) item.id: item};
    final assets = <String>[];
    for (final edge in content.edges) {
      if (edge.targetNodeId != node.id) continue;
      final source = byId[edge.sourceNodeId];
      if (source == null) continue;
      final media = source.mediaAssetId;
      if (media != null && media.isNotEmpty) {
        assets.add(media);
        continue;
      }
      if (source.clipId != null) {
        final clip = await service.shots.getShot(source.clipId!);
        final adopted = clip?.adoptedAssetId;
        if (adopted != null && adopted.isNotEmpty) assets.add(adopted);
      }
    }
    return assets;
  }

  /// 回读子节点采用结果与生成任务状态并同步行状态：已采用结果标记 done，任务失败标记 failed。
  Future<CanvasNode> syncRowStatuses(String nodeId, {CanvasHistory? history}) async {
    final node = await service.requireNode(nodeId);
    final data = read(node);
    var changed = false;
    final rows = <BatchTableRow>[];
    for (final row in data.rows) {
      if (row.status == BatchTableRowStatus.queued && row.nodeId != null) {
        final child = await service.db.canvasDao.getNodeById(row.nodeId!);
        final clipId = child?.clipId;
        final clip = clipId == null
            ? null
            : await service.shots.getShot(clipId);
        if (clip?.adoptedAssetId != null &&
            clip!.adoptedAssetId!.isNotEmpty) {
          rows.add(
            row.copyWith(
              status: BatchTableRowStatus.done,
              clearError: true,
              snapshot: {
                ...?row.snapshot,
                'adopted_asset_id': clip.adoptedAssetId,
              },
            ),
          );
          changed = true;
          continue;
        }
        if (clipId != null) {
          final ignored = {
            for (final id in (row.snapshot?['ignored_task_ids'] as List? ??
                const []))
              '$id',
          };
          final tasks = await service.library.database.generationTaskDao
              .watchSource(
                novelId: service.novelId,
                sourceType: 'production_clip',
                sourceId: clipId,
              )
              .first;
          final latest = tasks
              .where((task) => !ignored.contains(task.id))
              .firstOrNull;
          if (latest != null &&
              const {
                GenerationTaskStatus.failed,
                GenerationTaskStatus.cancelled,
                GenerationTaskStatus.expired,
              }.contains(latest.status)) {
            rows.add(
              row.copyWith(
                status: BatchTableRowStatus.failed,
                error:
                    latest.errorMessage ??
                    latest.errorCode ??
                    latest.status.name,
              ),
            );
            changed = true;
            continue;
          }
        }
      }
      rows.add(row);
    }
    if (!changed) return node;
    return update(nodeId, data.copyWith(rows: rows), history: history);
  }

  /// 只为未完成行创建/复用子图片节点、冻结入队快照并交给 [submit] 提交。
  Future<BatchEnqueueResult> enqueue(
    String nodeId, {
    required Future<void> Function(CanvasNode node) submit,
    List<String>? rowIds,
    CanvasHistory? history,
  }) async {
    final node = await service.requireNode(nodeId);
    if (node.type != canvasNodeTypeBatchTable) {
      throw const StoryboardException('invalid_config');
    }
    final data = read(node);
    final upstream = await upstreamReferenceAssetIds(service, node);
    final selected = <BatchTableRow>[];
    final skipped = <String>[];
    for (final row in data.rows) {
      if (rowIds != null && !rowIds.contains(row.id)) continue;
      if (row.isComplete) {
        skipped.add(row.id);
      } else {
        selected.add(row);
      }
    }
    if (selected.isEmpty) {
      return BatchEnqueueResult(
        queuedNodeIds: const [],
        failedRowIds: const [],
        skippedRowIds: skipped,
      );
    }
    final createdNodes = <String>[];
    final queued = <(BatchTableRow, CanvasNode)>[];
    final failed = <BatchTableRow>[];
    final nextRows = <BatchTableRow>[];
    final now = DateTime.now();
    final createdPosition = <String, ({double x, double y})>{};
    final gridOriginX = node.x + (node.width ?? 320) + 160;
    var gridIndex = 0;

    for (final row in data.rows) {
      if (!selected.any((item) => item.id == row.id)) {
        nextRows.add(row);
        continue;
      }
      final prompt = data.effectivePrompt(row);
      if (prompt.isEmpty) {
        failed.add(row.copyWith(status: BatchTableRowStatus.failed, error: 'empty_prompt'));
        nextRows.add(row.copyWith(status: BatchTableRowStatus.failed, error: 'empty_prompt'));
        continue;
      }
      final referenceIds = data.referenceAssetIds(row, upstream);
      CanvasNode? child;
      if (row.nodeId != null) {
        final existing = await service.db.canvasDao.getNodeById(row.nodeId!);
        if (existing != null && existing.type == canvasNodeTypeImage) {
          child = existing;
        }
      }
      if (child == null) {
        child = await service.addImage(node.canvasId);
        createdPosition[child.id] = (
          x: gridOriginX + (gridIndex % 4) * 360,
          y: node.y + (gridIndex ~/ 4) * 300,
        );
        gridIndex++;
      }
      if (!createdNodes.contains(child.id)) createdNodes.add(child.id);
      final clipId = child.clipId!;
      final clip = (await service.shots.getShot(clipId))!;
      final overrides = row.overrides;
      final providerId = overrides['providerId'] as String? ?? clip.providerId;
      final modelId = overrides['modelId'] as String? ?? clip.modelId;
      final values = {
        ...service.shots.snapshot(clip),
        'title': row.title.trim().isEmpty
            ? tr(
                LocaleKeys.productionBatchDefaultRowTitle,
                namedArgs: {'index': '${data.rows.indexOf(row) + 1}'},
              )
            : row.title.trim(),
        'prompt': prompt,
        'provider_id': providerId,
        'model_id': modelId,
        'ratio': overrides['ratio'] as String? ?? clip.ratio,
        'resolution': overrides['resolution'] as String? ?? clip.resolution,
        'duration_ms': overrides['durationMs'] as int? ?? clip.durationMs,
      };
      await service.shots.apply(clipId, values);
      final inputs = [
        for (final assetId in referenceIds)
          ProductionInput.asset(assetId, VideoInputRole.reference_image),
      ];
      await service.shots.restoreInputs(
        clipId,
        inputs.map((input) => input.toJson()).toList(),
      );
      final previousTasks = await service.library.database.generationTaskDao
          .watchSource(
            novelId: service.novelId,
            sourceType: 'production_clip',
            sourceId: clipId,
          )
          .first;
      final snapshot = <String, dynamic>{
        'prompt': prompt,
        'row_prompt': row.prompt,
        'global_prompt': data.globalPrompt,
        'reference_asset_ids': referenceIds,
        'overrides': overrides,
        'title': values['title'],
        'enqueued_at': now.toIso8601String(),
        // 重试时忽略入队前已存在的任务，避免旧失败任务把新排队行立刻标回失败。
        'ignored_task_ids': [for (final task in previousTasks) task.id],
      };
      final updated = row.copyWith(
        status: BatchTableRowStatus.queued,
        nodeId: child.id,
        snapshot: snapshot,
        clearError: true,
      );
      nextRows.add(updated);
      queued.add((updated, child));
      await service.updateNodeMetadata(
        child.id,
        (metadata) => {
          ...?metadata,
          'batchTableRow': {'table_node_id': nodeId, 'row_id': row.id},
        },
      );
    }

    if (createdPosition.isNotEmpty) {
      await service.moveNodes(node.canvasId, createdPosition);
    }

    final previousById = {for (final row in data.rows) row.id: row.toJson()};
    await update(
      nodeId,
      data.copyWith(
        rows: nextRows,
        enqueuedAt: now,
        undo: {
          'row_ids': [for (final item in queued) item.$1.id],
          'previous_rows': {
            for (final id in queued.map((item) => item.$1.id)) id: previousById[id],
          },
          'created_nodes': createdNodes,
        },
      ),
      history: history,
    );

    final results = await Future.wait([
      for (final (row, child) in queued)
        () async {
          try {
            await submit(child);
            return (row.id, null as Object?);
          } catch (error) {
            return (row.id, error as Object?);
          }
        }(),
    ]);
    final failedAfterSubmit = <String>[];
    final finalRows = [...nextRows];
    for (final (id, error) in results) {
      if (error == null) continue;
      failedAfterSubmit.add(id);
      final index = finalRows.indexWhere((item) => item.id == id);
      if (index >= 0) {
        finalRows[index] = finalRows[index].copyWith(
          status: BatchTableRowStatus.failed,
          error: '$error',
        );
      }
    }
    if (failedAfterSubmit.isNotEmpty) {
      final latest = read(await service.requireNode(nodeId));
      await update(
        nodeId,
        latest.copyWith(rows: finalRows),
      );
    }
    return BatchEnqueueResult(
      queuedNodeIds: [for (final item in queued) item.$2.id],
      failedRowIds: [...failed.map((row) => row.id), ...failedAfterSubmit],
      skippedRowIds: skipped,
    );
  }

  /// 撤销最近一次入队：恢复行状态/快照并软删除本次新建的子节点。
  Future<int> undoLastEnqueue(
    String nodeId, {
    CanvasHistory? history,
  }) async {
    final node = await service.requireNode(nodeId);
    final data = read(node);
    final undo = data.undo;
    if (undo == null) return 0;
    final previousRows = (undo['previous_rows'] as Map? ?? const {})
        .map((key, value) => MapEntry('$key', value));
    final rows = [
      for (final row in data.rows)
        if (previousRows.containsKey(row.id))
          BatchTableRow.fromJson(
            Map<String, dynamic>.from(previousRows[row.id] as Map),
          )
        else
          row,
    ];
    await update(
      nodeId,
      data.copyWith(rows: rows, clearUndo: true),
      history: history,
    );
    var removed = 0;
    for (final raw in (undo['created_nodes'] as List? ?? const [])) {
      final id = '$raw';
      final child = await service.db.canvasDao.getNodeById(id);
      if (child == null || child.deletedAt != notDeletedSentinel) continue;
      await service.removeNode(id, history: history);
      removed++;
    }
    return removed;
  }
}

/// 供 UI 展示的 JSON 预览，不参与持久化格式。
String batchTableDebugJson(BatchTableData data) => jsonEncode(data.toJson());
