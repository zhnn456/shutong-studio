// 职责: 本地 SQLite 画布操作协议：mutationId 幂等、字段级 CAS、编辑租约、删除保护、
// 大批量分批保存、journal 持久化与重启恢复、重放去重与过期写拒绝。
// 关联文件:
//   lib/shared/models/canvas_operation.dart
//   lib/shared/services/canvas_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/canvas_edit_history.dart
import 'dart:convert';

import 'package:drift/drift.dart';

import '../database/novel_content_database.dart';
import '../models/canvas_operation.dart';

const int defaultCanvasOperationBatchSize = 50;
const String _leaseSettingsKey = 'editLease';

class CanvasOperationProtocol {
  CanvasOperationProtocol(this.db);

  final NovelContentDatabase db;

  // ---- 编辑租约 ----

  Future<Map<String, dynamic>> _readSettings(String canvasId) async {
    final row =
        await (db.select(db.canvases)
              ..where((t) => t.id.equals(canvasId)))
            .getSingleOrNull();
    if (row == null) {
      throw const CanvasOperationException('source_missing', '画布不存在');
    }
    return Map<String, dynamic>.from(row.settings ?? const {});
  }

  Future<void> _writeSettings(
    String canvasId,
    Map<String, dynamic> settings,
  ) async {
    await (db.update(db.canvases)..where((t) => t.id.equals(canvasId))).write(
      CanvasesCompanion(
        settings: Value(settings),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<CanvasEditLease?> activeLease(
    String canvasId, {
    DateTime? now,
  }) async {
    final settings = await _readSettings(canvasId);
    final lease = CanvasEditLease.tryParse(
      canvasId,
      settings[_leaseSettingsKey],
    );
    if (lease == null) return null;
    return lease.isActiveAt(now ?? DateTime.now()) ? lease : null;
  }

  Future<CanvasEditLease> acquireLease(
    String canvasId,
    String ownerId, {
    Duration ttl = const Duration(minutes: 2),
    DateTime? now,
  }) async {
    final currentTime = now ?? DateTime.now();
    final settings = await _readSettings(canvasId);
    final existing = CanvasEditLease.tryParse(
      canvasId,
      settings[_leaseSettingsKey],
    );
    if (existing != null &&
        existing.isActiveAt(currentTime) &&
        existing.ownerId != ownerId) {
      throw CanvasOperationException(
        'lease_conflict',
        '画布正由 ${existing.ownerId} 编辑，租约至 ${existing.expiresAt.toIso8601String()}',
      );
    }
    final lease = CanvasEditLease(
      canvasId: canvasId,
      ownerId: ownerId,
      expiresAt: currentTime.add(ttl),
    );
    settings[_leaseSettingsKey] = lease.toJson();
    await _writeSettings(canvasId, settings);
    return lease;
  }

  Future<CanvasEditLease> renewLease(
    String canvasId,
    String ownerId, {
    Duration ttl = const Duration(minutes: 2),
    DateTime? now,
  }) => acquireLease(canvasId, ownerId, ttl: ttl, now: now);

  Future<void> releaseLease(String canvasId, String ownerId) async {
    final settings = await _readSettings(canvasId);
    final existing = CanvasEditLease.tryParse(
      canvasId,
      settings[_leaseSettingsKey],
    );
    if (existing == null || existing.ownerId != ownerId) return;
    settings.remove(_leaseSettingsKey);
    await _writeSettings(canvasId, settings);
  }

  Future<void> _assertLease(String canvasId, String actorId) async {
    final lease = await activeLease(canvasId);
    if (lease != null && lease.ownerId != actorId) {
      throw CanvasOperationException(
        'lease_conflict',
        '画布租约属于 ${lease.ownerId}，${actorId.isEmpty ? '未知写入方' : actorId} 无法写入',
      );
    }
  }

  // ---- 保存与幂等 ----

  Future<bool> isMutationApplied(String canvasId, String mutationId) async {
    final row =
        await (db.select(db.canvasOperationJournals)
              ..where(
                (t) =>
                    t.canvasId.equals(canvasId) &
                    t.mutationId.equals(mutationId),
              ))
            .getSingleOrNull();
    return row?.status == 'applied';
  }

  /// 保存操作：超过 [maxOpsPerBatch] 自动按顺序拆批，每批独立 journal 与幂等键。
  Future<List<CanvasBatchApplyResult>> save(
    CanvasOperationBatch batch, {
    int maxOpsPerBatch = defaultCanvasOperationBatchSize,
  }) async {
    if (maxOpsPerBatch <= 0) {
      throw ArgumentError.value(maxOpsPerBatch, 'maxOpsPerBatch');
    }
    if (batch.operations.isEmpty) {
      return [
        CanvasBatchApplyResult(
          mutationId: batch.mutationId,
          applied: true,
          duplicate: false,
        ),
      ];
    }
    final chunks = <List<CanvasFieldOperation>>[];
    for (var i = 0; i < batch.operations.length; i += maxOpsPerBatch) {
      chunks.add(
        batch.operations.sublist(
          i,
          (i + maxOpsPerBatch).clamp(0, batch.operations.length),
        ),
      );
    }
    final results = <CanvasBatchApplyResult>[];
    for (var i = 0; i < chunks.length; i++) {
      final mutationId = chunks.length == 1
          ? batch.mutationId
          : '${batch.mutationId}#${i + 1}';
      results.add(
        await _applyChunk(
          CanvasOperationBatch(
            canvasId: batch.canvasId,
            mutationId: mutationId,
            actorId: batch.actorId,
            baseVersion: batch.baseVersion,
            operations: chunks[i],
          ),
        ),
      );
    }
    return results;
  }

  Future<CanvasBatchApplyResult> _applyChunk(
    CanvasOperationBatch batch,
  ) async {
    await _assertLease(batch.canvasId, batch.actorId);
    final existing =
        await (db.select(db.canvasOperationJournals)
              ..where(
                (t) =>
                    t.canvasId.equals(batch.canvasId) &
                    t.mutationId.equals(batch.mutationId),
              ))
            .getSingleOrNull();
    if (existing != null) {
      if (existing.status == 'applied') {
        return CanvasBatchApplyResult(
          mutationId: batch.mutationId,
          applied: true,
          duplicate: true,
        );
      }
      if (existing.status == 'pending') {
        // 崩溃后重新提交同一 mutationId：按 journal 恢复并去重。
        await _replayJournalRow(existing);
        return CanvasBatchApplyResult(
          mutationId: batch.mutationId,
          applied: true,
          duplicate: true,
        );
      }
      throw CanvasOperationException(
        'mutation_conflict',
        'mutationId ${batch.mutationId} 之前执行失败，请使用新的 mutationId 重试',
      );
    }
    final now = DateTime.now();
    final id = '${batch.canvasId}::${batch.mutationId}';
    await db.into(db.canvasOperationJournals).insert(
      CanvasOperationJournalsCompanion.insert(
        id: id,
        canvasId: batch.canvasId,
        mutationId: batch.mutationId,
        actorId: Value(batch.actorId),
        baseVersion: Value(batch.baseVersion ?? 0),
        payload: Value(jsonEncode(batch.toJson())),
        status: const Value('pending'),
        createdAt: Value(now),
      ),
    );
    try {
      await db.transaction(() async {
        await _applyOperations(batch, recovery: false);
      });
      await (db.update(db.canvasOperationJournals)
            ..where((t) => t.id.equals(id)))
          .write(
            CanvasOperationJournalsCompanion(
              status: const Value('applied'),
              appliedAt: Value(DateTime.now()),
            ),
          );
      return CanvasBatchApplyResult(
        mutationId: batch.mutationId,
        applied: true,
        duplicate: false,
      );
    } on CanvasOperationException {
      await (db.update(db.canvasOperationJournals)
            ..where((t) => t.id.equals(id)))
          .write(
            CanvasOperationJournalsCompanion(
              status: const Value('failed'),
              appliedAt: Value(DateTime.now()),
            ),
          );
      rethrow;
    } catch (error) {
      await (db.update(db.canvasOperationJournals)
            ..where((t) => t.id.equals(id)))
          .write(
            CanvasOperationJournalsCompanion(
              status: const Value('failed'),
              appliedAt: Value(DateTime.now()),
            ),
          );
      throw CanvasOperationException('write_failed', '$error');
    }
  }

  Future<void> _applyOperations(
    CanvasOperationBatch batch, {
    required bool recovery,
  }) async {
    final versionChecked = <String>{};
    for (final op in batch.operations) {
      final row = await db.canvasDao.getNodeById(op.entityId);
      if (row == null) {
        if (recovery && op.isDelete) {
          final raw =
              await (db.select(db.canvasNodes)
                    ..where((t) => t.id.equals(op.entityId)))
                  .getSingleOrNull();
          if (raw != null && raw.deletedAt != notDeletedSentinel) continue;
        }
        throw CanvasOperationException(
          'source_missing',
          '节点 ${op.entityId} 不存在或已删除',
        );
      }
      if (!recovery &&
          versionChecked.add(op.entityId) &&
          batch.baseVersion != null &&
          batch.baseVersion! > 0 &&
          row.updatedAt.microsecondsSinceEpoch > batch.baseVersion!) {
        throw CanvasOperationException(
          'stale_write',
          '节点 ${op.entityId} 已被更新，请刷新后重试',
        );
      }
      final current = _readField(row, op.field);
      if (recovery && CanvasFieldOperation.sameValue(current, op.after)) {
        continue;
      }
      if (!CanvasFieldOperation.sameValue(current, op.before)) {
        throw CanvasOperationException(
          'stale_write',
          '字段 ${op.field} 已被其他操作修改，请刷新后重试',
        );
      }
      if (op.isDelete) {
        await _applyDelete(row, op);
      } else {
        await _applyField(row, op);
      }
    }
  }

  Object? _readField(CanvasNode node, String field) {
    return switch (field) {
      'x' => node.x,
      'y' => node.y,
      'width' => node.width,
      'height' => node.height,
      'title' => node.title,
      'content' => node.content,
      'style' => node.style,
      'metadata' => node.metadata,
      'locked' => node.metadata?['locked'] == true,
      '__delete__' => false,
      _ => throw CanvasOperationException('unknown_field', '不支持的字段 $field'),
    };
  }

  Future<void> _applyField(
    CanvasNode node,
    CanvasFieldOperation op,
  ) async {
    final companion = switch (op.field) {
      'x' => CanvasNodesCompanion(x: Value(_asDouble(op.after) ?? 0)),
      'y' => CanvasNodesCompanion(y: Value(_asDouble(op.after) ?? 0)),
      'width' => CanvasNodesCompanion(
        width: Value(_asDoubleOrNull(op.after)),
      ),
      'height' => CanvasNodesCompanion(
        height: Value(_asDoubleOrNull(op.after)),
      ),
      'title' => CanvasNodesCompanion(
        title: Value(op.after?.toString() ?? ''),
      ),
      'content' => CanvasNodesCompanion(
        content: Value(op.after?.toString() ?? ''),
      ),
      'style' => CanvasNodesCompanion(
        style: Value(_asMapOrNull(op.after)),
      ),
      'metadata' => CanvasNodesCompanion(
        metadata: Value(_asMapOrNull(op.after)),
      ),
      'locked' => CanvasNodesCompanion(
        metadata: Value({
          ...?node.metadata,
          'locked': op.after == true,
        }),
      ),
      _ => throw CanvasOperationException(
        'unknown_field',
        '不支持的字段 ${op.field}',
      ),
    };
    await db.canvasDao.updateActiveNodeFields(node.id, companion);
  }

  Future<void> _applyDelete(CanvasNode node, CanvasFieldOperation op) async {
    final locked = node.metadata?['locked'] == true;
    final edgeCount =
        await (db.select(db.canvasEdges)
              ..where(
                (t) =>
                    (t.sourceNodeId.equals(node.id) |
                        t.targetNodeId.equals(node.id)) &
                    t.canvasId.equals(node.canvasId),
              ))
            .get()
            .then((rows) => rows.length);
    if (!op.forceDelete && (locked || edgeCount > 0)) {
      throw CanvasOperationException(
        'delete_protected',
        locked
            ? '节点已锁定，需确认后才能删除'
            : '节点仍有 $edgeCount 条连线，需确认后才能删除',
      );
    }
    await db.canvasDao.softDeleteNode(node.id);
  }

  double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  double? _asDoubleOrNull(Object? value) => value == null ? null : _asDouble(value);

  Map<String, dynamic>? _asMapOrNull(Object? value) {
    if (value == null) return null;
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is String) {
      final decoded = jsonDecode(value);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    throw const CanvasOperationException('invalid_payload', '字段值不是对象');
  }

  // ---- journal 恢复 ----

  /// 重启/启动时恢复未完成 journal：已写字段按 after 幂等跳过，未写字段按 before 校验后重放。
  Future<int> recoverPending() async {
    final pending =
        await (db.select(db.canvasOperationJournals)
              ..where((t) => t.status.equals('pending'))
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .get();
    var recovered = 0;
    for (final row in pending) {
      try {
        await _replayJournalRow(row);
        recovered++;
      } on CanvasOperationException {
        await (db.update(db.canvasOperationJournals)
              ..where((t) => t.id.equals(row.id)))
            .write(
              CanvasOperationJournalsCompanion(
                status: const Value('failed'),
                appliedAt: Value(DateTime.now()),
              ),
            );
      }
    }
    return recovered;
  }

  Future<void> _replayJournalRow(dynamic row) async {
    final batch = CanvasOperationBatch.fromJson(
      Map<String, dynamic>.from(jsonDecode(row.payload as String) as Map),
    );
    await db.transaction(() async {
      await _applyOperations(batch, recovery: true);
    });
    await (db.update(db.canvasOperationJournals)
          ..where((t) => t.id.equals(row.id as String)))
        .write(
          CanvasOperationJournalsCompanion(
            status: const Value('applied'),
            appliedAt: Value(DateTime.now()),
          ),
        );
  }
}
