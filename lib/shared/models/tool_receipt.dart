// 职责: 统一工具回执模型 — 每次工具执行返回一致的结果摘要、目标与可撤销提示。
// 关联文件:
//   lib/shared/services/ai/tools_canvas.dart
//   lib/shared/services/ai/tool_error_normalize.dart
//   lib/shared/agent/tool_approval.dart

/// 工具回执里的统一状态。
enum ToolReceiptStatus { ok, partial, failed }

class ToolReceipt {
  const ToolReceipt({
    required this.action,
    required this.status,
    required this.target,
    this.changed = const [],
    this.skipped = const [],
    this.failed = const [],
    this.message,
    this.undoHint,
  });

  final String action;
  final ToolReceiptStatus status;
  final String target;
  final List<String> changed;
  final List<String> skipped;
  final List<String> failed;
  final String? message;

  /// 可撤销提示，例如画布历史批次 id，模型据此告诉用户可以用撤销恢复。
  final String? undoHint;

  bool get ok => status != ToolReceiptStatus.failed;

  Map<String, dynamic> toJson() => {
    'action': action,
    'status': status.name,
    'ok': ok,
    'target': target,
    'changed': changed,
    'changed_count': changed.length,
    'skipped': skipped,
    'skipped_count': skipped.length,
    'failed': failed,
    'failed_count': failed.length,
    if (message != null && message!.isNotEmpty) 'message': message,
    if (undoHint != null && undoHint!.isNotEmpty) 'undo_hint': undoHint,
  };

  /// 把回执挂到已有结果 payload 上，保持原字段兼容。
  Map<String, dynamic> attachTo(Map<String, dynamic> payload) => {
    ...payload,
    'receipt': toJson(),
  };
}

/// 为失败结果生成统一回执（用于过期写入等需要提示刷新的拒绝场景）。
Map<String, dynamic> attachFailureReceipt(
  Map<String, dynamic> payload, {
  required String action,
  required String target,
  String? hint,
}) {
  if (payload['receipt'] != null) return payload;
  return ToolReceipt(
    action: action,
    status: ToolReceiptStatus.failed,
    target: target,
    failed: [
      if (payload['error_code'] != null) '${payload['error_code']}',
    ],
    message: payload['error'] as String?,
    undoHint: hint,
  ).attachTo(payload);
}
