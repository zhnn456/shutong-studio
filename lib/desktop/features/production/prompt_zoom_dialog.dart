// 职责: 提示词放大编辑器 — 独立大窗口编辑提示词，支持上下方向键与按钮缩放字号。
// 关联文件:
//   lib/desktop/features/production/prompt_controller.dart
//   lib/desktop/features/production/prompt_field.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';
import 'prompt_controller.dart';

Future<void> showProductionPromptZoomDialog(
  BuildContext context,
  ProductionPromptController controller,
) => showRevericDialog<void>(
  context: context,
  builder: (_) => _PromptZoomDialog(controller: controller),
);

class _PromptZoomDialog extends StatefulWidget {
  const _PromptZoomDialog({required this.controller});
  final ProductionPromptController controller;

  @override
  State<_PromptZoomDialog> createState() => _PromptZoomDialogState();
}

class _PromptZoomDialogState extends State<_PromptZoomDialog> {
  static const double _minScale = 0.8;
  static const double _maxScale = 2.4;
  double _scale = 1.2;

  void _zoom(double delta) {
    setState(() {
      _scale = (_scale + delta).clamp(_minScale, _maxScale);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final baseFont = typo.bodySmall.fontSize ?? 14;
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
            HardwareKeyboard.instance.isControlPressed) {
          _zoom(0.1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
            HardwareKeyboard.instance.isControlPressed) {
          _zoom(-0.1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: RevericDialog(
        title: context.t(LocaleKeys.productionPromptZoom),
        width: 760,
        content: SizedBox(
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RevericButton.text(
                    label: context.t(LocaleKeys.productionPromptZoomOut),
                    onPressed: () => _zoom(-0.1),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Text(
                    '${(_scale * 100).round()}%',
                    style: typo.uiTiny.copyWith(color: colors.textSubtle),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  RevericButton.text(
                    label: context.t(LocaleKeys.productionPromptZoomIn),
                    onPressed: () => _zoom(0.1),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  autofocus: true,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: typo.bodySmall.copyWith(
                    fontSize: baseFont * _scale,
                    height: 1.6,
                    color: colors.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          RevericButton.text(
            label: context.t(LocaleKeys.commonClose),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
