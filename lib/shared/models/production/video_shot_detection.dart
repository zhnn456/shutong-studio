// 职责: 自动拆镜的纯逻辑 — 切点去抖、短段/闪白合并、上限控制与幂等签名。
// 关联文件:
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/video_tool_orchestrator.dart

/// 手动拆分允许的最大切点数（拆分产出最多 9 段）。
const int maxVideoCutPoints = 8;

/// 自动拆镜的切点上限（不含片头）。
const int maxAutoShotCuts = 20;

/// 自动拆镜最小片段长度；更短的碎段会并入相邻片段。
const Duration autoShotMinSegment = Duration(milliseconds: 700);

/// 两个候选切点相距小于该值时视为抖动，只保留分数更高的一个。
const Duration autoShotMergeWindow = Duration(milliseconds: 400);

class SceneCutCandidate {
  const SceneCutCandidate({required this.at, required this.score});
  final Duration at;
  final double score;
}

/// 清理自动检测切点：越界丢弃、时间窗去抖、短段合并、上限截断。
///
/// 返回升序的切点列表（不含 0 与结尾）。结果确定，可重复用于幂等签名。
List<Duration> normalizeSceneCuts(
  List<SceneCutCandidate> candidates, {
  required Duration duration,
  Duration minSegment = autoShotMinSegment,
  Duration mergeWindow = autoShotMergeWindow,
  int maxCuts = maxAutoShotCuts,
}) {
  if (duration <= minSegment * 2) return const [];
  final sorted = [...candidates]
    ..sort((left, right) {
      final byTime = left.at.compareTo(right.at);
      return byTime != 0 ? byTime : right.score.compareTo(left.score);
    });
  // 去抖：窗口内保留分数最高者。
  final debounced = <SceneCutCandidate>[];
  var index = 0;
  while (index < sorted.length) {
    final windowStart = sorted[index].at;
    var best = sorted[index];
    var next = index + 1;
    while (next < sorted.length &&
        sorted[next].at - windowStart < mergeWindow) {
      if (sorted[next].score > best.score) best = sorted[next];
      next++;
    }
    debounced.add(best);
    index = next;
  }
  // 首尾安全距离：太靠近片头/片尾的切点丢弃。
  final cuts = <Duration>[
    for (final candidate in debounced)
      if (candidate.at >= minSegment && candidate.at <= duration - minSegment)
        candidate.at,
  ];
  // 短段合并：如果相邻切点之间（或与片头/片尾之间）不足 minSegment，丢掉后一个切点。
  final merged = <Duration>[];
  var previous = Duration.zero;
  for (final cut in cuts) {
    if (cut - previous < minSegment) continue;
    if (duration - cut < minSegment) continue;
    merged.add(cut);
    previous = cut;
  }
  if (merged.length <= maxCuts) return merged;
  // 超出上限时均匀保留，避免全部挤在开头。
  final result = <Duration>[];
  for (var i = 0; i < maxCuts; i++) {
    final position = ((i + 1) * merged.length / (maxCuts + 1)).floor();
    final candidate = merged[position.clamp(0, merged.length - 1)];
    if (result.isEmpty || candidate > result.last) result.add(candidate);
  }
  return result;
}

/// 把切点切成区间；不含空区间。
List<({Duration start, Duration end})> segmentsFromCuts(
  List<Duration> cuts,
  Duration duration,
) {
  final result = <({Duration start, Duration end})>[];
  var start = Duration.zero;
  for (final cut in [...cuts]..sort()) {
    if (cut <= start || cut >= duration) continue;
    result.add((start: start, end: cut));
    start = cut;
  }
  if (start < duration) result.add((start: start, end: duration));
  return result;
}

/// 幂等签名：源资产 + 阈值 + 归一化切点列表。
String autoShotSignature({
  required String assetId,
  required double threshold,
  required List<Duration> cuts,
}) => '$assetId|${threshold.toStringAsFixed(2)}|'
    '${cuts.map((cut) => cut.inMilliseconds).join(',')}';
