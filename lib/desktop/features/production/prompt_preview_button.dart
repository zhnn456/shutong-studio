// 职责: 画布输入框底栏的「查看最终提示词」入口，点击后编译各节点当前草稿并只读展示。
// 关联文件:
//   lib/desktop/features/production/prompt_preview_dialog.dart
//   lib/desktop/features/production/popover.dart
//   lib/desktop/features/production/support.dart
//   lib/shared/localization/locale_keys.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';
import 'popover.dart';
import 'prompt_preview_dialog.dart';
import 'support.dart';

/// [load] 返回 null 表示这次不值得展示（例如草稿没保存成功），错误由它自己报。
class ProductionPromptPreviewButton extends HookWidget {
  const ProductionPromptPreviewButton({super.key, required this.load});

  final Future<String?> Function() load;

  @override
  Widget build(BuildContext context) {
    final busy = useState(false);
    return ProductionToolButton(
      icon: RevericIcons.description_outlined,
      tooltip: context.t(LocaleKeys.productionPromptPreviewTitle),
      onTap: busy.value
          ? null
          : () => productionRun(context, () async {
              busy.value = true;
              try {
                final prompt = await load();
                if (!context.mounted || prompt == null) {
                  return;
                }
                await showProductionPromptPreview(context, prompt: prompt);
              } finally {
                if (context.mounted) {
                  busy.value = false;
                }
              }
            }),
    );
  }
}
