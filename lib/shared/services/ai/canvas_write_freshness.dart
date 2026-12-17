// 职责: 画布过期写入校验 — 比较读到的版本/显式 base_version 与当前节点版本，拒绝覆盖他人修改。
// 关联文件:
//   lib/shared/services/ai/tools_canvas.dart
//   lib/shared/agent/agent_tool_dispatcher.dart

enum CanvasFreshnessResult { fresh, noSnapshot, stale, invalidBaseVersion }

class CanvasWriteFreshness {
  const CanvasWriteFreshness._();

  /// [seenVersion] 本次会话最近读取该节点时的版本（毫秒时间戳）；
  /// [baseVersion] 模型显式传入的期望版本；[currentVersion] 当前库内版本。
  static CanvasFreshnessResult check({
    required int? seenVersion,
    required Object? baseVersion,
    required int currentVersion,
  }) {
    if (baseVersion != null) {
      final expected = switch (baseVersion) {
        int v => v,
        num v => v.toInt(),
        String v => int.tryParse(v),
        _ => null,
      };
      if (expected == null) return CanvasFreshnessResult.invalidBaseVersion;
      return expected == currentVersion
          ? CanvasFreshnessResult.fresh
          : CanvasFreshnessResult.stale;
    }
    if (seenVersion == null) return CanvasFreshnessResult.noSnapshot;
    return seenVersion == currentVersion
        ? CanvasFreshnessResult.fresh
        : CanvasFreshnessResult.stale;
  }

  static String? messageFor(
    CanvasFreshnessResult result, {
    required String nodeId,
    required String canvasName,
  }) => switch (result) {
    CanvasFreshnessResult.stale =>
      'Node $nodeId changed since it was read. Refresh canvas/$canvasName/nodes/$nodeId and retry.',
    CanvasFreshnessResult.invalidBaseVersion =>
      'base_version must be an integer version returned by the last canvas read.',
    _ => null,
  };
}
