// 职责: 将桌面当前集挂接到共享剧本文档编辑器，提供朗读、体检、快照、AI 润色与导入导出入口。
// 关联文件:
//   lib/shared/widgets/screenplay/document_editor.dart
//   lib/shared/providers/screenplay_workspace_state_provider.dart
//   lib/desktop/features/screenplay/character_picker.dart
//   lib/desktop/features/screenplay/revision_dialog.dart
//   lib/shared/services/screenplay_export_import_service.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/services/initialization/demo_screenplay.dart';
import '../../../shared/services/license_service.dart';
import '../../../shared/services/screenplay_export_import_service.dart';
import '../../../shared/services/screenplay_format_codec.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/ai/inline_rewrite_dialog.dart';
import '../../../shared/widgets/screenplay/document_editor.dart';
import '../../../shared/widgets/screenplay/document_session.dart';
import '../narration/button.dart';
import 'character_picker.dart';
import 'refactor_dialog.dart';
import 'review_dialog.dart';
import 'revision_dialog.dart';

export 'script_status.dart';

class ScreenplayScriptRegion extends HookConsumerWidget {
  const ScreenplayScriptRegion({
    super.key,
    required this.novel,
    required this.registerFlush,
    this.onSendAiPrompt,
  });

  final Novel novel;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final ValueChanged<String>? onSendAiPrompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = novel.contentDatabasePath!;
    final stateProvider = screenplayWorkspaceStateControllerProvider(
      novel.id,
      path,
    );
    final workspace = ref.watch(stateProvider);
    // 正文滚到哪一场，中栏场次列表就跟到哪一场。回调读最新 state 而不是捕获
    // build 时的快照，才能保持稳定 —— 它一变，整棵正文就要重建。
    final onVisibleSceneChanged = useCallback<ValueChanged<String>>((sceneId) {
      final current = ref.read(stateProvider);
      if (current.sceneId == sceneId) {
        return;
      }
      ref
          .read(stateProvider.notifier)
          .update(current.copyWith(sceneId: sceneId));
    }, [stateProvider]);
    final episode = workspace.episodeId;
    if (episode == null) {
      return const SizedBox.shrink();
    }
    final showCraftBar = useState(false);
    final focusCharacterId = useState<String?>(null);
    final showInlineInspections = useState(true);

    ScreenplayExportImportService buildIoService() {
      final db = ref.read(novelContentDatabaseProvider(path));
      return ScreenplayExportImportService(
        database: db,
        screenplayService: ref.read(
          screenplayServiceProvider(path, novelId: novel.id),
        ),
        contentService: ref.read(novelContentServiceProvider(path)),
        locationsService: ref.read(locationsServiceProvider(path)),
      );
    }

    void showUpgradeHint(BuildContext anchorContext, String message) {
      if (!anchorContext.mounted) {
        return;
      }
      ScaffoldMessenger.of(anchorContext).showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 3000),
        ),
      );
    }

    Future<void> exportAs(
      BuildContext anchorContext,
      ScreenplayDocumentSession session,
      ScreenplayExportFormat format,
    ) async {
      final isProExport = switch (format) {
        ScreenplayExportFormat.fdx ||
        ScreenplayExportFormat.printableHtml ||
        ScreenplayExportFormat.productionJson ||
        ScreenplayExportFormat.productionCsv => true,
        _ => false,
      };
      if (isProExport) {
        final license = await LicenseService.load();
        if (!anchorContext.mounted) {
          return;
        }
        if (!license.canExportPro) {
          showUpgradeHint(
            anchorContext,
            '${format.label} 导出为专业版 / 工作室版权益，可在左侧「授权」页面升级解锁。',
          );
          return;
        }
      }
      await session.flush();
      final doc = session.controller.screenplay;
      if (doc == null || !anchorContext.mounted) {
        return;
      }
      final savedPath = await buildIoService().exportDocumentToFile(
        document: doc,
        format: format,
        suggestedBaseName: '${novel.title}_ep',
        title: novel.title,
      );
      if (savedPath != null && anchorContext.mounted) {
        ScaffoldMessenger.of(anchorContext).showSnackBar(
          SnackBar(
            content: Text(
              anchorContext.t(
                LocaleKeys.screenplayExportDone,
                namedArgs: {'path': savedPath},
              ),
            ),
          ),
        );
      }
    }

    Future<void> importFountain(
      BuildContext anchorContext,
      ScreenplayDocumentSession session,
    ) async {
      final doc = session.controller.screenplay;
      if (doc == null) {
        return;
      }
      final io = buildIoService();
      final text = await io.pickFountainText();
      if (text == null || !anchorContext.mounted) {
        return;
      }
      await session.flush();
      final result = await io.importFountainIntoEpisode(
        screenplayId: doc.screenplayId,
        episodeId: doc.episodeId,
        source: text,
      );
      if (anchorContext.mounted) {
        ScaffoldMessenger.of(anchorContext).showSnackBar(
          SnackBar(
            content: Text(
              anchorContext.t(
                LocaleKeys.screenplayImportFountainDone,
                namedArgs: {
                  'scenes': '${result.sceneCount}',
                  'characters': '${result.createdCharacters}',
                  'locations': '${result.createdLocations}',
                },
              ),
            ),
          ),
        );
      }
    }

    void triggerAiRewrite(
      BuildContext anchorContext,
      ScreenplayDocumentSession session,
      String title,
      String instruction,
    ) {
      final send = onSendAiPrompt;
      final controller = session.controller;
      final selected = controller.selectedText().trim();
      final sel = controller.selection;
      final canInlineEdit =
          sel.isValid &&
          controller.value.isNotEmpty &&
          (() {
            final startPos = controller.positionAt(sel.start);
            final endPos = controller.positionAt(sel.end);
            if (startPos.index != endPos.index) {
              return false;
            }
            final el = controller.value[startPos.index];
            return !el.isHeading && el.text.trim().isNotEmpty;
          })();
      if (canInlineEdit) {
        final pos = controller.positionAt(sel.start);
        final el = controller.value[pos.index];
        final targetText = selected.isNotEmpty ? selected : el.text;
        unawaited(() async {
          final result = await showInlineRewriteDialog(
            anchorContext,
            title: title,
            originalText: targetText,
            instruction: instruction,
            allowInsertBelow: false,
            onEscalateToChat: send == null
                ? null
                : () => send(
                    '$instruction\n\n目标范围：选中片段：\n$targetText\n请直接按剧本工具规范写回对应场次元素。',
                  ),
          );
          if (result == null) {
            return;
          }
          final currentIndex = session.indices[el.id];
          if (currentIndex == null ||
              currentIndex < 0 ||
              currentIndex >= controller.value.length) {
            return;
          }
          final currentText = controller.value[currentIndex].text;
          final nextText = selected.isNotEmpty
              ? currentText.replaceFirst(targetText, result.text)
              : result.text;
          controller.edit([
            ...controller.value,
          ]..[currentIndex] = controller.value[currentIndex].copyWith(
            text: nextText,
          ));
        }());
        return;
      }
      if (send == null) {
        return;
      }
      final sceneId =
          workspace.sceneId ?? controller.screenplay?.sceneOrder.firstOrNull;
      final targetScope = selected.isNotEmpty
          ? '选中片段：\n$selected'
          : sceneId != null
          ? '当前场次（scene_id: $sceneId）'
          : '当前集（episode_id: $episode）';
      send('$instruction\n\n目标范围：$targetScope\n请直接按剧本工具规范写回对应场次元素。');
    }

    void showAiRewriteMenu(
      BuildContext buttonContext,
      ScreenplayDocumentSession session,
    ) {
      final box = buttonContext.findRenderObject()! as RenderBox;
      unawaited(
        showRevericContextMenu(
          context: buttonContext,
          position:
              box.localToGlobal(box.size.bottomRight(Offset.zero)) +
              const Offset(0, RevericSpacing.xs),
          anchor: Alignment.topRight,
          minWidth: 190,
          entries: [
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayAiRewriteTighten),
              icon: RevericIcons.edit,
              onTap: () => triggerAiRewrite(
                buttonContext,
                session,
                buttonContext.t(LocaleKeys.screenplayAiRewriteTighten),
                '请把目标范围内的台词压缩为短句（单句尽量不超过15字），去掉解释腔，保留情绪张力。',
              ),
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayAiRewriteSubtext),
              icon: RevericIcons.auto_awesome,
              onTap: () => triggerAiRewrite(
                buttonContext,
                session,
                buttonContext.t(LocaleKeys.screenplayAiRewriteSubtext),
                '请增强目标范围的潜台词与人物冲突，用反问、停顿和动作暗示代替直白说教。',
              ),
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayAiRewriteVisual),
              icon: RevericIcons.movie_outlined,
              onTap: () => triggerAiRewrite(
                buttonContext,
                session,
                buttonContext.t(LocaleKeys.screenplayAiRewriteVisual),
                '请将心理描写和抽象叙述改写为可拍摄的动作与画面元素，保留场次连续性。',
              ),
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayAiRewriteHook),
              icon: RevericIcons.edit_note_outlined,
              onTap: () => triggerAiRewrite(
                buttonContext,
                session,
                buttonContext.t(LocaleKeys.screenplayAiRewriteHook),
                '请强化本场开场钩子与结尾卡点（悬念或反转），让节奏更符合竖屏短剧张力。',
              ),
            ),
          ],
        ),
      );
    }

    Future<void> createFromTemplate(BuildContext anchorContext) async {
      final license = await LicenseService.load();
      if (!anchorContext.mounted) {
        return;
      }
      if (!license.canCloneTemplate) {
        showUpgradeHint(
          anchorContext,
          '「从 20 集短剧模板新建」为专业版 / 工作室版权益，可在左侧「授权」页面升级解锁。',
        );
        return;
      }
      final nameController = TextEditingController(text: '我的新短剧');
      final confirmedName = await showRevericDialog<String>(
        context: anchorContext,
        builder: (dialogContext) => RevericDialog(
          title: '从 20 集短剧模板新建项目',
          content: TextField(
            controller: nameController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '新项目标题',
              hintText: '输入你的短剧名（会保留完整 20 集节奏骨架与人物槽位）',
            ),
            onSubmitted: (v) => Navigator.of(dialogContext).pop(v.trim()),
          ),
          actions: [
            RevericButton.secondary(
              size: RevericButtonSize.compact,
              label: '取消',
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            RevericButton.primary(
              size: RevericButtonSize.compact,
              label: '立即创建',
              onPressed: () =>
                  Navigator.of(dialogContext).pop(nameController.text.trim()),
            ),
          ],
        ),
      );
      nameController.dispose();
      if (confirmedName == null || !anchorContext.mounted) {
        return;
      }
      final appDb = ref.read(appDatabaseProvider);
      await createShortDramaFromTemplate(
        appDb,
        title: confirmedName,
      );
      if (anchorContext.mounted) {
        ScaffoldMessenger.of(anchorContext).showSnackBar(
          SnackBar(
            content: Text(
              '已创建新短剧项目「${confirmedName.isEmpty ? '新短剧项目（基于范本）' : confirmedName}」，可在书架打开开始改写。',
            ),
          ),
        );
      }
    }

    void showMoreToolsMenu(
      BuildContext buttonContext,
      ScreenplayDocumentSession session,
    ) {
      final box = buttonContext.findRenderObject()! as RenderBox;
      unawaited(
        showRevericContextMenu(
          context: buttonContext,
          position:
              box.localToGlobal(box.size.bottomRight(Offset.zero)) +
              const Offset(0, RevericSpacing.xs),
          anchor: Alignment.topRight,
          minWidth: 210,
          entries: [
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayInlineCheckToggle),
              icon: RevericIcons.edit_note_outlined,
              onTap: () => showCraftBar.value = !showCraftBar.value,
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayReviewAction),
              icon: RevericIcons.checklist_rounded,
              onTap: () => unawaited(() async {
                final license = await LicenseService.load();
                if (!buttonContext.mounted) {
                  return;
                }
                if (!license.canUseCraftReview) {
                  showUpgradeHint(
                    buttonContext,
                    '剧本体检与连续性巡检为创作轻享版及以上权益，可在左侧「授权」页面升级解锁。',
                  );
                  return;
                }
                await showScreenplayReviewDialog(
                  buttonContext,
                  databasePath: path,
                  onFixGate: onSendAiPrompt == null
                      ? null
                      : (gate) {
                          onSendAiPrompt!(
                            '剧本体检未通过「${gate.label}」(${gate.id})。\n'
                            '问题详情：${gate.detail}\n'
                            '请定位对应集/场次并给出并执行修复方案。',
                          );
                        },
                );
              }()),
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayRevisionAction),
              icon: RevericIcons.history_outlined,
              onTap: () async {
                await session.flush();
                final doc = session.controller.screenplay;
                if (doc != null && buttonContext.mounted) {
                  await showScreenplayRevisionDialog(
                    buttonContext,
                    databasePath: path,
                    document: doc,
                  );
                }
              },
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayRefactorAction),
              icon: RevericIcons.edit_outlined,
              onTap: () => unawaited(
                showScreenplayRefactorDialog(buttonContext, databasePath: path),
              ),
            ),
            RevericMenuItem(
              label: '从 20 集短剧模板新建',
              icon: RevericIcons.add_rounded,
              onTap: () => unawaited(createFromTemplate(buttonContext)),
            ),
            RevericMenuItem(
              label: buttonContext.t(LocaleKeys.screenplayImportFountainAction),
              icon: RevericIcons.upload_outlined,
              onTap: () => unawaited(importFountain(buttonContext, session)),
            ),
            for (final format in ScreenplayExportFormat.values)
              RevericMenuItem(
                label:
                    '${buttonContext.t(LocaleKeys.screenplayExportAction)} ${format.label}',
                icon: RevericIcons.download_outlined,
                onTap: () => unawaited(exportAs(buttonContext, session, format)),
              ),
          ],
        ),
      );
    }

    return ScreenplayDocumentEditor(
      novel: novel,
      scope: ScreenplayEditorScope(episode, selectedSceneId: workspace.sceneId),
      registerFlush: registerFlush,
      onVisibleSceneChanged: onVisibleSceneChanged,
      focusCharacterId: showCraftBar.value ? focusCharacterId.value : null,
      showInlineInspections: showInlineInspections.value,
      onInlineFixPrompt: onSendAiPrompt,
      subheaderBuilder: !showCraftBar.value
          ? null
          : (context, session) {
              final colors = RevericTheme.colorsOf(context);
              final typo = RevericTheme.typographyOf(context);
              final characters =
                  ref.watch(characterProfilesProvider(path)).value ?? const [];
              final inEpisodeIds = <String>{
                for (final el in session.controller.value)
                  if (el.characterId != null) el.characterId!,
              };
              final visibleChars = characters
                  .where((c) => inEpisodeIds.contains(c.id))
                  .toList();
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.x3l,
                  vertical: RevericSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainer,
                  border: Border(
                    bottom: BorderSide(color: colors.borderSubtle),
                  ),
                ),
                child: Wrap(
                  spacing: RevericSpacing.sm,
                  runSpacing: RevericSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: Text(
                        context.t(LocaleKeys.screenplayFocusAllCharacters),
                        style: typo.uiTiny,
                      ),
                      selected: focusCharacterId.value == null,
                      onSelected: (_) => focusCharacterId.value = null,
                    ),
                    for (final ch in visibleChars)
                      ChoiceChip(
                        label: Text(ch.name, style: typo.uiTiny),
                        selected: focusCharacterId.value == ch.id,
                        onSelected: (_) => focusCharacterId.value =
                            focusCharacterId.value == ch.id ? null : ch.id,
                      ),
                    FilterChip(
                      label: Text(
                        context.t(LocaleKeys.screenplayInlineCheckToggle),
                        style: typo.uiTiny,
                      ),
                      selected: showInlineInspections.value,
                      onSelected: (v) => showInlineInspections.value = v,
                    ),
                    RevericButton.text(
                      size: RevericButtonSize.compact,
                      label: context.t(LocaleKeys.screenplayRefactorAction),
                      icon: RevericIcons.edit_outlined,
                      onPressed: () =>
                          showScreenplayRefactorDialog(context, databasePath: path),
                    ),
                  ],
                ),
              );
            },
      toolbarTrailingBuilder: (context, session) => SizedBox(
        height: 36,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onSendAiPrompt != null) ...[
              Builder(
                builder: (buttonContext) => RevericButton.text(
                  key: const ValueKey('screenplay-ai-rewrite'),
                  size: RevericButtonSize.compact,
                  label: context.t(LocaleKeys.screenplayAiRewriteAction),
                  icon: RevericIcons.auto_awesome,
                  onPressed: () => showAiRewriteMenu(buttonContext, session),
                ),
              ),
              const SizedBox(width: RevericSpacing.xs),
            ],
            NarrationButton(
              workId: novel.id,
              session: session,
              sceneId: workspace.sceneId,
            ),
            const SizedBox(width: RevericSpacing.xs),
            Builder(
              builder: (buttonContext) => RevericIconButton(
                key: const ValueKey('screenplay-more-tools'),
                tooltip: context.t(LocaleKeys.screenplayMoreToolsAction),
                icon: RevericIcons.more_horiz,
                onPressed: () => showMoreToolsMenu(buttonContext, session),
              ),
            ),
          ],
        ),
      ),
      pickCharacter: (context, element) async {
        final box = context.findRenderObject()! as RenderBox;
        final result = await showScreenplayCharacterPickerPopover(
          context,
          anchor: box.localToGlobal(Offset.zero) & box.size,
          databasePath: path,
          selectedId: element.characterId,
        );
        return result?.characterId;
      },
    );
  }
}
