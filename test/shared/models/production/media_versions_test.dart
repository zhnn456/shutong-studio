// 职责: 验证节点媒体版本栈的解析、上限、当前版本判定、删除约束与差异比较。
// 关联文件:
//   lib/shared/models/production/media_versions.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/media_versions.dart';

MediaVersion _version(
  int number, {
  String? assetId,
  String? prompt,
  String? modelId,
  Map<String, dynamic> params = const {},
  int? durationMs,
}) => MediaVersion(
  id: 'mv$number',
  number: number,
  assetId: assetId ?? 'asset-$number',
  createdAt: DateTime.utc(2026, 1, 1, 0, 0, number),
  source: MediaVersionSource.generate,
  modelId: modelId ?? 'model-a',
  prompt: prompt ?? 'prompt $number',
  params: params,
  durationMs: durationMs,
);

void main() {
  test('appends versions, points at the newest and keeps current pointer', () {
    var metadata = <String, dynamic>{};
    metadata = appendMediaVersion(metadata, _version(1));
    metadata = appendMediaVersion(metadata, _version(2));
    final versions = parseMediaVersions(metadata);
    expect(versions.map((item) => item.number), [1, 2]);
    expect(parseCurrentMediaVersionId(metadata), 'mv2');
    final current = currentMediaVersion(metadata, assetId: 'asset-2');
    expect(current?.id, 'mv2');
    expect(hasMediaVersionHistory(metadata, assetId: 'asset-2'), isTrue);
    expect(mediaVersionDisplayNumber(metadata, assetId: 'asset-2'), 2);
  });

  test('caps versions at 30 by dropping the oldest non-current', () {
    var metadata = <String, dynamic>{};
    for (var i = 1; i <= maxMediaVersions + 3; i++) {
      metadata = appendMediaVersion(metadata, _version(i));
    }
    final versions = parseMediaVersions(metadata);
    expect(versions.length, maxMediaVersions);
    expect(versions.first.number, 4);
    expect(versions.last.number, maxMediaVersions + 3);
    expect(parseCurrentMediaVersionId(metadata), 'mv${maxMediaVersions + 3}');
  });

  test('resolves current version by pointer or asset fallback', () {
    var metadata = <String, dynamic>{};
    metadata = appendMediaVersion(metadata, _version(1));
    metadata = appendMediaVersion(metadata, _version(2));
    // 指针失效时按资产回退。
    final broken = {...metadata, 'mediaVersionCurrentId': 'missing'};
    expect(currentMediaVersion(broken, assetId: 'asset-1')?.id, 'mv1');
    expect(currentMediaVersion(broken, assetId: 'unknown'), isNull);
  });

  test('refuses to remove the current version but removes others', () {
    var metadata = <String, dynamic>{};
    metadata = appendMediaVersion(metadata, _version(1));
    metadata = appendMediaVersion(metadata, _version(2));
    expect(
      removeMediaVersion(metadata, 'mv2', assetId: 'asset-2'),
      isNull,
    );
    final next = removeMediaVersion(metadata, 'mv1', assetId: 'asset-2');
    expect(next, isNotNull);
    expect(parseMediaVersions(next).map((item) => item.id), ['mv2']);
    expect(parseCurrentMediaVersionId(next), 'mv2');
  });

  test('parses invalid entries leniently and serializes round-trip', () {
    final metadata = {
      'mediaVersions': [
        _version(1, params: {'ratio': '16:9'}, durationMs: 4000).toJson(),
        {'id': 'broken'},
      ],
    };
    final parsed = parseMediaVersions(metadata);
    expect(parsed.length, 1);
    expect(parsed.first.params['ratio'], '16:9');
    expect(parsed.first.durationMs, 4000);
    expect(parsed.first.toJson()['createdAt'], isA<String>());
  });

  test('reports prompt/model/parameter differences between versions', () {
    final base = _version(1, params: {'ratio': '16:9', 'resolution': '1k'});
    final other = _version(
      2,
      prompt: 'changed',
      modelId: 'model-b',
      params: {'ratio': '9:16', 'resolution': '1k'},
      durationMs: 5000,
    );
    final diffs = mediaVersionDifferences(base, other);
    expect(diffs, containsAll(['prompt', 'model', 'ratio', 'duration']));
    expect(diffs, isNot(contains('resolution')));
  });

  test('locked metadata is detected', () {
    expect(mediaVersionLocked({'locked': true}), isTrue);
    expect(mediaVersionLocked({'locked': false}), isFalse);
    expect(mediaVersionLocked(null), isFalse);
  });
}
