// 职责: 定义批量创作表数据模型（多行任务、列配置、行级覆盖、参考快照）与虚拟化窗口计算。
// 关联文件:
//   lib/shared/services/production/batch_table_service.dart
//   lib/desktop/features/production/batch_table_node.dart
import 'dart:math' as math;

/// 批量创作表数据在节点 metadata 中的键名。
const String batchTableMetadataKey = 'batchTable';

/// 超过该行数启用虚拟化渲染。
const int batchTableVirtualizeThreshold = 20;

/// 每行高度（含间距），供虚拟化窗口计算与界面共用。
const double batchTableRowExtent = 44;

enum BatchTableRowStatus { pending, queued, done, failed }

extension BatchTableRowStatusValue on BatchTableRowStatus {
  String get value => name;
  bool get isComplete =>
      this == BatchTableRowStatus.queued || this == BatchTableRowStatus.done;
}

class BatchTableColumn {
  const BatchTableColumn({
    required this.id,
    required this.label,
    this.kind = 'prompt',
    this.defaultAssetIds = const [],
  });

  final String id;
  final String label;

  /// `prompt` 文本列 / `image` 参考图列（画布上游参考图端口默认填充此列）/ `model` 参数列。
  final String kind;

  /// 列默认参考图资产；行未单独指定时使用。
  final List<String> defaultAssetIds;

  /// 参考图列端口：上游图片节点/素材的资产可作为默认参考。
  bool get isReference => kind == 'image';

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'kind': kind,
    if (defaultAssetIds.isNotEmpty) 'default_asset_ids': defaultAssetIds,
  };

  factory BatchTableColumn.fromJson(Map<String, dynamic> json) =>
      BatchTableColumn(
        id: json['id'] as String? ?? 'prompt',
        label: json['label'] as String? ?? '',
        kind: json['kind'] as String? ?? 'prompt',
        defaultAssetIds:
            (json['default_asset_ids'] as List?)?.cast<String>() ??
            const [],
      );
}

class BatchTableRow {
  const BatchTableRow({
    required this.id,
    this.title = '',
    this.prompt = '',
    this.refs = const {},
    this.overrides = const {},
    this.status = BatchTableRowStatus.pending,
    this.nodeId,
    this.snapshot,
    this.error,
  });

  final String id;
  final String title;
  final String prompt;

  /// 列 id → 参考图资产 id 列表；可独立于列默认值配置。
  final Map<String, List<String>> refs;

  /// 单格/单行独立覆盖：providerId / modelId / ratio / resolution / durationMs。
  final Map<String, dynamic> overrides;
  final BatchTableRowStatus status;
  final String? nodeId;

  /// 入队时冻结的提示词与参考快照，后续编辑行不影响已入队任务。
  final Map<String, dynamic>? snapshot;
  final String? error;

  bool get isComplete => status.isComplete;

  BatchTableRow copyWith({
    String? title,
    String? prompt,
    Map<String, List<String>>? refs,
    Map<String, dynamic>? overrides,
    BatchTableRowStatus? status,
    String? nodeId,
    bool clearNodeId = false,
    Map<String, dynamic>? snapshot,
    String? error,
    bool clearError = false,
  }) => BatchTableRow(
    id: id,
    title: title ?? this.title,
    prompt: prompt ?? this.prompt,
    refs: refs ?? this.refs,
    overrides: overrides ?? this.overrides,
    status: status ?? this.status,
    nodeId: clearNodeId ? null : (nodeId ?? this.nodeId),
    snapshot: snapshot ?? this.snapshot,
    error: clearError ? null : (error ?? this.error),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'prompt': prompt,
    if (refs.isNotEmpty) 'refs': refs,
    if (overrides.isNotEmpty) 'overrides': overrides,
    'status': status.value,
    if (nodeId != null) 'node_id': nodeId,
    if (snapshot != null) 'snapshot': snapshot,
    if (error != null) 'error': error,
  };

  factory BatchTableRow.fromJson(Map<String, dynamic> json) {
    final refs = <String, List<String>>{};
    final rawRefs = json['refs'];
    if (rawRefs is Map) {
      for (final entry in rawRefs.entries) {
        final value = entry.value;
        if (value is List) {
          refs[entry.key.toString()] = value.map((e) => '$e').toList();
        }
      }
    }
    final rawOverrides = json['overrides'];
    final rawStatus = json['status'] as String? ?? 'pending';
    final status = BatchTableRowStatus.values.firstWhere(
      (item) => item.value == rawStatus,
      orElse: () => BatchTableRowStatus.pending,
    );
    return BatchTableRow(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      prompt: json['prompt'] as String? ?? '',
      refs: refs,
      overrides: rawOverrides is Map
          ? Map<String, dynamic>.from(rawOverrides)
          : const {},
      status: status,
      nodeId: json['node_id'] as String?,
      snapshot: json['snapshot'] is Map
          ? Map<String, dynamic>.from(json['snapshot'] as Map)
          : null,
      error: json['error'] as String?,
    );
  }
}

/// 默认列使用稳定 id 作为 label，界面按需本地化渲染，不写入任何语言的可见文案。
const List<BatchTableColumn> defaultBatchTableColumns = [
  BatchTableColumn(id: 'prompt', label: 'prompt'),
  BatchTableColumn(id: 'image', label: 'image', kind: 'image'),
];

class BatchTableData {
  const BatchTableData({
    this.columns = defaultBatchTableColumns,
    this.globalPrompt = '',
    this.rows = const [],
    this.enqueuedAt,
    this.undo,
  });

  final List<BatchTableColumn> columns;
  final String globalPrompt;
  final List<BatchTableRow> rows;
  final DateTime? enqueuedAt;

  /// 最近一次入队的撤销快照：`{row_ids, previous_rows, created_nodes}`。
  final Map<String, dynamic>? undo;

  /// 全局提示词覆盖行提示词；为空时使用行内提示词。
  String effectivePrompt(BatchTableRow row) {
    final global = globalPrompt.trim();
    return global.isNotEmpty ? global : row.prompt.trim();
  }

  List<String> referenceAssetIds(
    BatchTableRow row,
    List<String> upstreamAssetIds,
  ) {
    final result = <String>[];
    for (final column in columns.where((c) => c.isReference)) {
      final rowRefs = row.refs[column.id];
      if (rowRefs != null && rowRefs.isNotEmpty) {
        result.addAll(rowRefs);
      } else if (column.defaultAssetIds.isNotEmpty) {
        result.addAll(column.defaultAssetIds);
      } else {
        result.addAll(upstreamAssetIds);
      }
    }
    // 行还可能配置 vision/character 等额外参考列。
    for (final entry in row.refs.entries) {
      if (columns.any((c) => c.id == entry.key)) continue;
      result.addAll(entry.value);
    }
    final seen = <String>{};
    return [
      for (final id in result)
        if (id.trim().isNotEmpty && seen.add(id)) id,
    ];
  }

  /// 仅未完成（pending / failed）的行需要入队；已排队或已完成跳过。
  List<BatchTableRow> get pendingRows =>
      rows.where((row) => !row.isComplete).toList();

  BatchTableData copyWith({
    List<BatchTableColumn>? columns,
    String? globalPrompt,
    List<BatchTableRow>? rows,
    DateTime? enqueuedAt,
    Map<String, dynamic>? undo,
    bool clearUndo = false,
  }) => BatchTableData(
    columns: columns ?? this.columns,
    globalPrompt: globalPrompt ?? this.globalPrompt,
    rows: rows ?? this.rows,
    enqueuedAt: enqueuedAt ?? this.enqueuedAt,
    undo: clearUndo ? null : (undo ?? this.undo),
  );

  Map<String, dynamic> toJson() => {
    'columns': [for (final column in columns) column.toJson()],
    'globalPrompt': globalPrompt,
    'rows': [for (final row in rows) row.toJson()],
    if (enqueuedAt != null) 'enqueuedAt': enqueuedAt!.toIso8601String(),
    if (undo != null) 'undo': undo,
  };

  factory BatchTableData.fromJson(Object? raw) {
    if (raw is! Map) return const BatchTableData();
    final json = Map<String, dynamic>.from(raw);
    final columns = <BatchTableColumn>[];
    for (final item in (json['columns'] as List? ?? const [])) {
      if (item is Map) {
        columns.add(BatchTableColumn.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    final rows = <BatchTableRow>[];
    for (final item in (json['rows'] as List? ?? const [])) {
      if (item is Map) {
        rows.add(BatchTableRow.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return BatchTableData(
      columns: columns.isEmpty ? const BatchTableData().columns : columns,
      globalPrompt: json['globalPrompt'] as String? ?? '',
      rows: rows,
      enqueuedAt: DateTime.tryParse(json['enqueuedAt'] as String? ?? ''),
      undo: json['undo'] is Map
          ? Map<String, dynamic>.from(json['undo'] as Map)
          : null,
    );
  }

  factory BatchTableData.fromPrompts(
    String text, {
    String globalPrompt = '',
    List<String> referenceAssetIds = const [],
    String Function(int index)? titleBuilder,
  }) {
    final rows = <BatchTableRow>[];
    var index = 0;
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      index++;
      rows.add(
        BatchTableRow(
          id: 'row-$index',
          title: titleBuilder?.call(index) ?? '',
          prompt: trimmed,
          refs: {
            if (referenceAssetIds.isNotEmpty)
              'image': [...referenceAssetIds],
          },
        ),
      );
    }
    return BatchTableData(globalPrompt: globalPrompt, rows: rows);
  }
}

/// 虚拟化窗口：给定滚动偏移、视口高度与行高，返回需要构建的起始/结束（结束不含）索引。
({int start, int end}) batchTableVisibleRange({
  required int total,
  required double scrollOffset,
  required double viewportHeight,
  double rowExtent = batchTableRowExtent,
  int overscan = 2,
}) {
  if (total <= 0 || rowExtent <= 0) return (start: 0, end: 0);
  final first = (scrollOffset / rowExtent).floor();
  final visible = (viewportHeight / rowExtent).ceil();
  final start = math.max(0, first - overscan);
  final end = math.min(total, first + visible + overscan + 1);
  return (start: start, end: math.max(start, end));
}
