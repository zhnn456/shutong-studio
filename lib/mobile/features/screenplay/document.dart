// 职责: 承载移动和平板整集文档并保留助手入口，复用双端统一编辑命令与导出/快照/工艺检查能力。
// 关联文件:
//   lib/shared/widgets/screenplay/document_editor.dart
//   lib/mobile/features/screenplay/character_picker_sheet.dart
//   lib/mobile/features/screenplay/assistant_bar.dart
//   lib/shared/services/screenplay_export_import_service.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../desktop/features/screenplay/refactor_dialog.dart';
import '../../../desktop/features/screenplay/review_dialog.dart';
import '../../../desktop/features/screenplay/revision_dialog.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/services/screenplay_export_import_service.dart';
import '../../../shared/services/screenplay_format_codec.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/document_editor.dart';
import '../../../shared/widgets/screenplay/document_session.dart';
import 'assistant_bar.dart';
import 'character_picker_sheet.dart';

class MobileScreenplayDocument extends HookConsumerWidget {
  const MobileScreenplayDocument({
    super.key,
    required this.novel,
    required this.registerFlush,
    required this.onOpenAssistant,
  });

  final Novel novel;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final VoidCallback onOpenAssistant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = novel.contentDatabasePath!;
    final workspace = ref.watch(
      screenplayWorkspaceStateControllerProvider(novel.id, path),
    );
    final episode = workspace.episodeId;
    if (episode == null) {
      return const SizedBox.shrink();
    }

    final focusCharacterId = useState<String?>(null);
    final showInlineInspections = useState(false);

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

    Future<void> showMoreSheet(
      BuildContext hostContext,
      ScreenplayDocumentSession session,
    ) async {
      final characters =
          ref.read(characterProfilesProvider(path)).value ?? const [];
      final inEpisodeIds = <String>{
        for (final el in session.controller.value)
          if (el.characterId != null) el.characterId!,
      };
      final visibleChars = characters
          .where((c) => inEpisodeIds.contains(c.id))
          .toList();

      await showModalBottomSheet<void>(
        context: hostContext,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  title: Text(
                    sheetContext.t(LocaleKeys.screenplayInlineCheckToggle),
                  ),
                  value: showInlineInspections.value,
                  onChanged: (value) {
                    showInlineInspections.value = value;
                    Navigator.of(sheetContext).pop();
                  },
                ),
                if (visibleChars.isNotEmpty) ...[
                  const Divider(),
                  Wrap(
                    spacing: RevericSpacing.xs,
                    children: [
                      ChoiceChip(
                        label: Text(
                          sheetContext.t(
                            LocaleKeys.screenplayFocusAllCharacters,
                          ),
                        ),
                        selected: focusCharacterId.value == null,
                        onSelected: (_) {
                          focusCharacterId.value = null;
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                      for (final ch in visibleChars)
                        ChoiceChip(
                          label: Text(ch.name),
                          selected: focusCharacterId.value == ch.id,
                          onSelected: (_) {
                            focusCharacterId.value =
                                focusCharacterId.value == ch.id ? null : ch.id;
                            Navigator.of(sheetContext).pop();
                          },
                        ),
                    ],
                  ),
                ],
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.checklist_rounded),
                  title: Text(sheetContext.t(LocaleKeys.screenplayReviewAction)),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(
                      showScreenplayReviewDialog(
                        hostContext,
                        databasePath: path,
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(
                    sheetContext.t(LocaleKeys.screenplayRevisionAction),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await session.flush();
                    final doc = session.controller.screenplay;
                    if (doc != null && hostContext.mounted) {
                      await showScreenplayRevisionDialog(
                        hostContext,
                        databasePath: path,
                        document: doc,
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.drive_file_rename_outline),
                  title: Text(
                    sheetContext.t(LocaleKeys.screenplayRefactorAction),
                  ),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(
                      showScreenplayRefactorDialog(
                        hostContext,
                        databasePath: path,
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: Text(
                    sheetContext.t(LocaleKeys.screenplayImportFountainAction),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    final doc = session.controller.screenplay;
                    if (doc == null) {
                      return;
                    }
                    final io = buildIoService();
                    final text = await io.pickFountainText();
                    if (text == null || !hostContext.mounted) {
                      return;
                    }
                    await session.flush();
                    final result = await io.importFountainIntoEpisode(
                      screenplayId: doc.screenplayId,
                      episodeId: doc.episodeId,
                      source: text,
                    );
                    if (hostContext.mounted) {
                      ScaffoldMessenger.of(hostContext).showSnackBar(
                        SnackBar(
                          content: Text(
                            hostContext.t(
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
                  },
                ),
                for (final format in ScreenplayExportFormat.values)
                  ListTile(
                    leading: const Icon(Icons.download_outlined),
                    title: Text(
                      '${sheetContext.t(LocaleKeys.screenplayExportAction)} ${format.label}',
                    ),
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      await session.flush();
                      final doc = session.controller.screenplay;
                      if (doc == null || !hostContext.mounted) {
                        return;
                      }
                      final savedPath = await buildIoService()
                          .exportDocumentToFile(
                            document: doc,
                            format: format,
                            suggestedBaseName: '${novel.title}_ep',
                            title: novel.title,
                          );
                      if (savedPath != null && hostContext.mounted) {
                        ScaffoldMessenger.of(hostContext).showSnackBar(
                          SnackBar(
                            content: Text(
                              hostContext.t(
                                LocaleKeys.screenplayExportDone,
                                namedArgs: {'path': savedPath},
                              ),
                            ),
                          ),
                        );
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return ScreenplayDocumentEditor(
      novel: novel,
      scope: ScreenplayEditorScope(episode, selectedSceneId: workspace.sceneId),
      mobile: true,
      focusCharacterId: focusCharacterId.value,
      showInlineInspections: showInlineInspections.value,
      registerFlush: registerFlush,
      toolbarTrailingBuilder: (context, session) => IconButton(
        tooltip: context.t(LocaleKeys.screenplayExportAction),
        icon: const Icon(Icons.more_horiz),
        onPressed: () => unawaited(showMoreSheet(context, session)),
      ),
      pickCharacter: (context, element) => showMobileScreenplayCharacterPicker(
        context,
        databasePath: path,
        selectedId: element.characterId,
      ),
      footerBuilder: (context, session) => MobileScreenplayAssistantBar(
        session: session,
        onOpenAssistant: onOpenAssistant,
      ),
    );
  }
}
