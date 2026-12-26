// 职责: 提供剧本人物与景地的全局改名重构弹窗，同步更新档案名与全剧正文中的提及。
// 关联文件:
//   lib/shared/services/screenplay_refactor_service.dart
//   lib/shared/providers/maps_providers.dart
//   lib/shared/providers/novel_providers.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_text_field.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/screenplay_refactor_service.dart';
import '../../../shared/theme/theme.dart';

Future<void> showScreenplayRefactorDialog(
  BuildContext context, {
  required String databasePath,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: SizedBox(
      width: 460,
      child: _ScreenplayRefactorPanel(databasePath: databasePath),
    ),
  ),
);

enum _RefactorTargetKind { character, location }

class _ScreenplayRefactorPanel extends ConsumerStatefulWidget {
  const _ScreenplayRefactorPanel({required this.databasePath});

  final String databasePath;

  @override
  ConsumerState<_ScreenplayRefactorPanel> createState() =>
      _ScreenplayRefactorPanelState();
}

class _ScreenplayRefactorPanelState
    extends ConsumerState<_ScreenplayRefactorPanel> {
  final _newNameController = TextEditingController();
  _RefactorTargetKind _kind = _RefactorTargetKind.character;
  String? _selectedId;
  bool _saving = false;

  @override
  void dispose() {
    _newNameController.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final targetId = _selectedId;
    final newName = _newNameController.text.trim();
    if (targetId == null || newName.isEmpty || _saving) {
      return;
    }
    setState(() => _saving = true);
    try {
      final db = ref.read(novelContentDatabaseProvider(widget.databasePath));
      final service = ScreenplayRefactorService(db);
      final result = _kind == _RefactorTargetKind.character
          ? await service.renameCharacterGlobally(
              characterId: targetId,
              newName: newName,
            )
          : await service.renameLocationGlobally(
              locationId: targetId,
              newName: newName,
            );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              LocaleKeys.screenplayRefactorDone,
              namedArgs: {'count': '${result.updatedElements}'},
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

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final characters =
        ref.watch(characterProfilesProvider(widget.databasePath)).value ??
        const [];
    final locations =
        ref.watch(locationsProvider(widget.databasePath)).value ?? const [];

    final items = _kind == _RefactorTargetKind.character
        ? [for (final c in characters) (id: c.id, name: c.name)]
        : [for (final l in locations) (id: l.id, name: l.name)];

    final effectiveId = items.any((item) => item.id == _selectedId)
        ? _selectedId
        : items.firstOrNull?.id;
    if (effectiveId != _selectedId) {
      _selectedId = effectiveId;
    }

    return Padding(
      padding: const EdgeInsets.all(RevericSpacing.x3l),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(LocaleKeys.screenplayRefactorTitle),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, size: 18, color: colors.textSecondary),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.xs),
          Text(
            context.t(LocaleKeys.screenplayRefactorSubtitle),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.lg),
          Row(
            children: [
              ChoiceChip(
                label: Text(context.t(LocaleKeys.screenplayCharacters)),
                selected: _kind == _RefactorTargetKind.character,
                onSelected: (_) => setState(() {
                  _kind = _RefactorTargetKind.character;
                  _selectedId = null;
                }),
              ),
              const SizedBox(width: RevericSpacing.sm),
              ChoiceChip(
                label: Text(context.t(LocaleKeys.screenplayLocations)),
                selected: _kind == _RefactorTargetKind.location,
                onSelected: (_) => setState(() {
                  _kind = _RefactorTargetKind.location;
                  _selectedId = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          DropdownButtonFormField<String>(
            key: ValueKey('refactor_${_kind.name}_$effectiveId'),
            initialValue: effectiveId,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              isDense: true,
              labelText: _kind == _RefactorTargetKind.character
                  ? context.t(LocaleKeys.screenplayCharacterName)
                  : context.t(LocaleKeys.screenplayLocationName),
            ),
            items: [
              for (final item in items)
                DropdownMenuItem(value: item.id, child: Text(item.name)),
            ],
            onChanged: (value) => setState(() => _selectedId = value),
          ),
          const SizedBox(height: RevericSpacing.md),
          RevericTextField(
            controller: _newNameController,
            hintText: context.t(LocaleKeys.screenplayRefactorNewNameHint),
          ),
          const SizedBox(height: RevericSpacing.xl),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              RevericButton.secondary(
                label: context.t(LocaleKeys.commonCancel),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: RevericSpacing.sm),
              RevericButton.primary(
                label: context.t(LocaleKeys.screenplayRefactorApply),
                onPressed: _saving || effectiveId == null ? null : _apply,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
