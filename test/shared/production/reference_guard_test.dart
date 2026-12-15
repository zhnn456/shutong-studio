// 职责: 锁定「选完素材就能看出哪项不对」的判定：既不能漏报，也不能把能裁的当死路。
// 关联文件:
//   lib/shared/services/production/reference_guard.dart
//   lib/shared/models/video/catalog.dart（MiniMax-H3 的真实限制）
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/video/catalog.dart';
import 'package:reveric/shared/models/video/config.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/services/production/reference_guard.dart';

VideoReferenceLimits _minimaxVideoLimits() =>
    videoModelsCatalog['MiniMax-H3']!.capabilities
        .references[VideoMediaKind.video]!;

MediaInfo _video({
  int width = 1080,
  int height = 1920,
  Duration duration = const Duration(seconds: 6),
  double frameRate = 30,
  String? formatName = 'mov,mp4,m4a,3gp,3g2,mj2',
}) => MediaInfo(
  duration: duration,
  hasAudio: true,
  hasVideo: true,
  width: width,
  height: height,
  frameRate: frameRate,
  formatName: formatName,
);

void main() {
  test('合规素材不报问题', () {
    final issues = compareReferenceLimits(
      inputId: 'in_1',
      role: VideoInputRole.reference_video,
      limits: _minimaxVideoLimits(),
      info: _video(),
      bytes: 3 * 1024 * 1024,
    );
    expect(issues, isEmpty);
  });

  test('超上限 33 毫秒也要报出来，并且给出可裁剪的目标时长', () {
    // 用户那次报错的真实数据：15033ms 的参考视频撞上 minimax-h3 的 15000ms 上限。
    final issues = compareReferenceLimits(
      inputId: 'in_1',
      role: VideoInputRole.reference_video,
      limits: _minimaxVideoLimits(),
      info: _video(duration: const Duration(milliseconds: 15033)),
      bytes: 3744762,
    );
    expect(issues, hasLength(1));
    final issue = issues.single;
    expect(issue.kind, ReferenceIssueKind.duration);
    expect(issue.actual, '15.03');
    expect(issue.limit, '15.00');
    expect(issue.trimToMs, 15000);
    expect(issue.fixable, isTrue);
  });

  test('短于下限只提示换素材，不给裁剪按钮', () {
    final issues = compareReferenceLimits(
      inputId: 'in_1',
      role: VideoInputRole.reference_video,
      limits: _minimaxVideoLimits(),
      info: _video(duration: const Duration(milliseconds: 1200)),
      bytes: 1024,
    );
    final issue = issues.single;
    expect(issue.kind, ReferenceIssueKind.duration);
    expect(issue.limitIsMinimum, isTrue);
    expect(issue.fixable, isFalse);
  });

  test('体积、分辨率、帧率各自落到对应分类，且每种只报一条', () {
    final issues = compareReferenceLimits(
      inputId: 'in_1',
      role: VideoInputRole.reference_video,
      limits: _minimaxVideoLimits(),
      info: _video(width: 8000, height: 9000, frameRate: 120),
      bytes: 60 * 1024 * 1024,
    );
    final kinds = issues.map((issue) => issue.kind).toList();
    expect(kinds, contains(ReferenceIssueKind.size));
    expect(kinds, contains(ReferenceIssueKind.dimensions));
    expect(kinds, contains(ReferenceIssueKind.frameRate));
    // 8000×9000 的比例也在允许区间外，但同一素材同一类只报一次。
    expect(
      kinds.where((kind) => kind == ReferenceIssueKind.dimensions).length,
      1,
    );
  });

  test('图片素材不查时长和帧率', () {
    final limits =
        videoModelsCatalog['MiniMax-H3']!.capabilities
            .references[VideoMediaKind.image]!;
    final issues = compareReferenceLimits(
      inputId: 'in_2',
      role: VideoInputRole.reference_image,
      limits: limits,
      info: const MediaInfo(
        duration: Duration.zero,
        hasAudio: false,
        hasVideo: false,
        width: 1280,
        height: 720,
        formatName: 'png_pipe',
      ),
      bytes: 1024,
    );
    expect(issues, isEmpty);
  });

  test('格式不在白名单时报 mime，而不是崩在别处', () {
    final issues = compareReferenceLimits(
      inputId: 'in_1',
      role: VideoInputRole.reference_video,
      limits: _minimaxVideoLimits(),
      info: _video(formatName: 'avi'),
      bytes: 1024,
    );
    expect(issues.single.kind, ReferenceIssueKind.mimeType);
  });
}
