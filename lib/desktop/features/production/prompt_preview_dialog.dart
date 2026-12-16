// 职责: 展示画布节点本次生成实际会发出的最终提示词（含风格与参考图编号），并支持一键复制。
// 关联文件:
//   lib/desktop/features/production/prompt_preview_button.dart
//   lib/shared/component/reveric_dialog.dart
//   lib/shared/components/reveric_button.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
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

/// 只读展示最终提示词；复制走系统剪贴板，内容与本次生成完全一致。
Future<void> showProductionPromptPreview(
  BuildContext context, {
  required String prompt,
  VoidCallback? onOptimize,
}) => showRevericDialog<void>(
  context: context,
  builder: (dialogContext) => ProductionPromptPreviewDialog(
    prompt: prompt,
    onOptimize: onOptimize,
  ),
);

class ProductionPromptPreviewDialog extends StatelessWidget {
  const ProductionPromptPreviewDialog({
    super.key,
    required this.prompt,
    this.onOptimize,
  });

  final String prompt;

  /// 从预览回到编辑并打开 AI 提示词优化；不提供时不显示按钮。
  final VoidCallback? onOptimize;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final text = prompt.trim();
    return RevericDialog(
      title: context.t(LocaleKeys.productionPromptPreviewTitle),
      leading: RevericIcon(
        RevericIcons.description_outlined,
        size: RevericSizes.iconButtonIconSize,
        color: colors.textSecondary,
      ),
      content: text.isEmpty
          ? Text(
              context.t(LocaleKeys.productionPromptPreviewEmpty),
              style: typo.ui.copyWith(
                color: colors.textSecondary,
                height: typo.bodySmall.height,
              ),
            )
          : Container(
              width: 460,
              constraints: const BoxConstraints(maxHeight: 320),
              padding: const EdgeInsets.all(RevericSpacing.md),
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(RevericRadius.large),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  text,
                  style: typo.ui.copyWith(
                    color: colors.textPrimary,
                    height: typo.bodySmall.height,
                  ),
                ),
              ),
            ),
      actions: [
        if (onOptimize != null)
          RevericButton.secondary(
            label: context.t(LocaleKeys.productionPromptAssistant),
            icon: RevericIcons.auto_awesome,
            onPressed: () {
              Navigator.of(context).pop();
              onOptimize!();
            },
          ),
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.commonCopy),
          icon: RevericIcons.copy_rounded,
          onPressed: text.isEmpty
              ? null
              : () async {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  await Clipboard.setData(ClipboardData(text: text));
                  if (!context.mounted) {
                    return;
                  }
                  final copied = context.t(LocaleKeys.commonCopied);
                  Navigator.of(context).pop();
                  messenger?.showSnackBar(
                    SnackBar(content: Text(copied)),
                  );
                },
        ),
      ],
    );
  }
}
