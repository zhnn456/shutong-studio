// 职责: 画布回收站 — 列出软删除的画布与节点，恢复节点/画布并校验连线（清理悬空边），
//       只做软删除恢复，不提供新的硬删除入口。
// 关联文件:
//   lib/shared/models/production/canvas_workspace.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/canvas_workspace_extras.dart
// 遵循的 Rules:
//   .agents/rules/data-deletion.md
//   .agents/rules/db-transactions.md
//   .agents/rules/service-naming.md
import 'package:drift/drift.dart';

import '../../database/novel_content_database.dart';
import '../../models/production/canvas_workspace.dart';
import '../storyboard/service.dart' show StoryboardException;

class CanvasTrashService {
  CanvasTrashService(this._db);

  final NovelContentDatabase _db;

  /// 已软删除的画布（用户画布与制作画布都包含），最近删除在前。
  Future<List<CanvasEntry>> trashedCanvases() async {
    final rows =
        await (_db.select(_db.canvases)
              ..where((t) => t.deletedAt.equals(notDeletedSentinel).not())
              ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
            .get();
    return rows;
  }

  /// 指定画布下已软删除的节点，最近删除在前。
  Future<List<CanvasNode>> trashedNodes(String canvasId) async {
    final rows =
        await (_db.select(_db.canvasNodes)
              ..where(
                (t) =>
                    t.canvasId.equals(canvasId) &
                    t.deletedAt.equals(notDeletedSentinel).not(),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
            .get();
    return rows;
  }

  /// 恢复单个节点：先校验画布未删除、清理失效的父分组引用、恢复关联片段，
  /// 再按有效节点集合校验边并清理悬空边。
  Future<CanvasNode> restoreNode(String nodeId) async {
    // canvasDao.getNodeById 只返回未删除节点，这里需要连同已删除节点一起查询。
    final node =
        await (_db.select(_db.canvasNodes)
              ..where((t) => t.id.equals(nodeId)))
            .getSingleOrNull();
    if (node == null || node.deletedAt == notDeletedSentinel) {
      throw const StoryboardException('source_missing');
    }
    final canvas =
        await (_db.select(_db.canvases)
              ..where((t) => t.id.equals(node.canvasId)))
            .getSingleOrNull();
    if (canvas == null || canvas.deletedAt != notDeletedSentinel) {
      throw const StoryboardException('source_missing');
    }
    final parentValid = node.parentId != null
        ? await (_db.select(_db.canvasNodes)
                ..where((t) => t.id.equals(node.parentId!)))
              .getSingleOrNull()
        : null;
    final keepParent =
        parentValid != null &&
        parentValid.deletedAt == notDeletedSentinel &&
        parentValid.canvasId == node.canvasId;
    final now = DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.canvasNodes)..where((t) => t.id.equals(node.id)))
          .write(
            CanvasNodesCompanion(
              deletedAt: Value(notDeletedSentinel),
              updatedAt: Value(now),
              parentId: keepParent
                  ? const Value.absent()
                  : const Value(null),
            ),
          );
      if (node.clipId case final clipId?) {
        await (_db.update(_db.productionClips)..where((t) => t.id.equals(clipId)))
            .write(
              ProductionClipsCompanion(
                deletedAt: Value(notDeletedSentinel),
                updatedAt: Value(now),
              ),
            );
      }
      await _db.canvasDao.restoreTrashedEdges([node]);
      await _pruneDanglingEdges(node.canvasId);
      await (_db.update(_db.canvases)
            ..where((t) => t.id.equals(node.canvasId)))
          .write(CanvasesCompanion(updatedAt: Value(now)));
    });
    return (await _db.canvasDao.getNodeById(nodeId))!;
  }

  /// 恢复画布：恢复画布本身、其下所有软删除节点与对应的制作片段，并校验连线。
  Future<CanvasEntry> restoreCanvas(String canvasId) async {
    final canvas =
        await (_db.select(_db.canvases)
              ..where(
                (t) =>
                    t.id.equals(canvasId) &
                    t.deletedAt.equals(notDeletedSentinel).not(),
              ))
            .getSingleOrNull();
    if (canvas == null) {
      throw const StoryboardException('source_missing');
    }
    final now = DateTime.now();
    await _db.transaction(() async {
      final deletedNodes =
          await (_db.select(_db.canvasNodes)
                ..where(
                  (t) =>
                      t.canvasId.equals(canvasId) &
                      t.deletedAt.equals(notDeletedSentinel).not(),
                ))
              .get();
      final clipIds = [
        for (final node in deletedNodes)
          if (node.clipId != null) node.clipId!,
      ];
      await (_db.update(_db.canvases)..where((t) => t.id.equals(canvasId)))
          .write(
            CanvasesCompanion(
              deletedAt: Value(notDeletedSentinel),
              updatedAt: Value(now),
            ),
          );
      for (final node in deletedNodes) {
        final parentId = node.parentId;
        final parent = parentId == null
            ? null
            : deletedNodes.where((item) => item.id == parentId).firstOrNull ??
                  await (_db.select(_db.canvasNodes)
                        ..where((t) => t.id.equals(parentId)))
                      .getSingleOrNull();
        final keepParent =
            parent != null &&
            parent.canvasId == canvasId &&
            (parent.deletedAt != notDeletedSentinel ||
                deletedNodes.any((item) => item.id == parentId));
        await (_db.update(_db.canvasNodes)..where((t) => t.id.equals(node.id)))
            .write(
              CanvasNodesCompanion(
                deletedAt: Value(notDeletedSentinel),
                parentId: keepParent
                    ? const Value.absent()
                    : const Value(null),
                updatedAt: Value(now),
              ),
            );
      }
      if (clipIds.isNotEmpty) {
        await (_db.update(_db.productionClips)
              ..where((t) => t.id.isIn(clipIds)))
            .write(
              ProductionClipsCompanion(
                deletedAt: Value(notDeletedSentinel),
                updatedAt: Value(now),
              ),
            );
      }
      await _db.canvasDao.restoreTrashedEdges(deletedNodes);
      await _pruneDanglingEdges(canvasId);
    });
    return (await _db.canvasDao.getCanvasById(canvasId))!;
  }

  /// 校验并清理悬空边：两端节点必须都存在且未删除，返回被清理的边数量。
  Future<int> _pruneDanglingEdges(String canvasId) async {
    final nodes = await _db.canvasDao.getNodesByCanvas(canvasId);
    final active = {for (final node in nodes) node.id};
    final edges =
        await (_db.select(_db.canvasEdges)
              ..where((t) => t.canvasId.equals(canvasId)))
            .get();
    final result = partitionEdgesForRestore(
      edges: [
        for (final edge in edges)
          (id: edge.id, source: edge.sourceNodeId, target: edge.targetNodeId),
      ],
      activeNodeIds: active,
    );
    for (final id in result.drop) {
      await (_db.delete(_db.canvasEdges)..where((t) => t.id.equals(id))).go();
    }
    return result.drop.length;
  }

  /// 只读校验当前画布有哪些悬空边（不修改数据）。
  Future<Set<String>> danglingEdges(String canvasId) async {
    final nodes = await _db.canvasDao.getNodesByCanvas(canvasId);
    final active = {for (final node in nodes) node.id};
    final edges =
        await (_db.select(_db.canvasEdges)
              ..where((t) => t.canvasId.equals(canvasId)))
            .get();
    return partitionEdgesForRestore(
      edges: [
        for (final edge in edges)
          (id: edge.id, source: edge.sourceNodeId, target: edge.targetNodeId),
      ],
      activeNodeIds: active,
    ).drop;
  }
}
