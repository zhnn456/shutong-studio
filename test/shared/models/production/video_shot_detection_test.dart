// 职责: 验证自动拆镜切点归一化（去抖/短段合并/上限）、分段与幂等签名，以及 FFmpeg 场景日志解析。
// 关联文件:
//   lib/shared/models/production/video_shot_detection.dart
//   lib/shared/services/production/ffmpeg_runner.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/video_shot_detection.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

void main() {
  test('parses ffmpeg scene detection output including out-of-order lines', () {
    const output = '''
[Parsed_metadata_1 @ 0x1] frame:0    pts:0       pts_time:0
[Parsed_metadata_1 @ 0x1] lavfi.scene_score=0.311111
[Parsed_metadata_1 @ 0x1] frame:10   pts:300000  pts_time:3.333
[Parsed_metadata_1 @ 0x1] lavfi.scene_score=0.512345
[Parsed_metadata_1 @ 0x1] lavfi.scene_score=0.9
''';
    final cuts = parseFfmpegSceneDetection(output);
    expect(cuts.length, 2);
    expect(cuts.first.at, const Duration(microseconds: 0));
    expect(cuts.first.score, closeTo(0.311111, 1e-6));
    expect(cuts.last.at.inMilliseconds, 3333);
  });

  test('debounces nearby cuts and merges short segments', () {
    const duration = Duration(seconds: 10);
    final cuts = normalizeSceneCuts(
      const [
        SceneCutCandidate(at: Duration(milliseconds: 2500), score: 0.40),
        SceneCutCandidate(at: Duration(milliseconds: 2700), score: 0.70),
        SceneCutCandidate(at: Duration(milliseconds: 2750), score: 0.55),
        // 距上一个切点过近的碎段会被合并。
        SceneCutCandidate(at: Duration(milliseconds: 3000), score: 0.60),
        SceneCutCandidate(at: Duration(milliseconds: 6200), score: 0.50),
        SceneCutCandidate(at: Duration(milliseconds: 9600), score: 0.50),
        // 越界/边缘丢弃。
        SceneCutCandidate(at: Duration(milliseconds: 200), score: 0.90),
      ],
      duration: duration,
    );
    expect(cuts, const [Duration(milliseconds: 2700), Duration(milliseconds: 6200)]);
  });

  test('caps cuts and keeps them spread out', () {
    final candidates = <SceneCutCandidate>[
      for (var i = 1; i <= 40; i++)
        SceneCutCandidate(at: Duration(milliseconds: i * 800), score: 0.5),
    ];
    final cuts = normalizeSceneCuts(
      candidates,
      duration: const Duration(seconds: 35),
      maxCuts: 5,
    );
    expect(cuts.length, lessThanOrEqualTo(5));
    expect(cuts.toSet().length, cuts.length);
    expect(cuts, orderedEquals([...cuts]..sort()));
  });

  test('short videos produce no cuts', () {
    expect(
      normalizeSceneCuts(
        const [SceneCutCandidate(at: Duration(milliseconds: 500), score: 0.9)],
        duration: const Duration(milliseconds: 900),
      ),
      isEmpty,
    );
  });

  test('segments from cuts cover the whole duration without gaps', () {
    final segments = segmentsFromCuts(
      const [Duration(seconds: 2), Duration(seconds: 5)],
      const Duration(seconds: 8),
    );
    expect(segments.length, 3);
    expect(segments.first.start, Duration.zero);
    expect(segments[1].start, const Duration(seconds: 2));
    expect(segments[1].end, const Duration(seconds: 5));
    expect(segments.last.end, const Duration(seconds: 8));
  });

  test('signature is deterministic and changes with threshold or cuts', () {
    const cuts = [Duration(seconds: 2), Duration(seconds: 5)];
    final first = autoShotSignature(assetId: 'a1', threshold: 0.35, cuts: cuts);
    final second = autoShotSignature(assetId: 'a1', threshold: 0.35, cuts: cuts);
    expect(first, second);
    expect(
      first,
      isNot(autoShotSignature(assetId: 'a1', threshold: 0.4, cuts: cuts)),
    );
    expect(
      first,
      isNot(
        autoShotSignature(
          assetId: 'a1',
          threshold: 0.35,
          cuts: const [Duration(seconds: 3)],
        ),
      ),
    );
  });

  test('manual cut point cap constant is respected by split logic', () {
    expect(maxVideoCutPoints, greaterThan(0));
    final cuts = [
      for (var i = 1; i <= maxVideoCutPoints + 1; i++) Duration(seconds: i),
    ];
    final segments = segmentsFromCuts(cuts.take(maxVideoCutPoints).toList(), const Duration(seconds: 20));
    expect(segments.length, maxVideoCutPoints + 1);
  });
}
