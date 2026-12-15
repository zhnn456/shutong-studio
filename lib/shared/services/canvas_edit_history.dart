// 职责: 画布结构操作的撤销/重做栈（按数据库共享、按画布分桶、短窗口合并）
// 关联文件:
//   lib/shared/services/canvas_service.dart
//   lib/desktop/features/canvas/widgets/canvas_board.dart
// 遵循的 Rules:
//   .agents/rules/error-handling.md
import 'dart:async';

import 'package:flutter/foundation.dart';

/// 一条可逆的画布结构操作。
///
/// [applyUndo] / [applyRedo] 只写数据库：画布 UI 由 `watchCanvasContent` 的
/// 数据流自动跟上，所以撤销不用碰 flow controller，也不会和 AI 写作路径打架。
class CanvasEditHistoryOp {
  CanvasEditHistoryOp({
    required this.kind,
    required this.targetId,
    required this.applyUndo,
    required this.applyRedo,
    required this.recordedAt,
  });

  /// 操作类型，用于合并同一批动作：`node.add` / `node.delete` / `node.fields`
  /// / `node.geometry` / `node.replace` / `edge.add` / `edge.delete`
  /// / `edge.update` / `layout`。
  final String kind;

  /// 被操作对象 id；批量布局为画布 id。合并时保留最早那条的目标。
  final String? targetId;

  final Future<void> Function() applyUndo;
  final Future<void> Function() applyRedo;
  final DateTime recordedAt;

  /// 合并同一批动作：撤销仍回到最早状态，重做走到最新状态。
  CanvasEditHistoryOp mergedWith(CanvasEditHistoryOp next) {
    return CanvasEditHistoryOp(
      kind: kind,
      targetId: targetId,
      applyUndo: applyUndo,
      applyRedo: next.applyRedo,
      recordedAt: next.recordedAt,
    );
  }
}

/// 画布撤销栈。
///
/// 一次 AI 批量建图会连发几十条写入，一次拖拽也可能连写几帧坐标——所以同一
/// 画布的同类操作在 [mergeWindow] 内合并成一条，撤销是按"一次意图"而不是
/// "一条 SQL"来算的。
class CanvasEditHistory {
  CanvasEditHistory({
    this.capacity = 80,
    this.mergeWindow = const Duration(milliseconds: 700),
  });

  /// 单个画布保留的最大可撤销步数。
  final int capacity;

  /// 同类操作的合并窗口。
  final Duration mergeWindow;

  static final Expando<CanvasEditHistory> _byDatabase = Expando<CanvasEditHistory>();

  /// 同一内容库的多个 [CanvasService] 实例共享一份历史（UI、AI、
  /// cross-work 各自 new 出来的 service 撤的是同一张画布）。
  static CanvasEditHistory forDatabase(Object database) =>
      _byDatabase[database] ??= CanvasEditHistory();

  final Map<String, List<CanvasEditHistoryOp>> _undoStacks = {};
  final Map<String, List<CanvasEditHistoryOp>> _redoStacks = {};
  final Set<String> _running = {};

  /// 栈深度变化计数。UI 的撤销/重做按钮监听它来切换可用态。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  bool canUndo(String canvasId) => _undoStacks[canvasId]?.isNotEmpty ?? false;

  bool canRedo(String canvasId) => _redoStacks[canvasId]?.isNotEmpty ?? false;

  void record(String canvasId, CanvasEditHistoryOp op) {
    final stack = _undoStacks.putIfAbsent(canvasId, () => <CanvasEditHistoryOp>[]);
    final last = stack.isEmpty ? null : stack.last;
    if (last != null &&
        last.kind == op.kind &&
        op.recordedAt.difference(last.recordedAt) <= mergeWindow) {
      stack[stack.length - 1] = last.mergedWith(op);
    } else {
      stack.add(op);
      if (stack.length > capacity) {
        stack.removeAt(0);
      }
    }
    // 新的写入让重做分支失效。
    _redoStacks[canvasId]?.clear();
    revision.value++;
  }

  /// 撤销一步，返回被撤销的操作；没有可撤销内容时返回 null。
  Future<CanvasEditHistoryOp?> undo(String canvasId) =>
      _step(canvasId, undoing: true);

  /// 重做一步，返回被重做的操作；没有可重做内容时返回 null。
  Future<CanvasEditHistoryOp?> redo(String canvasId) =>
      _step(canvasId, undoing: false);

  Future<CanvasEditHistoryOp?> _step(
    String canvasId, {
    required bool undoing,
  }) async {
    final source = (undoing ? _undoStacks : _redoStacks)[canvasId];
    if (source == null || source.isEmpty || _running.contains(canvasId)) {
      return null;
    }
    final target = (undoing ? _redoStacks : _undoStacks).putIfAbsent(
      canvasId,
      () => <CanvasEditHistoryOp>[],
    );
    final op = source.removeLast();
    _running.add(canvasId);
    try {
      await (undoing ? op.applyUndo() : op.applyRedo());
      target.add(op);
      if (target.length > capacity) {
        target.removeAt(0);
      }
      return op;
    } catch (_) {
      // 写库失败要把条目放回原位，否则栈和数据库真实状态就错位了。
      source.add(op);
      rethrow;
    } finally {
      _running.remove(canvasId);
      revision.value++;
    }
  }

  /// 画布关闭或内容被整体替换时清空，避免撤到别的上下文。
  void clear(String canvasId) {
    _undoStacks.remove(canvasId);
    _redoStacks.remove(canvasId);
    revision.value++;
  }
}
