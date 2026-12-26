import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/screenplay_snapshot_service.dart';

void main() {
  test('computeLineDiff produces equal, removed, and added lines', () {
    final diff = ScreenplaySnapshotService.computeLineDiff(
      const ['第 1 场  内景 客厅 - 日', '林默推门进来。', '林默：走了。'],
      const ['第 1 场  内景 客厅 - 日', '林默推门进来，神色冷峻。', '林默：走了。', '反派：站住！'],
    );

    expect(diff.where((d) => d.kind == ScreenplayDiffKind.equal).length, 2);
    expect(diff.where((d) => d.kind == ScreenplayDiffKind.removed).length, 1);
    expect(diff.where((d) => d.kind == ScreenplayDiffKind.added).length, 2);
  });
}
