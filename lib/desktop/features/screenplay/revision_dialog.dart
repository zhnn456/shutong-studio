// 职责: 单集剧本版本快照管理与 LCS 差异对比弹窗。
// 关联文件:
//   lib/shared/services/screenplay_snapshot_service.dart
//   lib/shared/services/screenplay_export_import_service.dart
//   lib/shared/models/screenplay_document.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/screenplay_document.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/services/screenplay_export_import_service.dart';
import '../../../shared/services/screenplay_snapshot_service.dart';
import '../../../shared/theme/theme.dart';

Future<void> showScreenplayRevisionDialog(
  BuildContext context, {
  required String databasePath,
  required ScreenplayDocument document,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: SizedBox(
      width: 780,
      height: 580,
      child: _ScreenplayRevisionPanel(
        databasePath: databasePath,
        document: document,
      ),
    ),
  ),
);

class _ScreenplayRevisionPanel extends ConsumerStatefulWidget {
  const _ScreenplayRevisionPanel({
    required this.databasePath,
    required this.document,
  });

  final String databasePath;
  final ScreenplayDocument document;

  @override
  ConsumerState<_ScreenplayRevisionPanel> createState() =>
      _ScreenplayRevisionPanelState();
}

class _ScreenplayRevisionPanelState
    extends ConsumerState<_ScreenplayRevisionPanel> {
  final _labelController = TextEditingController();
  List<ScreenplaySnapshot> _snapshots = const [];
  List<String> _currentLines = const [];
  ScreenplaySnapshot? _selected;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath));
    final snapshotService = ScreenplaySnapshotService(
      ref.read(appDatabaseProvider),
    );
    final ioService = ScreenplayExportImportService(
      database: db,
      screenplayService: ref.read(
        screenplayServiceProvider(widget.databasePath),
      ),
      contentService: ref.read(novelContentServiceProvider(widget.databasePath)),
      locationsService: ref.read(locationsServiceProvider(widget.databasePath)),
    );
    final charNames = await ioService.loadCharacterNames();
    final locNames = await ioService.loadLocationNames();
    final snapshots = await snapshotService.listSnapshots(
      widget.document.episodeId,
    );
    final currentLines = ScreenplaySnapshotService.documentToLines(
      widget.document,
      characterNames: charNames,
      locationNames: locNames,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _snapshots = snapshots;
      _currentLines = currentLines;
      _selected ??= snapshots.firstOrNull;
      _loading = false;
    });
  }

  Future<void> _saveSnapshot() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      final db = ref.read(novelContentDatabaseProvider(widget.databasePath));
      final snapshotService = ScreenplaySnapshotService(
        ref.read(appDatabaseProvider),
      );
      final ioService = ScreenplayExportImportService(
        database: db,
        screenplayService: ref.read(
          screenplayServiceProvider(widget.databasePath),
        ),
        contentService: ref.read(
          novelContentServiceProvider(widget.databasePath),
        ),
        locationsService: ref.read(
          locationsServiceProvider(widget.databasePath),
        ),
      );
      final charNames = await ioService.loadCharacterNames();
      final locNames = await ioService.loadLocationNames();
      final created = await snapshotService.saveSnapshot(
        document: widget.document,
        label: _labelController.text,
        characterNames: charNames,
        locationNames: locNames,
      );
      _labelController.clear();
      if (!mounted) {
        return;
      }
      setState(() {
        _snapshots = [created, ..._snapshots];
        _selected = created;
      });
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _restoreSnapshot(ScreenplaySnapshot snapshot) async {
    if (_saving || snapshot.elements.isEmpty) {
      return;
    }
    setState(() => _saving = true);
    try {
      final snapshotService = ScreenplaySnapshotService(
        ref.read(appDatabaseProvider),
      );
      final count = await snapshotService.restoreSnapshot(
        screenplayService: ref.read(
          screenplayServiceProvider(widget.databasePath),
        ),
        currentDocument: widget.document,
        snapshot: snapshot,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              LocaleKeys.screenplayRevisionRestored,
              namedArgs: {'count': '$count'},
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _deleteSnapshot(ScreenplaySnapshot snapshot) async {
    await ScreenplaySnapshotService(
      ref.read(appDatabaseProvider),
    ).deleteSnapshot(widget.document.episodeId, snapshot.id);
    if (!mounted) {
      return;
    }
    setState(() {
      _snapshots = _snapshots.where((s) => s.id != snapshot.id).toList();
      if (_selected?.id == snapshot.id) {
        _selected = _snapshots.firstOrNull;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final selected = _selected;
    final diff = selected == null
        ? const <ScreenplayDiffLine>[]
        : ScreenplaySnapshotService.computeLineDiff(
            selected.lines,
            _currentLines,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.x3l,
            RevericSpacing.xl,
            RevericSpacing.md,
            RevericSpacing.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.screenplayRevisionTitle),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
              ),
              SizedBox(
                width: 180,
                child: RevericTextField(
                  controller: _labelController,
                  hintText: context.t(LocaleKeys.screenplayRevisionLabelHint),
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              RevericButton.primary(
                size: RevericButtonSize.compact,
                label: context.t(LocaleKeys.screenplayRevisionSave),
                onPressed: _saving ? null : _saveSnapshot,
              ),
              if (selected != null && selected.elements.isNotEmpty) ...[
                const SizedBox(width: RevericSpacing.xs),
                RevericButton.secondary(
                  size: RevericButtonSize.compact,
                  label: context.t(LocaleKeys.screenplayRevisionRestore),
                  onPressed: _saving ? null : () => _restoreSnapshot(selected),
                ),
              ],
              const SizedBox(width: RevericSpacing.sm),
              IconButton(
                icon: Icon(Icons.close, size: 18, color: colors.textSecondary),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: colors.borderSubtle),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _snapshots.isEmpty
              ? Center(
                  child: Text(
                    context.t(LocaleKeys.screenplayRevisionEmpty),
                    style: typo.bodySmall.copyWith(color: colors.textMuted),
                  ),
                )
              : Row(
                  children: [
                    SizedBox(
                      width: 220,
                      child: ListView.builder(
                        itemCount: _snapshots.length,
                        itemBuilder: (context, index) {
                          final item = _snapshots[index];
                          final active = item.id == selected?.id;
                          return ListTile(
                            dense: true,
                            selected: active,
                            title: Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typo.uiSmallSemibold,
                            ),
                            subtitle: Text(
                              '${item.sceneCount} 场 · ${item.wordCount} 字',
                              style: typo.uiTiny.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                            trailing: IconButton(
                              icon: Icon(
                                Icons.delete_outline,
                                size: 15,
                                color: colors.textMuted,
                              ),
                              onPressed: () => _deleteSnapshot(item),
                            ),
                            onTap: () => setState(() => _selected = item),
                          );
                        },
                      ),
                    ),
                    VerticalDivider(width: 1, color: colors.borderSubtle),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.all(RevericSpacing.lg),
                        itemCount: diff.length,
                        itemBuilder: (context, index) {
                          final line = diff[index];
                          final (prefix, bg, fg) = switch (line.kind) {
                            ScreenplayDiffKind.added => (
                              '+ ',
                              colors.success.withValues(alpha: 0.12),
                              colors.success,
                            ),
                            ScreenplayDiffKind.removed => (
                              '- ',
                              colors.error.withValues(alpha: 0.12),
                              colors.error,
                            ),
                            ScreenplayDiffKind.equal => (
                              '  ',
                              Colors.transparent,
                              colors.textSecondary,
                            ),
                          };
                          return Container(
                            color: bg,
                            padding: const EdgeInsets.symmetric(
                              horizontal: RevericSpacing.xs,
                              vertical: 1,
                            ),
                            child: SelectableText(
                              '$prefix${line.text}',
                              style: typo.bodySmall.copyWith(
                                color: fg,
                                fontFamily: 'monospace',
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
