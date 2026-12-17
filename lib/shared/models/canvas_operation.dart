// 职责: 定义画布保存/操作协议的消息模型（mutationId、字段级 before/CAS、编辑租约）。
// 关联文件:
//   lib/shared/services/canvas_operation_protocol.dart
//   lib/shared/services/production/canvas_service.dart
import 'dart:convert';

class CanvasOperationException implements Exception {
  const CanvasOperationException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'CanvasOperationException($code): $message';
}

/// 单个字段级变更：before 用于 CAS 校验，after 为目标值。
class CanvasFieldOperation {
  const CanvasFieldOperation({
    required this.entityId,
    required this.field,
    required this.before,
    required this.after,
    this.forceDelete = false,
  });

  final String entityId;

  /// `x` / `y` / `width` / `height` / `title` / `content` / `style` / `metadata`
  /// / `locked`；`__delete__` 表示软删除（after=true）。
  final String field;
  final Object? before;
  final Object? after;

  /// 仅 `__delete__`：节点存在连线/被引用时是否允许删除。
  final bool forceDelete;

  bool get isDelete => field == '__delete__';

  Map<String, dynamic> toJson() => {
    'entity_id': entityId,
    'field': field,
    'before': before,
    'after': after,
    if (forceDelete) 'force_delete': true,
  };

  factory CanvasFieldOperation.fromJson(Map<String, dynamic> json) =>
      CanvasFieldOperation(
        entityId: json['entity_id'] as String,
        field: json['field'] as String,
        before: json['before'],
        after: json['after'],
        forceDelete: json['force_delete'] as bool? ?? false,
      );

  static String canonical(Object? value) {
    if (value == null) return 'null';
    if (value is num) return value is int ? '$value' : value.toDouble().toString();
    if (value is Map) {
      final keys = value.keys.map((key) => '$key').toList()..sort();
      return jsonEncode({for (final key in keys) key: value[key]});
    }
    if (value is List) {
      return jsonEncode(value.map((item) => item is Map ? jsonEncode(item) : item).toList());
    }
    return jsonEncode(value);
  }

  static bool sameValue(Object? a, Object? b) => canonical(a) == canonical(b);
}

class CanvasOperationBatch {
  const CanvasOperationBatch({
    required this.canvasId,
    required this.mutationId,
    required this.actorId,
    required this.operations,
    this.baseVersion,
  });

  final String canvasId;
  final String mutationId;
  final String actorId;

  /// 可选：客户端读取时的画布版本（毫秒时间戳）。仅用于旧调用兼容，字段级 CAS 为准。
  final int? baseVersion;
  final List<CanvasFieldOperation> operations;

  Map<String, dynamic> toJson() => {
    'canvas_id': canvasId,
    'mutation_id': mutationId,
    'actor_id': actorId,
    if (baseVersion != null) 'base_version': baseVersion,
    'operations': [for (final op in operations) op.toJson()],
  };

  factory CanvasOperationBatch.fromJson(Map<String, dynamic> json) =>
      CanvasOperationBatch(
        canvasId: json['canvas_id'] as String,
        mutationId: json['mutation_id'] as String,
        actorId: json['actor_id'] as String? ?? '',
        baseVersion: json['base_version'] as int?,
        operations: [
          for (final item in (json['operations'] as List? ?? const []))
            CanvasFieldOperation.fromJson(
              Map<String, dynamic>.from(item as Map),
            ),
        ],
      );
}

class CanvasBatchApplyResult {
  const CanvasBatchApplyResult({
    required this.mutationId,
    required this.applied,
    required this.duplicate,
    this.failedStage,
  });

  final String mutationId;
  final bool applied;

  /// 幂等重放：该 mutationId 已应用，未重复写入。
  final bool duplicate;
  final String? failedStage;

  Map<String, dynamic> toJson() => {
    'mutation_id': mutationId,
    'applied': applied,
    'duplicate': duplicate,
    if (failedStage != null) 'failed_stage': failedStage,
  };
}

class CanvasEditLease {
  const CanvasEditLease({
    required this.canvasId,
    required this.ownerId,
    required this.expiresAt,
  });

  final String canvasId;
  final String ownerId;
  final DateTime expiresAt;

  bool isActiveAt(DateTime now) => expiresAt.isAfter(now);

  Map<String, dynamic> toJson() => {
    'owner_id': ownerId,
    'expires_at': expiresAt.toIso8601String(),
  };

  static CanvasEditLease? tryParse(String canvasId, Object? raw) {
    if (raw is! Map) return null;
    final owner = raw['owner_id'] as String?;
    final expires = DateTime.tryParse(raw['expires_at'] as String? ?? '');
    if (owner == null || owner.isEmpty || expires == null) return null;
    return CanvasEditLease(
      canvasId: canvasId,
      ownerId: owner,
      expiresAt: expires,
    );
  }
}
