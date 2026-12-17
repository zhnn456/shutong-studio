// 职责: 把更新清单中的结构化要点或 Markdown 纯文本渲染成用户可读的更新说明。
// 关联文件:
//   lib/shared/services/update/models.dart
//   lib/shared/widgets/settings/about_settings_section.dart
import 'package:flutter/material.dart';

import '../../services/update/models.dart';
import '../../theme/theme.dart';

/// 升级前的更新内容列表。优先使用结构化 highlights；
/// 旧清单只有 release_notes/notes 时，按简单 Markdown 行解析。
class UpdateReleaseNotesView extends StatelessWidget {
  const UpdateReleaseNotesView({
    super.key,
    required this.info,
    this.maxHeight = 220,
  });

  final UpdateInfo info;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final entries = _entries(context);
    if (entries.isEmpty) return const SizedBox.shrink();

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Scrollbar(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.only(right: RevericSpacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < entries.length; index++) ...[
                if (index > 0) const SizedBox(height: RevericSpacing.sm),
                entries[index],
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _entries(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final items = <Widget>[];

    if (info.highlights.isNotEmpty) {
      for (final item in info.highlights) {
        items.add(_BulletLine(text: item, colors: colors, typo: typo));
      }
      return items;
    }

    final raw = info.releaseNotes?.trim() ?? '';
    if (raw.isEmpty) return items;

    for (final originalLine in raw.split(RegExp(r'\r?\n'))) {
      final line = originalLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      final bulletMatch = RegExp(r'^[-*+]\s+(.+)$').firstMatch(line);
      if (bulletMatch != null) {
        items.add(
          _BulletLine(
            text: bulletMatch.group(1)!.trim(),
            colors: colors,
            typo: typo,
          ),
        );
      } else {
        items.add(
          Text(
            line,
            style: typo.uiSmall.copyWith(
              color: colors.textSecondary,
              height: 1.55,
            ),
          ),
        );
      }
    }
    return items;
  }
}

class _BulletLine extends StatelessWidget {
  const _BulletLine({
    required this.text,
    required this.colors,
    required this.typo,
  });

  final String text;
  final RevericColors colors;
  final RevericTypography typo;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(
            Icons.check,
            size: 13,
            color: colors.accent,
          ),
        ),
        const SizedBox(width: RevericSpacing.sm),
        Expanded(
          child: Text(
            text,
            style: typo.uiSmall.copyWith(
              color: colors.textSecondary,
              height: 1.55,
            ),
          ),
        ),
      ],
    );
  }
}
