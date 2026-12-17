// 职责: 验证批量创作表模型：虚拟化窗口计算、JSON 往返、全局提示词覆盖与参考图解析顺序。
// 关联文件:
//   lib/shared/models/production/batch_table.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/batch_table.dart';

void main() {
  test('visible range virtualizes rows with overscan and clamps at edges', () {
    expect(batchTableVisibleRange(total: 0, scrollOffset: 0, viewportHeight: 120), (start: 0, end: 0));

    final top = batchTableVisibleRange(
      total: 50,
      scrollOffset: 0,
      viewportHeight: batchTableRowExtent * 3,
    );
    expect(top.start, 0);
    expect(top.end, 6);

    final middle = batchTableVisibleRange(
      total: 50,
      scrollOffset: batchTableRowExtent * 10.5,
      viewportHeight: batchTableRowExtent * 3,
    );
    expect(middle.start, 8);
    expect(middle.end, 16);

    final bottom = batchTableVisibleRange(
      total: 50,
      scrollOffset: batchTableRowExtent * 48,
      viewportHeight: batchTableRowExtent * 3,
    );
    expect(bottom.start, 46);
    expect(bottom.end, 50);

    final short = batchTableVisibleRange(
      total: 3,
      scrollOffset: 0,
      viewportHeight: batchTableRowExtent * 3,
    );
    expect(short.start, 0);
    expect(short.end, 3);
  });

  test('json round trip preserves rows, columns and undo snapshot', () {
    final original = BatchTableData(
      columns: const [
        BatchTableColumn(id: 'prompt', label: '提示词'),
        BatchTableColumn(
          id: 'image',
          label: '参考图',
          kind: 'image',
          defaultAssetIds: ['a1'],
        ),
      ],
      globalPrompt: '统一风格',
      enqueuedAt: DateTime.parse('2026-12-17T10:00:00.000Z'),
      undo: const {
        'row_ids': ['row-1'],
      },
      rows: const [
        BatchTableRow(
          id: 'row-1',
          title: '镜头 1',
          prompt: '雨夜街道',
          refs: {
            'image': ['a2'],
          },
          overrides: {'ratio': '9:16'},
          status: BatchTableRowStatus.queued,
          nodeId: 'node-1',
          snapshot: {'prompt': '雨夜街道'},
        ),
        BatchTableRow(
          id: 'row-2',
          prompt: '',
          status: BatchTableRowStatus.failed,
          error: 'empty_prompt',
        ),
      ],
    );
    final restored = BatchTableData.fromJson(original.toJson());
    expect(restored.globalPrompt, '统一风格');
    expect(restored.columns.map((c) => c.kind).toList(), ['prompt', 'image']);
    expect(restored.columns[1].defaultAssetIds, ['a1']);
    expect(restored.rows.length, 2);
    final first = restored.rows.first;
    expect(first.status, BatchTableRowStatus.queued);
    expect(first.nodeId, 'node-1');
    expect(first.refs['image'], ['a2']);
    expect(first.overrides['ratio'], '9:16');
    expect(first.snapshot?['prompt'], '雨夜街道');
    expect(restored.rows[1].status, BatchTableRowStatus.failed);
    expect(restored.rows[1].error, 'empty_prompt');
    expect(restored.undo?['row_ids'], ['row-1']);
    expect(restored.enqueuedAt?.toIso8601String(), '2026-12-17T10:00:00.000Z');

    final fallback = BatchTableData.fromJson('bad');
    expect(fallback.rows, isEmpty);
    expect(fallback.columns, isNotEmpty);
  });

  test('global prompt overrides row prompts and references resolve row > column > upstream', () {
    const data = BatchTableData(
      columns: [
        BatchTableColumn(id: 'prompt', label: '提示词'),
        BatchTableColumn(
          id: 'image',
          label: '参考图',
          kind: 'image',
          defaultAssetIds: ['col-default'],
        ),
      ],
      globalPrompt: '全局限定',
      rows: [
        BatchTableRow(
          id: 'r1',
          prompt: '行内提示',
          refs: {
            'image': ['row-ref', 'row-ref', ''],
          },
        ),
        BatchTableRow(id: 'r2', prompt: ' '),
      ],
    );
    expect(data.effectivePrompt(data.rows[0]), '全局限定');
    final local = data.copyWith(globalPrompt: '');
    expect(local.effectivePrompt(local.rows[0]), '行内提示');
    expect(local.effectivePrompt(local.rows[1]), '');

    expect(data.referenceAssetIds(data.rows[0], ['upstream']), ['row-ref']);
    expect(data.referenceAssetIds(data.rows[1], ['upstream']), ['col-default']);
    final noDefault = data.copyWith(
      columns: const [
        BatchTableColumn(id: 'prompt', label: '提示词'),
        BatchTableColumn(id: 'image', label: '参考图', kind: 'image'),
      ],
    );
    expect(
      noDefault.referenceAssetIds(noDefault.rows[1], ['upstream', 'upstream']),
      ['upstream'],
    );
    expect(noDefault.referenceAssetIds(noDefault.rows[0], ['upstream']), ['row-ref']);
  });

  test('fromPrompts splits lines and pendingRows keeps failed rows', () {
    final data = BatchTableData.fromPrompts(
      '  第一镜\n\n第二镜\r\n第三镜 ',
      referenceAssetIds: const ['ref-1'],
    );
    expect(data.rows.length, 3);
    expect(data.rows.map((r) => r.prompt).toList(), ['第一镜', '第二镜', '第三镜']);
    expect(data.rows.first.refs['image'], ['ref-1']);
    expect(data.pendingRows.length, 3);
    expect(data.rows.every((r) => r.title.isEmpty), isTrue);

    final mixed = data.copyWith(
      rows: [
        data.rows[0].copyWith(status: BatchTableRowStatus.pending),
        data.rows[1].copyWith(status: BatchTableRowStatus.queued),
        data.rows[2].copyWith(status: BatchTableRowStatus.failed),
        const BatchTableRow(id: 'r-done', status: BatchTableRowStatus.done),
      ],
    );
    expect(mixed.pendingRows.map((r) => r.id).toList(), ['row-1', 'row-3']);
  });

  test('default columns and imported rows carry no localized literals', () {
    final defaults = const BatchTableData();
    expect(defaults.columns.map((c) => c.id).toList(), ['prompt', 'image']);
    expect(defaults.columns.map((c) => c.label).toList(), ['prompt', 'image']);
    expect(defaults.toJson().toString(), isNot(contains('提示词')));
    expect(defaults.toJson().toString(), isNot(contains('参考图')));

    final localized = BatchTableData.fromPrompts(
      '第一镜\n第二镜',
      titleBuilder: (index) => 'Shot $index',
    );
    expect(localized.rows.map((r) => r.title).toList(), ['Shot 1', 'Shot 2']);
    expect(localized.toJson().toString(), isNot(contains('镜头')));
  });
}
