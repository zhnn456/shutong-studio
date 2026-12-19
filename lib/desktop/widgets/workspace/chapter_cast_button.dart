// 职责: 章节编辑页的「本章出场」轻量入口 — 平时不占位，点开浮层看本章谁出场
// 关联文件:
//   lib/shared/services/chapter_cast.dart
//   lib/desktop/widgets/workspace/chapter_editor.dart
//   lib/shared/theme/reveric_icons.dart
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/workspace.json
// 遵循的 Rules: .agents/rules/design-system.md, .agents/rules/i18n.md
//
// 设计取舍：章纲六项里已经有「出场人物」，写作区不再常驻一条人物卡列表
// （正文之前本来就要留给人）。这里只留一个按钮：
//   · 章纲/正文里一个人名都没对到 → 整个按钮不渲染，零占位；
//   · 有命中 → 一行小按钮「本章出场 N」；
//   · 章纲写了、正文还没写到的角色 → 按钮旁挂一个浅色数字，提示可能漏人。
// 点开才是明细，明细只读，不写库。
import 'package:flutter/material.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/character_profile.dart';
import '../../../shared/services/chapter_cast.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/components/reveric_button.dart';

class ChapterCastButton extends StatelessWidget {
  const ChapterCastButton({
    super.key,
    required this.outlineController,
    required this.contentController,
    required this.characters,
  });

  final TextEditingController outlineController;
  final TextEditingController contentController;
  final List<CharacterProfile> characters;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return ListenableBuilder(
      listenable: Listenable.merge([outlineController, contentController]),
      builder: (context, _) {
        final hits = scanTextCast(
          outline: outlineController.text,
          content: contentController.text,
          characters: characters,
        );
        if (hits.isEmpty) {
          // 没有任何名字对到人物卡时不占位：写作区优先留给正文。
          return const SizedBox.shrink();
        }
        final missingInBody = hits.where((hit) => !hit.appearsInBody).length;

        return Align(
          alignment: Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (missingInBody > 0)
                Padding(
                  padding: const EdgeInsets.only(right: RevericSpacing.xs),
                  child: Tooltip(
                    message: context.t(
                      LocaleKeys.workspaceChapterCastOutlineOnly,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(RevericRadius.x2l),
                      ),
                      child: Text(
                        '$missingInBody',
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      ),
                    ),
                  ),
                ),
              RevericButton.text(
                label:
                    '${context.t(LocaleKeys.workspaceChapterCastTitle)} '
                    '${hits.length}',
                icon: RevericIcons.groups_rounded,
                size: RevericButtonSize.compact,
                onPressed: () => _showCastDialog(context, hits),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showCastDialog(
    BuildContext context,
    List<ChapterCastHit> hits,
  ) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final bodyLabel = context.t(LocaleKeys.workspaceChapterCastBody);
    final outlineLabel = context.t(LocaleKeys.workspaceChapterCastOutline);
    final missingLabel = context.t(LocaleKeys.workspaceChapterCastOutlineOnly);

    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.t(LocaleKeys.workspaceChapterCastTitle)),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final hit in hits)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: RevericSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          hit.characterName,
                          style: typo.body.copyWith(
                            color: hit.appearsInBody
                                ? colors.textPrimary
                                : colors.textMuted,
                          ),
                        ),
                      ),
                      Text(
                        hit.appearsInBody
                            ? '$bodyLabel ${hit.contentMentions} · '
                                  '$outlineLabel ${hit.outlineMentions}'
                            : '$outlineLabel ${hit.outlineMentions} · '
                                  '$missingLabel',
                        style: typo.uiSmall.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.t(LocaleKeys.commonClose)),
          ),
        ],
      ),
    );
  }
}
