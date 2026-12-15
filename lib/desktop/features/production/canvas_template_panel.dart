// 职责: 制作画布的工作流模板面板 —— 套用内置/自存模板，或把当前画布存成模板。
// 关联文件:
//   lib/shared/services/production/canvas_template_service.dart
//   lib/shared/models/production/canvas_template.dart
//   lib/shared/models/production/canvas_template_presets.dart
//   lib/desktop/features/production/canvas_controls.dart
//   assets/translations/zh-CN/production.json
//   assets/translations/en/production.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'package:flutter/material.dart';

import '../../../../shared/components/reveric_button.dart';
import '../../../../shared/components/reveric_dialog.dart';
import '../../../../shared/components/reveric_icon_button.dart';
import '../../../../shared/components/reveric_text_field.dart';
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/models/production/canvas_template.dart';
import '../../../../shared/services/production/canvas_service.dart';
import '../../../../shared/services/production/canvas_template_service.dart';
import '../../../../shared/theme/theme.dart';
import '../../../../shared/widgets/confirm_dialog.dart';

/// 打开模板面板。
Future<void> openCanvasTemplatePanel(
  BuildContext context, {
  required ProductionCanvasService service,
  required String canvasId,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => CanvasTemplatePanel(service: service, canvasId: canvasId),
);

enum _TemplateMode { apply, save }

/// 模板面板。两个页签：套用模板 / 存为模板。
class CanvasTemplatePanel extends StatefulWidget {
  const CanvasTemplatePanel({
    super.key,
    required this.service,
    required this.canvasId,
  });

  final ProductionCanvasService service;
  final String canvasId;

  @override
  State<CanvasTemplatePanel> createState() => _CanvasTemplatePanelState();
}

class _CanvasTemplatePanelState extends State<CanvasTemplatePanel> {
  static const _placeholderLabels = <String, String>{
    '主角': LocaleKeys.productionTemplatePlaceholderHero,
    '配角': LocaleKeys.productionTemplatePlaceholderRival,
    '场景': LocaleKeys.productionTemplatePlaceholderScene,
    '道具': LocaleKeys.productionTemplatePlaceholderProp,
    '情绪': LocaleKeys.productionTemplatePlaceholderMood,
  };

  CanvasTemplateService get _templates => CanvasTemplateService();

  var _mode = _TemplateMode.apply;
  var _loading = true;
  var _busy = false;
  String? _message;
  var _entries = <CanvasTemplateEntry>[];
  CanvasTemplateEntry? _selected;

  final _placeholders = {
    for (final key in CanvasTemplateService.placeholderKeys)
      key: TextEditingController(),
  };
  final _name = TextEditingController();
  final _description = TextEditingController();
  var _genre = CanvasTemplateGenre.general;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    for (final controller in _placeholders.values) {
      controller.dispose();
    }
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final entries = await _templates.list();
    if (!mounted) {
      return;
    }
    setState(() {
      _entries = entries;
      _loading = false;
      if (_selected != null) {
        final still = entries.where((entry) => entry.id == _selected!.id);
        _selected = still.isEmpty ? null : still.first;
      }
    });
  }

  Future<void> _apply() async {
    final entry = _selected;
    if (entry == null) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _templates.instantiate(
        entry: entry,
        canvas: widget.service,
        canvasId: widget.canvasId,
        placeholders: {
          for (final item in _placeholders.entries)
            item.key: item.value.text,
        },
      );
      if (!mounted) {
        return;
      }
      // 套用结果由画布内容流自然刷新；面板使命完成即关闭，避免挡住新节点。
      Navigator.of(context).pop();
    } on CanvasTemplateException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = _exceptionText(error);
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '$error';
        });
      }
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(
        () => _message = context.t(LocaleKeys.productionTemplateNameRequired),
      );
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final entry = await _templates.capture(
        canvas: widget.service,
        canvasId: widget.canvasId,
        name: name,
        description: _description.text,
        genre: _genre,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _mode = _TemplateMode.apply;
        _selected = entry;
        _message = context.t(LocaleKeys.productionTemplateSaved);
        _name.clear();
        _description.clear();
        _genre = CanvasTemplateGenre.general;
      });
      await _reload();
    } on CanvasTemplateException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = _exceptionText(error);
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '$error';
        });
      }
    }
  }

  Future<void> _delete(CanvasTemplateEntry entry) async {
    final confirmed = await showConfirmDialog(
      context,
      title: context.t(LocaleKeys.productionTemplateDeleteTitle),
      message: context
          .t(LocaleKeys.productionTemplateDeleteConfirm)
          .replaceAll('{name}', entry.name),
    );
    if (!confirmed || !mounted) {
      return;
    }
    await _templates.delete(entry);
    if (!mounted) {
      return;
    }
    if (_selected?.id == entry.id) {
      setState(() => _selected = null);
    }
    await _reload();
  }

  String _exceptionText(CanvasTemplateException error) {
    return switch (error.code) {
      'name_required' => context.t(LocaleKeys.productionTemplateNameRequired),
      'empty_canvas' => context.t(LocaleKeys.productionTemplateEmptyCanvas),
      'template_unreadable' => context.t(
        LocaleKeys.productionTemplateUnreadable,
      ),
      _ => error.toString(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return RevericDialog.panel(
      title: Text(context.t(LocaleKeys.productionTemplateTitle)),
      width: 620,
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _ModeButton(
                  label: context.t(LocaleKeys.productionTemplateApply),
                  selected: _mode == _TemplateMode.apply,
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _mode = _TemplateMode.apply;
                          _message = null;
                        }),
                ),
                const SizedBox(width: RevericSpacing.sm),
                _ModeButton(
                  label: context.t(LocaleKeys.productionTemplateSave),
                  selected: _mode == _TemplateMode.save,
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _mode = _TemplateMode.save;
                          _message = null;
                        }),
                ),
              ],
            ),
            const SizedBox(height: RevericSpacing.lg),
            if (_mode == _TemplateMode.apply)
              _buildApply(context, colors, typo)
            else
              _buildSave(context),
            if (_message != null) ...[
              const SizedBox(height: RevericSpacing.md),
              Text(
                _message!,
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
            ],
          ],
        ),
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (_mode == _TemplateMode.apply)
          RevericButton.primary(
            label: context.t(LocaleKeys.productionTemplateApplyAction),
            loading: _busy,
            onPressed: _busy || _selected == null ? null : _apply,
          )
        else
          RevericButton.primary(
            label: context.t(LocaleKeys.productionTemplateSaveAction),
            loading: _busy,
            onPressed: _busy ? null : _save,
          ),
      ],
    );
  }

  Widget _buildApply(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 220,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _entries.isEmpty
              ? Center(
                  child: Text(
                    context.t(LocaleKeys.productionTemplateEmptyList),
                    style: typo.uiSmall.copyWith(color: colors.textMuted),
                  ),
                )
              : ListView.separated(
                  itemCount: _entries.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: RevericSpacing.xs),
                  itemBuilder: (context, index) {
                    final entry = _entries[index];
                    return _TemplateRow(
                      entry: entry,
                      selected: _selected?.id == entry.id,
                      onTap: _busy
                          ? null
                          : () => setState(() {
                              _selected = entry;
                              _message = null;
                            }),
                      onDelete: entry.builtIn || _busy
                          ? null
                          : () => _delete(entry),
                    );
                  },
                ),
        ),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.productionTemplatePlaceholderTitle),
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: RevericSpacing.sm),
        for (final entry in _placeholderLabels.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
            child: RevericTextField(
              controller: _placeholders[entry.key],
              label: context.t(entry.value),
              enabled: !_busy,
            ),
          ),
      ],
    );
  }

  Widget _buildSave(BuildContext context) {
    final typo = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RevericTextField(
          controller: _name,
          autofocus: true,
          label: context.t(LocaleKeys.productionTemplateNameHint),
          enabled: !_busy,
        ),
        const SizedBox(height: RevericSpacing.md),
        RevericTextField(
          controller: _description,
          label: context.t(LocaleKeys.productionTemplateDescriptionHint),
          multiline: true,
          minLines: 2,
          maxLines: 3,
          enabled: !_busy,
        ),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.productionTemplateGenre),
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: RevericSpacing.sm),
        Wrap(
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.sm,
          children: [
            for (final genre in CanvasTemplateGenre.values)
              _ModeButton(
                label: genre.label,
                selected: _genre == genre,
                onPressed: _busy ? null : () => setState(() => _genre = genre),
              ),
          ],
        ),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.productionTemplateSaveHint),
          style: typo.uiSmall.copyWith(color: colors.textMuted),
        ),
      ],
    );
  }
}

/// 模板列表的一行。
class _TemplateRow extends StatelessWidget {
  const _TemplateRow({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.onDelete,
  });

  final CanvasTemplateEntry entry;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(RevericRadius.xl),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.md,
          vertical: RevericSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: selected ? colors.selected : colors.canvas,
          borderRadius: BorderRadius.circular(RevericRadius.xl),
          border: Border.all(
            color: selected ? colors.accent : colors.borderSubtle,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiSemibold.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      if (entry.builtIn)
                        Text(
                          context.t(LocaleKeys.productionTemplateBuiltinTag),
                          style: typo.uiSmall.copyWith(color: colors.accent),
                        ),
                      const SizedBox(width: RevericSpacing.sm),
                      Text(
                        entry.genre.label,
                        style: typo.uiSmall.copyWith(color: colors.textSubtle),
                      ),
                    ],
                  ),
                  if (entry.description.isNotEmpty) ...[
                    const SizedBox(height: RevericSpacing.xs),
                    Text(
                      entry.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                    ),
                  ],
                  const SizedBox(height: RevericSpacing.xs),
                  Text(
                    context
                        .t(LocaleKeys.productionTemplateNodeCount)
                        .replaceAll('{count}', '${entry.nodeCount}'),
                    style: typo.uiSmall.copyWith(color: colors.textSubtle),
                  ),
                ],
              ),
            ),
            if (onDelete != null)
              RevericIconButton(
                icon: RevericIcons.delete_outline,
                tooltip: context.t(LocaleKeys.commonDelete),
                onPressed: onDelete,
              ),
          ],
        ),
      ),
    );
  }
}

/// 面板里的胶囊切换按钮：选中即主色描边 + 淡底。
class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(RevericRadius.capsule),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.md,
          vertical: RevericSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: selected ? colors.selected : Colors.transparent,
          borderRadius: BorderRadius.circular(RevericRadius.capsule),
          border: Border.all(
            color: selected ? colors.accent : colors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: typo.uiSmall.copyWith(
            color: selected ? colors.accent : colors.textMuted,
          ),
        ),
      ),
    );
  }
}
