// 职责: 批量创作表节点：虚拟化行列表、行状态展示、编辑对话框与入队/撤销辅助。
// 关联文件:
//   lib/shared/models/production/batch_table.dart
//   lib/shared/services/production/batch_table_service.dart
//   lib/desktop/features/production/node_card.dart
//   lib/desktop/features/production/node_bar.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/production/batch_table.dart';
import '../../../shared/providers/production_images.dart';
import '../../../shared/services/production/batch_table_service.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/image_generate_orchestrator.dart';
import '../../../shared/theme/theme.dart';
import 'history_region.dart';
import 'support.dart';

final _log = AppLogger.forModule('BatchTable');

/// 提交未完成行：先做图片生成预检（无模型等错误直接落为行失败），通过后发起任务即返回，
/// 真正的生成由任务中心与并发闸门在后台推进，行状态由 [BatchTableService.syncRowStatuses] 回读。
Future<BatchEnqueueResult> enqueueBatchTableRows({
  required WidgetRef ref,
  required ProductionCanvasService service,
  required CanvasNode node,
  List<String>? rowIds,
  CanvasHistory? history,
}) async {
  final jobs = ref.read(imageTaskServiceProvider);
  return BatchTableService(service).enqueue(
    node.id,
    rowIds: rowIds,
    history: history,
    submit: (child) async {
      final preview = await ProductionImageGenerateOrchestrator().preview(
        service,
        child.id,
      );
      try {
        await jobs.submit(
          novelId: preview.novelId,
          sourceType: preview.sourceType,
          sourceId: preview.sourceId,
          request: preview.request,
        );
      } catch (error) {
        _log.warning(
          'Batch row submit failed node=${child.id} error=$error',
        );
        rethrow;
      }
    },
  );
}

class ProductionBatchTableNode extends HookConsumerWidget {
  const ProductionBatchTableNode({
    super.key,
    required this.service,
    required this.node,
    required this.selected,
    this.readOnly = false,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final bool selected;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final data = BatchTableData.fromJson(node.metadata?[batchTableMetadataKey]);
    final rows = data.rows;
    final pending = rows.where((row) => !row.isComplete).length;
    final queued = rows
        .where((row) => row.status == BatchTableRowStatus.queued)
        .length;
    final done = rows
        .where((row) => row.status == BatchTableRowStatus.done)
        .length;
    final failed = rows
        .where((row) => row.status == BatchTableRowStatus.failed)
        .length;
    final hasQueued = queued > 0;
    useEffect(() {
      if (!hasQueued) return null;
      final timer = Timer.periodic(const Duration(seconds: 2), (_) {
        unawaited(
          BatchTableService(service)
              .syncRowStatuses(node.id)
              .catchError((Object error) {
                _log.warning('Batch sync failed node=${node.id} error=$error');
                return node;
              }),
        );
      });
      return timer.cancel;
    }, [hasQueued, node.id, service]);

    Future<void> edit() async {
      if (readOnly) return;
      await showProductionBatchTableDialog(
        context,
        service: service,
        node: node,
        onSave: (next) => recordProductionChange<CanvasNode>(
          context,
          [node.id],
          () => BatchTableService(service).update(node.id, next),
        ),
      );
    }

    final offset = useState(0.0);
    final globalPrompt = data.globalPrompt.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.sm,
        RevericSpacing.xs,
        RevericSpacing.sm,
        RevericSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RevericIcon(
                RevericIcons.space_dashboard_outlined,
                size: 12,
                color: colors.textMuted,
              ),
              const SizedBox(width: RevericSpacing.xxs),
              Expanded(
                child: Text(
                  context.t(
                    LocaleKeys.productionBatchTableRowsSummary,
                    namedArgs: {
                      'total': '${rows.length}',
                      'pending': '$pending',
                      'queued': '$queued',
                      'done': '$done',
                      'failed': '$failed',
                    },
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiTiny.copyWith(color: colors.textSecondary),
                ),
              ),
              if (globalPrompt.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(RevericRadius.small),
                  ),
                  child: Text(
                    context.t(LocaleKeys.productionBatchTableGlobalBadge),
                    style: typo.uiTiny.copyWith(color: colors.accent),
                  ),
                ),
            ],
          ),
          if (globalPrompt.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              globalPrompt,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
          ],
          const SizedBox(height: RevericSpacing.xxs),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      context.t(LocaleKeys.productionBatchTableEmpty),
                      textAlign: TextAlign.center,
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final total = rows.length;
                      final virtualize = total > batchTableVirtualizeThreshold;
                      final range = virtualize
                          ? batchTableVisibleRange(
                              total: total,
                              scrollOffset: offset.value,
                              viewportHeight: constraints.maxHeight,
                            )
                          : (start: 0, end: total);
                      final canScroll =
                          total * batchTableRowExtent >
                          constraints.maxHeight;
                      return NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification is ScrollUpdateNotification) {
                            offset.value = notification.metrics.pixels;
                          }
                          return false;
                        },
                        child: SingleChildScrollView(
                          physics: canScroll
                              ? null
                              : const NeverScrollableScrollPhysics(),
                          child: SizedBox(
                            height: total * batchTableRowExtent,
                            child: Stack(
                              children: [
                                for (var i = range.start; i < range.end; i++)
                                  Positioned(
                                    top: i * batchTableRowExtent,
                                    left: 0,
                                    right: 0,
                                    height: batchTableRowExtent - 4,
                                    child: _BatchRowTile(
                                      index: i,
                                      row: rows[i],
                                      effectivePrompt: data.effectivePrompt(
                                        rows[i],
                                      ),
                                      refCount: rows[i].refs.values
                                          .fold<int>(
                                            0,
                                            (sum, list) => sum + list.length,
                                          ),
                                      onTap: readOnly ? null : edit,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _BatchRowTile extends StatelessWidget {
  const _BatchRowTile({
    required this.index,
    required this.row,
    required this.effectivePrompt,
    required this.refCount,
    this.onTap,
  });

  final int index;
  final BatchTableRow row;
  final String effectivePrompt;
  final int refCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final status = switch (row.status) {
      BatchTableRowStatus.pending => (
        context.t(LocaleKeys.productionBatchTableStatusPending),
        colors.textMuted,
      ),
      BatchTableRowStatus.queued => (
        context.t(LocaleKeys.productionBatchTableStatusQueued),
        colors.accent,
      ),
      BatchTableRowStatus.done => (
        context.t(LocaleKeys.productionBatchTableStatusDone),
        colors.accent,
      ),
      BatchTableRowStatus.failed => (
        context.t(LocaleKeys.productionBatchTableStatusFailed),
        colors.error,
      ),
    };
    final title = row.title.trim().isEmpty
        ? context.t(
            LocaleKeys.productionBatchTableRowIndex,
            namedArgs: {'n': '${index + 1}'},
          )
        : row.title.trim();
    final prompt = effectivePrompt.isEmpty
        ? context.t(LocaleKeys.productionBatchTableNoPrompt)
        : effectivePrompt;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
        decoration: BoxDecoration(
          color: colors.surfaceDim,
          borderRadius: BorderRadius.circular(RevericRadius.small),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              child: Text(
                '${index + 1}',
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiTinySemibold.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      if (refCount > 0) ...[
                        const SizedBox(width: RevericSpacing.xxs),
                        RevericIcon(
                          RevericIcons.image_outlined,
                          size: 10,
                          color: colors.textMuted,
                        ),
                        Text(
                          '$refCount',
                          style: typo.uiTiny.copyWith(color: colors.textMuted),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    row.status == BatchTableRowStatus.failed &&
                            (row.error ?? '').isNotEmpty
                        ? row.error!
                        : prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: RevericSpacing.xxs),
            Text(
              status.$1,
              style: typo.uiTiny.copyWith(color: status.$2),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showProductionBatchTableDialog(
  BuildContext context, {
  required ProductionCanvasService service,
  required CanvasNode node,
  required Future<CanvasNode> Function(BatchTableData data) onSave,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _BatchTableDialog(
    service: service,
    node: node,
    onSave: onSave,
  ),
);

class _RowDraft {
  _RowDraft(BatchTableRow row)
    : id = row.id,
      title = TextEditingController(text: row.title),
      prompt = TextEditingController(text: row.prompt),
      refs = {
        for (final entry in row.refs.entries) entry.key: [...entry.value],
      },
      overrides = {...row.overrides},
      status = row.status,
      nodeId = row.nodeId,
      snapshot = row.snapshot,
      error = row.error;

  final String id;
  final TextEditingController title;
  final TextEditingController prompt;
  final Map<String, List<String>> refs;
  final Map<String, dynamic> overrides;
  final BatchTableRowStatus status;
  final String? nodeId;
  final Map<String, dynamic>? snapshot;
  final String? error;

  void dispose() {
    title.dispose();
    prompt.dispose();
  }

  BatchTableRow toRow() => BatchTableRow(
    id: id,
    title: title.text.trim(),
    prompt: prompt.text.trim(),
    refs: {
      for (final entry in refs.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    },
    overrides: overrides,
    status: status,
    nodeId: nodeId,
    snapshot: snapshot,
    error: error,
  );
}

class _BatchTableDialog extends StatefulWidget {
  const _BatchTableDialog({
    required this.service,
    required this.node,
    required this.onSave,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final Future<CanvasNode> Function(BatchTableData data) onSave;

  @override
  State<_BatchTableDialog> createState() => _BatchTableDialogState();
}

class _BatchTableDialogState extends State<_BatchTableDialog> {
  late final BatchTableData _data;
  late final TextEditingController _global;
  late final TextEditingController _import;
  late final List<_RowDraft> _rows;
  final Map<String, String> _refNames = {};
  var _seq = 0;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    _data = BatchTableData.fromJson(
      widget.node.metadata?[batchTableMetadataKey],
    );
    _global = TextEditingController(text: _data.globalPrompt);
    _import = TextEditingController();
    _rows = [for (final row in _data.rows) _RowDraft(row)];
  }

  @override
  void dispose() {
    _global.dispose();
    _import.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  String get _referenceColumnId =>
      _data.columns.where((column) => column.isReference).firstOrNull?.id ??
      'image';

  String _nextRowId() {
    final existing = {for (final row in _rows) row.id};
    while (true) {
      _seq++;
      final candidate = 'row-$_seq';
      if (!existing.contains(candidate)) return candidate;
    }
  }

  void _addRow() {
    setState(() {
      _rows.add(_RowDraft(BatchTableRow(id: _nextRowId())));
    });
  }

  void _removeRow(int index) {
    setState(() {
      _rows.removeAt(index).dispose();
    });
  }

  void _appendImported() {
    final parsed = BatchTableData.fromPrompts(
      _import.text,
      titleBuilder: (index) => context.t(
        LocaleKeys.productionBatchDefaultRowTitle,
        namedArgs: {'index': '$index'},
      ),
    );
    if (parsed.rows.isEmpty) return;
    setState(() {
      for (final row in parsed.rows) {
        _rows.add(
          _RowDraft(
            BatchTableRow(
              id: _nextRowId(),
              title: row.title,
              prompt: row.prompt,
              refs: row.refs,
            ),
          ),
        );
      }
      _import.clear();
    });
  }

  Future<void> _pickReference(int index) async {
    final asset = await pickProductionAsset(
      context,
      widget.service,
      types: const {'image'},
    );
    if (asset == null || !mounted) return;
    setState(() {
      _refNames[asset.id] = asset.name;
      _rows[index].refs[_referenceColumnId] = [asset.id];
    });
  }

  void _clearReference(int index) {
    setState(() {
      _rows[index].refs.remove(_referenceColumnId);
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final next = _data.copyWith(
        globalPrompt: _global.text.trim(),
        rows: [for (final row in _rows) row.toRow()],
      );
      await widget.onSave(next);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final global = _global.text.trim().isNotEmpty;
    return RevericDialog(
      title: context.t(LocaleKeys.productionBatchTableEdit),
      width: 720,
      content: SizedBox(
        width: 680,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RevericTextField(
              fieldKey: const ValueKey('batch-table-global-prompt'),
              controller: _global,
              label: context.t(LocaleKeys.productionBatchTableGlobalPrompt),
              hintText: context.t(
                LocaleKeys.productionBatchTableGlobalPromptHint,
              ),
              multiline: true,
              minLines: 2,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: RevericSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: RevericTextField(
                    fieldKey: const ValueKey('batch-table-import'),
                    controller: _import,
                    hintText: context.t(
                      LocaleKeys.productionBatchTableImportHint,
                    ),
                  ),
                ),
                const SizedBox(width: RevericSpacing.xs),
                RevericButton.text(
                  label: context.t(LocaleKeys.productionBatchTableImportAction),
                  size: RevericButtonSize.compact,
                  onPressed: _appendImported,
                ),
                const SizedBox(width: RevericSpacing.xs),
                RevericButton.text(
                  icon: RevericIcons.add,
                  label: context.t(LocaleKeys.productionBatchTableAddRow),
                  size: RevericButtonSize.compact,
                  onPressed: _addRow,
                ),
              ],
            ),
            const SizedBox(height: RevericSpacing.sm),
            Flexible(
              child: _rows.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          context.t(LocaleKeys.productionBatchTableEmpty),
                          style: typo.bodySmall.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < _rows.length; i++) ...[
                            _buildRow(context, i, _rows[i], global),
                            const SizedBox(height: RevericSpacing.sm),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        RevericButton.text(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.commonSave),
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }

  Widget _buildRow(
    BuildContext context,
    int index,
    _RowDraft row,
    bool globalCoverage,
  ) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final refs = row.refs[_referenceColumnId] ?? const <String>[];
    final status = switch (row.status) {
      BatchTableRowStatus.pending => (
        context.t(LocaleKeys.productionBatchTableStatusPending),
        colors.textMuted,
      ),
      BatchTableRowStatus.queued => (
        context.t(LocaleKeys.productionBatchTableStatusQueued),
        colors.accent,
      ),
      BatchTableRowStatus.done => (
        context.t(LocaleKeys.productionBatchTableStatusDone),
        colors.accent,
      ),
      BatchTableRowStatus.failed => (
        context.t(LocaleKeys.productionBatchTableStatusFailed),
        colors.error,
      ),
    };
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surfaceDim,
        borderRadius: BorderRadius.circular(RevericRadius.xl),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                context.t(
                  LocaleKeys.productionBatchTableRowIndex,
                  namedArgs: {'n': '${index + 1}'},
                ),
                style: typo.uiSmallSemibold,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: status.$2.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(RevericRadius.small),
                ),
                child: Text(
                  status.$1,
                  style: typo.uiTiny.copyWith(color: status.$2),
                ),
              ),
              if ((row.error ?? '').isNotEmpty) ...[
                const SizedBox(width: RevericSpacing.xs),
                Expanded(
                  child: Text(
                    row.error!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiTiny.copyWith(color: colors.error),
                  ),
                ),
              ] else
                const Spacer(),
              RevericIconButton(
                icon: RevericIcons.delete_outline,
                tooltip: context.t(LocaleKeys.productionBatchTableRemoveRow),
                onPressed: () => _removeRow(index),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.xs),
          RevericTextField(
            fieldKey: ValueKey('batch-table-row-title-$index'),
            controller: row.title,
            label: context.t(LocaleKeys.productionBatchTableRowTitle),
            hintText: context.t(
              LocaleKeys.productionBatchTableRowIndex,
              namedArgs: {'n': '${index + 1}'},
            ),
          ),
          const SizedBox(height: RevericSpacing.xs),
          RevericTextField(
            fieldKey: ValueKey('batch-table-row-prompt-$index'),
            controller: row.prompt,
            label: context.t(LocaleKeys.productionBatchTableRowPrompt),
            hintText: context.t(LocaleKeys.productionBatchTablePromptPlaceholder),
            helperText: globalCoverage
                ? context.t(LocaleKeys.productionBatchTableGlobalCoversRow)
                : null,
            multiline: true,
            minLines: 2,
            maxLines: 3,
          ),
          const SizedBox(height: RevericSpacing.xs),
          Row(
            children: [
              Text(
                context.t(LocaleKeys.productionBatchTableRowRefs),
                style: typo.uiSmall,
              ),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: refs.isEmpty
                    ? Text(
                        context.t(LocaleKeys.productionBatchTableRowRefDefault),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      )
                    : Wrap(
                        spacing: RevericSpacing.xxs,
                        runSpacing: RevericSpacing.xxs,
                        children: [
                          for (final id in refs)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              label: Text(
                                _refNames[id] ?? id,
                                style: typo.uiTiny,
                              ),
                            ),
                        ],
                      ),
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.productionBatchTableRowRefPick),
                size: RevericButtonSize.compact,
                onPressed: () => _pickReference(index),
              ),
              if (refs.isNotEmpty)
                RevericButton.text(
                  label: context.t(LocaleKeys.productionBatchTableRowRefClear),
                  size: RevericButtonSize.compact,
                  onPressed: () => _clearReference(index),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
