// 职责: 在画布 composer 的输入格下面，说明某条参考素材为什么不符合当前模型，并给出能一键修好的动作。
// 关联文件:
//   lib/shared/services/production/reference_guard.dart（问题从哪来、带什么数字）
//   lib/desktop/features/production/composer.dart（在哪渲染、裁剪动作接哪）
//   lib/desktop/features/production/support.dart（productionRole 的用途名）
import 'package:flutter/material.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/reference_guard.dart';
import '../../../shared/theme/theme.dart';
import 'support.dart';

/// 一行：警告图标 +「哪个素材、哪里不对、差多少」+ 能一键修好的动作。
class ProductionReferenceIssueLine extends StatelessWidget {
  const ProductionReferenceIssueLine({
    super.key,
    required this.issue,
    this.onFix,
  });

  final ReferenceIssue issue;

  /// 可裁剪时由调用方提供；为空说明只能换素材，不给按钮。
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final args = <String, String>{
      'role': productionRole(context, issue.role),
      'actual': issue.actual ?? '—',
      'limit': issue.limit ?? '—',
    };
    final text = switch (issue.kind) {
      ReferenceIssueKind.unsupportedKind => context.t(
        LocaleKeys.productionReferenceUnsupportedKind,
        namedArgs: args,
      ),
      ReferenceIssueKind.count => context.t(
        LocaleKeys.productionReferenceCount,
        namedArgs: args,
      ),
      ReferenceIssueKind.size => context.t(
        LocaleKeys.productionReferenceSize,
        namedArgs: args,
      ),
      ReferenceIssueKind.mimeType => context.t(
        LocaleKeys.productionReferenceMimeType,
        namedArgs: args,
      ),
      ReferenceIssueKind.dimensions => context.t(
        LocaleKeys.productionReferenceDimensions,
        namedArgs: args,
      ),
      ReferenceIssueKind.ratio => context.t(
        LocaleKeys.productionReferenceRatio,
        namedArgs: args,
      ),
      ReferenceIssueKind.duration => context.t(
        issue.limitIsMinimum
            ? LocaleKeys.productionReferenceDurationMin
            : LocaleKeys.productionReferenceDurationMax,
        namedArgs: args,
      ),
      ReferenceIssueKind.frameRate => context.t(
        LocaleKeys.productionReferenceFrameRate,
        namedArgs: args,
      ),
    };
    return Row(
      children: [
        RevericIcon(
          RevericIcons.warning_amber_rounded,
          size: 12,
          color: colors.error,
        ),
        const SizedBox(width: RevericSpacing.xs),
        Flexible(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
        ),
        if (onFix != null) ...[
          const SizedBox(width: RevericSpacing.xs),
          RevericButton.text(
            label: context.t(
              LocaleKeys.productionReferenceTrim,
              namedArgs: {'limit': issue.limit ?? '—'},
            ),
            onPressed: onFix,
            size: RevericButtonSize.compact,
          ),
        ],
      ],
    );
  }
}
