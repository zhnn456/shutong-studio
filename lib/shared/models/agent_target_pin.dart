// 职责: 定义 Agent 发送时固定的目标（项目/集/段 ID），页面切换或排队消息不改投。
// 关联文件:
//   lib/shared/agent/agent_tool_dispatcher.dart
//   lib/shared/models/queued_chat_message.dart
//   lib/shared/services/ai/chat_session_controller.dart

class ToolTargetPin {
  const ToolTargetPin({
    this.workId,
    this.episodeId,
    this.segmentId,
  });

  final String? workId;
  final String? episodeId;
  final String? segmentId;

  bool get isEmpty =>
      (workId == null || workId!.isEmpty) &&
      (episodeId == null || episodeId!.isEmpty) &&
      (segmentId == null || segmentId!.isEmpty);

  bool get isNotEmpty => !isEmpty;

  ToolTargetPin withWorkId(String? value) => ToolTargetPin(
    workId: value,
    episodeId: episodeId,
    segmentId: segmentId,
  );

  Map<String, dynamic> toJson() => {
    if (workId != null && workId!.isNotEmpty) 'work_id': workId,
    if (episodeId != null && episodeId!.isNotEmpty) 'episode_id': episodeId,
    if (segmentId != null && segmentId!.isNotEmpty) 'segment_id': segmentId,
  };

  static ToolTargetPin? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final pin = ToolTargetPin(
      workId: raw['work_id'] as String?,
      episodeId: raw['episode_id'] as String?,
      segmentId: raw['segment_id'] as String?,
    );
    return pin.isEmpty ? null : pin;
  }

  @override
  bool operator ==(Object other) =>
      other is ToolTargetPin &&
      other.workId == workId &&
      other.episodeId == episodeId &&
      other.segmentId == segmentId;

  @override
  int get hashCode => Object.hash(workId, episodeId, segmentId);

  @override
  String toString() =>
      'ToolTargetPin(work=$workId, episode=$episodeId, segment=$segmentId)';
}
