// 职责: 小说工作区主面板 — 按当前工作区选择组织章节、资料、角色、伏笔、大纲等编辑 UI。
// 关联文件:
//   lib/desktop/widgets/workspace/chapter_editor.dart
//   lib/desktop/widgets/workspace/chapter_outline_window.dart
//   lib/desktop/features/reading/reading_window.dart
//   lib/desktop/widgets/workspace/chapter_preview_dialog.dart
//   lib/shared/widgets/chapter_copy_replace_panel.dart
//   lib/desktop/widgets/workspace/volume_editor.dart
//   lib/desktop/widgets/workspace/character_profile_editor_region.dart
//   lib/desktop/widgets/workspace/foreshadowing_editor.dart
//   lib/desktop/widgets/entity_graph_panel.dart
//   lib/desktop/widgets/workspace/workspace_item_editor.dart
//   lib/desktop/widgets/workspace/outline_editor.dart
//   lib/desktop/widgets/workspace/outline_global_view.dart
//   lib/desktop/features/map/map_studio_page.dart
//   lib/shared/models/novel_workspace.dart
//   lib/shared/models/ai_shortcut_action.dart
//   lib/shared/providers/ai_shortcut_action_providers.dart
//   lib/shared/utils/chapter_text_formatter.dart
//   lib/shared/services/chapter_format_all.dart
//   lib/shared/widgets/confirm_dialog.dart
//   lib/shared/widgets/format_all_progress_dialog.dart
//   lib/shared/utils/number_format.dart
//   lib/shared/utils/text_unit_count.dart
//   lib/desktop/widgets/settings/settings_dialog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/agent_shortcut.json
//   assets/translations/zh-CN/agent_shortcut.json
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
import '../../../shared/app_config.dart';
import '../../../shared/services/story_skeleton_checker.dart';

import '../../features/production/region.dart';
import '../../features/production/status.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/novel_goal_provider.dart';
import '../../../shared/providers/novel_style_provider.dart';
import '../../../shared/services/novel_style.dart';
import '../../../shared/services/novel_style_analyzer.dart';
import '../../../shared/services/novel_style_ai_profile.dart';
import '../../../shared/services/novel_style_check.dart';
import '../../../shared/providers/settle_listing_provider.dart';
import '../../../shared/services/novel_goal.dart';
import '../../../shared/providers/canvas_providers.dart';
import '../../../shared/providers/production_view.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/providers/workspace_navigation_provider.dart';
import '../../../shared/models/screenplay_workspace_state.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/services/ai/chat.dart';
import '../../../shared/services/chapter_format_all.dart';
import '../../../shared/services/chapter_briefing_context.dart';
import '../../../shared/services/chapter_outline_fill.dart';
import '../../../shared/services/chapter_outline_quality.dart';
import '../../../shared/services/novel_content.dart';
import '../../../shared/services/novel_library_generation.dart';
import '../../../shared/services/outline_chapter_skeleton.dart';
import '../../../shared/agent/agent_tool_dispatcher.dart';
import '../../../shared/services/working_overlay.dart';
import '../../../shared/services/name_generator_service.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/ai_shortcut_action.dart';
import '../../../shared/models/content_kind.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/outline.dart';
import '../../../shared/providers/ai_shortcut_action_providers.dart';
import '../../../shared/providers/settings_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/utils/chapter_text_formatter.dart';
import '../../../shared/utils/number_format.dart';
import '../../../shared/utils/text_unit_count.dart';
import '../../../shared/widgets/app_background.dart';
import '../../../shared/widgets/chapter_copy_replace_panel.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/foreshadowing/position_links.dart';
import '../../../shared/widgets/format_all_progress_dialog.dart';
import '../../../shared/widgets/ai_batch_progress_dialog.dart';
import '../../../shared/widgets/frame_safe_text_editing_value_builder.dart';
import '../../../shared/widgets/text_find_replace_scope.dart';
import 'chapter_editor.dart';
import 'style_check_dialog.dart';
import 'style_sample_dialog.dart';
import 'chapter_outline_window.dart';
import '../../features/reading/reading_window.dart';
import '../detached_window.dart';
import 'chapter_preview_dialog.dart';
import 'story_progress_panel.dart';
import '../desktop_window_frame.dart';
import '../entity_graph_panel.dart';
import 'foreshadowing_editor.dart';
import '../history/resource_history_button.dart';
import '../../features/canvas/widgets/canvas_region.dart';
import '../../features/map/map_studio_page.dart';
import '../../features/narration/button.dart';
import '../../features/narration/dialog.dart';
import '../../features/screenplay/outline.dart';
import '../../features/screenplay/overview.dart';
import '../../features/screenplay/scenes.dart';
import '../../features/screenplay/script.dart';
import '../settings/settings_dialog.dart';
import 'novel_description_editor.dart';
import 'novel_overview.dart';
import 'novel_chapter_sync_dialog.dart';
import 'outline_global_view.dart';
import 'outlines_landing_state.dart';
import 'outline_editor.dart';
import 'volume_editor.dart';
import 'workspace_item_editor.dart';
import 'world_manual_panel.dart';

final _log = AppLogger.forModule('NovelWorkspacePanel');

/// 工作区头部面包屑至少保留的可视宽度：右侧工具栏（AI 批量 / AI 创作 / 编辑工具）
/// 再宽也只能占用剩余空间，不能把返回箭头和面包屑挤成 0 宽。
const double _kHeaderBreadcrumbMinWidth = 180;

class NovelWorkspacePanel extends ConsumerWidget {
  const NovelWorkspacePanel({
    super.key,
    required this.novel,
    required this.selection,
    required this.chapters,
    required this.selectedChapterDetails,
    this.lastWrittenChapter,
    required this.worldbuildingEntries,
    required this.outlineEntries,
    required this.selectedOutline,
    required this.materialEntries,
    required this.characterProfiles,
    required this.skillEntries,
    required this.items,
    required this.factionEntries,
    required this.creatureEntries,
    required this.locations,
    required this.foreshadowings,
    required this.chapterTitleController,
    required this.chapterOutlineController,
    required this.chapterOutlineWindowSession,
    required this.readingWindowSession,
    required this.chapterContentController,
    required this.chapterTitleUndoController,
    required this.chapterOutlineUndoController,
    required this.chapterContentUndoController,
    required this.novelDescriptionController,
    required this.entryTitleController,
    required this.entryContentController,
    required this.entryCategoryController,
    required this.characterEditor,
    required this.foreshadowSetupController,
    required this.foreshadowPayoffController,
    required this.chapterTitleFocusNode,
    required this.chapterOutlineFocusNode,
    required this.chapterContentFocusNode,
    required this.novelDescriptionFocusNode,
    required this.entryTitleFocusNode,
    required this.entryContentFocusNode,
    required this.entryCategoryFocusNode,
    required this.foreshadowTitleFocusNode,
    required this.foreshadowSetupFocusNode,
    required this.foreshadowPayoffFocusNode,
    required this.chapterAutoSaveFeedback,
    required this.isSavingEntry,
    required this.selectedStatus,
    required this.foreshadowPositions,
    this.createFieldError,
    this.entryTitleFieldError,
    this.headerGestureExclusionKey,
    this.headerLeadingExclusionKey,
    this.headerLeadingInset = 0,
    this.headerTrailingInset = 0,
    this.onBack,
    required this.onSelectionChanged,
    required this.onContinueWriting,
    this.onContinueWritingWithReferences,
    required this.onCreateEntry,
    required this.onOutlineChanged,
    required this.onSaveChapter,
    required this.onSaveEntry,
    this.onDiscardCreateDraft,
    required this.onStatusChanged,
    required this.onForeshadowPositionsChanged,
    required this.onOpenCoverStudio,
    required this.onUploadCover,
    required this.coverThumbnailKey,
    required this.coverMenuTrigger,
    this.onEditNovel,
    required this.isImageGenerationConfigured,
    required this.canOpenCoverStudio,
    required this.onViewPendingChanges,
    required this.onViewHistory,
    this.itemPhotos = const <String>[],
    this.isItemPhotoAdding = false,
    this.onAddItemPhoto,
    this.onRemoveItemPhoto,
    this.onGenerateItemPhoto,
    this.databasePath,
    this.onRegisterScreenplaySceneFlush,
    this.onScreenplayAiPrompt,
    this.onProductionPrompt,
    this.productionChat,
    this.editorFontFamily = 'Georgia',
    this.editorFontSize = 16,
    this.nameAssistantAiService,
    this.onNavigateToChapter,
    this.onRunShortcutAction,
    this.onAddChapterSelectionToChat,
    this.onSetChapterStat,
  });

  final Novel novel;
  final WorkspaceSelection selection;
  final List<Chapter> chapters;

  /// 当前章节的单章详情；章节树只提供轻量元数据，不含 brief/events。
  final Chapter? selectedChapterDetails;
  final Chapter? lastWrittenChapter;
  final List<Document> worldbuildingEntries;
  final List<OutlineDraft> outlineEntries;
  final OutlineDraft? selectedOutline;
  final List<Document> materialEntries;
  final List<CharacterProfile> characterProfiles;
  final List<Item> skillEntries;
  final List<Item> items;
  final List<Item> factionEntries;
  final List<Item> creatureEntries;
  final List<Location> locations;
  final List<Foreshadowing> foreshadowings;

  /// 图鉴四类合并成一份，供写章上下文按章纲挑用（门派/灵兽/物品/功法）。
  List<Item> get compendiumEntries => <Item>[
    ...items,
    ...creatureEntries,
    ...factionEntries,
    ...skillEntries,
  ];
  final TextEditingController chapterTitleController;
  final TextEditingController chapterOutlineController;
  final ChapterOutlineWindowSession chapterOutlineWindowSession;
  final ReadingWindowSession readingWindowSession;
  final TextEditingController chapterContentController;
  final UndoHistoryController chapterTitleUndoController;
  final UndoHistoryController chapterOutlineUndoController;
  final UndoHistoryController chapterContentUndoController;
  final TextEditingController novelDescriptionController;
  final TextEditingController entryTitleController;
  final TextEditingController entryContentController;
  final TextEditingController entryCategoryController;
  final Widget characterEditor;
  final TextEditingController foreshadowSetupController;
  final TextEditingController foreshadowPayoffController;
  final FocusNode chapterTitleFocusNode;
  final FocusNode chapterOutlineFocusNode;
  final FocusNode chapterContentFocusNode;
  final FocusNode novelDescriptionFocusNode;
  final FocusNode entryTitleFocusNode;
  final FocusNode entryContentFocusNode;
  final FocusNode entryCategoryFocusNode;
  final FocusNode foreshadowTitleFocusNode;
  final FocusNode foreshadowSetupFocusNode;
  final FocusNode foreshadowPayoffFocusNode;
  final ValueNotifier<int> chapterAutoSaveFeedback;
  final bool isSavingEntry;
  final String selectedStatus;
  final ForeshadowingPositionIds foreshadowPositions;
  final String? createFieldError;
  final String? entryTitleFieldError;
  final GlobalKey? headerGestureExclusionKey;
  final GlobalKey? headerLeadingExclusionKey;
  final double headerLeadingInset;
  final double headerTrailingInset;
  final VoidCallback? onBack;
  final ValueSetter<WorkspaceSelection> onSelectionChanged;
  final ValueChanged<String> onContinueWriting;

  /// 带上下文引用的续写：写章/沉淀这类需要"确定性喂设定"的动作走这里。
  /// 宿主没接时退回 [onContinueWriting]，不阻塞功能。
  final void Function(String prompt, List<AiContextReference> references)?
  onContinueWritingWithReferences;
  final Future<void> Function() onCreateEntry;
  final ValueChanged<OutlineDraft> onOutlineChanged;
  final Future<void> Function() onSaveChapter;
  final Future<void> Function() onSaveEntry;
  final VoidCallback? onDiscardCreateDraft;
  final ValueSetter<String> onStatusChanged;
  final ValueSetter<ForeshadowingPositionIds> onForeshadowPositionsChanged;
  final VoidCallback onOpenCoverStudio;
  final VoidCallback onUploadCover;
  final GlobalKey coverThumbnailKey;
  final ValueNotifier<int> coverMenuTrigger;
  final VoidCallback? onEditNovel;

  /// 剧本正文区挂载时交回它的落盘函数，宿主页在切走前调用；卸载时传 null。
  final ValueChanged<Future<void> Function()?>? onRegisterScreenplaySceneFlush;
  final ValueChanged<String>? onScreenplayAiPrompt;
  final ProductionAsk? onProductionPrompt;

  /// 制片画布视图里浮在画布上的聊天层；不在画布视图时宿主传 null。
  final Widget? productionChat;

  /// 条目配图生成要求本地配了图片模型。
  final bool isImageGenerationConfigured;

  /// 配置可用的图片模型后可进入封面工作台。
  final bool canOpenCoverStudio;
  final VoidCallback onViewPendingChanges;
  final VoidCallback onViewHistory;
  final List<String> itemPhotos;
  final bool isItemPhotoAdding;
  final Future<void> Function()? onAddItemPhoto;
  final Future<void> Function(String path)? onRemoveItemPhoto;
  final Future<void> Function(String prompt, String itemId)?
  onGenerateItemPhoto;
  final String? databasePath;

  final String editorFontFamily;
  final int editorFontSize;
  final AiClient? nameAssistantAiService;
  final ValueChanged<String>? onNavigateToChapter;
  final ValueChanged<AiShortcutActionDefinition>? onRunShortcutAction;

  /// 把章节正文选区作为快照引用加入当前 AI 对话。
  final ValueChanged<String>? onAddChapterSelectionToChat;

  /// 推进章节状态（writing / reviewed / published）。宿主页负责落库。
  final void Function(String chapterId, String stat)? onSetChapterStat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final appBackgroundActive = ref.watch(appBackgroundActiveProvider);
    final selectedCanvasName =
        selection.section == NovelWorkspaceSection.canvas &&
            selection.itemId != null &&
            databasePath != null
        ? ref
              .watch(
                canvasEntryProvider((
                  canvasId: selection.itemId!,
                  databasePath: databasePath!,
                )),
              )
              .asData
              ?.value
              ?.name
        : null;

    // 画布铺满到底，工具簇贴在左下角；制片的画布 / 列表视图同理，底栏统计只跟着分镜视图。
    final showStatusBar = switch (selection.section) {
      NovelWorkspaceSection.maps || NovelWorkspaceSection.canvas => false,
      NovelWorkspaceSection.storyboard =>
        ref.watch(productionViewProvider(novel.id)) ==
            ProductionViewMode.segments,
      _ => true,
    };

    return Container(
      color: appBackgroundActive ? Colors.transparent : colors.surface,
      child: Column(
        children: [
          _buildHeader(
            context,
            ref,
            appBackgroundActive: appBackgroundActive,
            selectedCanvasName: selectedCanvasName,
            selectedCanvasLocked: false,
          ),
          Divider(height: RevericSizes.dividerThickness, color: colors.border),
          Expanded(child: _buildBody(context, ref)),
          if (showStatusBar) ...[
            Divider(
              height: RevericSizes.dividerThickness,
              color: colors.borderSubtle,
            ),
            _buildStatusBar(context, appBackgroundActive: appBackgroundActive),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    WidgetRef ref, {
    required bool appBackgroundActive,
    required String? selectedCanvasName,
    required bool selectedCanvasLocked,
  }) {
    final colors = RevericTheme.colorsOf(context);
    // 图鉴四类在侧栏合并成一个入口，面包屑的 section 级也统一显示「图鉴」；
    // 具体类型只在选中条目后作为中间级出现（图鉴 > 势力 > 玄冥宗），
    // 未选中时不显示类型，避免暗示当前只在看某一类。
    final isCompendium = isCompendiumSection(selection.section);
    // 制片在左栏拆成「分镜」「画布」两个入口，面包屑跟着当前视图走。
    final sectionLabel = isCompendium
        ? context.t(LocaleKeys.workspaceSidebarCompendium)
        : selection.section == NovelWorkspaceSection.storyboard
        ? context.t(
            ref.watch(productionViewProvider(novel.id)) ==
                    ProductionViewMode.segments
                ? LocaleKeys.storyboardBoard
                : LocaleKeys.productionCanvas,
          )
        : _labelForSection(context, selection.section);
    final canShowActions = _showsHeaderActions();
    final sourceNovel =
        selection.section == NovelWorkspaceSection.screenplay_script &&
            novel.sourceNovelId != null
        ? ref.watch(novelProvider(novel.sourceNovelId!)).value
        : null;
    // 制片里打开剪辑或导演台时，面包屑在「分镜」/「画布」后多一级子页面名称。
    final databasePath = novel.contentDatabasePath;
    final subpage =
        selection.section == NovelWorkspaceSection.storyboard &&
            databasePath != null
        ? ref.watch(productionSubpageProvider(databasePath))
        : null;

    return Container(
      color: appChromeBackgroundColor(
        colors,
        appBackgroundActive,
        colors.surfaceContainer,
      ),
      height: DesktopWindowFrame.titleBarHeight,
      padding: EdgeInsets.only(
        left: RevericSpacing.x2l + headerLeadingInset,
        right: RevericSpacing.x2l + headerTrailingInset,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 右侧工具栏不设宽度上限时，会在窄面板里吃掉整条标题栏，把左侧
          // Expanded 挤成 0 宽，面包屑文字叠在按钮底下既误点又读不出层级。
          // 这里给面包屑保留最小可视宽度，右侧超出的部分裁掉：ClipRect 一并
          // 裁掉命中区，被裁掉的按钮不会藏在面包屑下面等着被误点。
          final availableWidth = constraints.maxWidth;
          final trailingGap =
              _showsPageLevelAiCreate() || _aiBatchLabelKey() != null
              ? RevericSpacing.md
              : RevericSpacing.x2l;
          final trailingBudget = availableWidth.isFinite
              ? availableWidth - _kHeaderBreadcrumbMinWidth - trailingGap
              : double.infinity;
          final trailingMaxWidth = trailingBudget > 0 ? trailingBudget : 0.0;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                // 返回箭头/面包屑同样处在 48px 标题栏带内，必须注册进
                // DesktopWindowFrame 的手势排除区，否则点击被拖拽层吞掉。
                child: KeyedSubtree(
                  key: headerLeadingExclusionKey,
                  child: Row(
                    children: [
                      if (onBack != null) ...[
                        Tooltip(
                          message: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          child: InkWell(
                            onTap: onBack,
                            borderRadius: BorderRadius.circular(
                              RevericRadius.small,
                            ),
                            hoverColor: colors.hover,
                            child: Padding(
                              padding: const EdgeInsets.all(RevericSpacing.xs),
                              child: RevericIcon(
                                RevericIcons.chevron_left,
                                size: 18,
                                color: colors.accent,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: RevericSpacing.sm),
                      ],
                      // 长书名允许 ellipsis 截断，不把面包屑顶到工具栏下面。
                      Flexible(child: _breadcrumb(context, novel.title)),
                      _separator(context),
                      Flexible(
                        child: _breadcrumb(
                          context,
                          sectionLabel,
                          active: selection.itemId == null && subpage == null,
                        ),
                      ),
                      if (subpage != null) ...[
                        _separator(context),
                        Flexible(
                          child: _breadcrumb(
                            context,
                            subpage.label,
                            active: true,
                          ),
                        ),
                      ],
                      if (isCompendium && selection.itemId != null) ...[
                        _separator(context),
                        Flexible(
                          child: _breadcrumb(
                            context,
                            _labelForSection(context, selection.section),
                          ),
                        ),
                      ],
                      if (selection.itemId != null &&
                          _selectedItemLabel(
                                context,
                                selectedCanvasName: selectedCanvasName,
                              ) !=
                              sectionLabel) ...[
                        _separator(context),
                        Flexible(
                          child: _breadcrumb(
                            context,
                            _selectedItemLabel(
                              context,
                              selectedCanvasName: selectedCanvasName,
                            ),
                            active: true,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // 页面级 AI 创作按钮：仅在世界观/角色/大纲/章节四个内容页且非创建态时显示，
              // 不依赖具体 itemId，点击后通过 onRunShortcutAction 预置 AI 对话。
              // 同一个 GlobalKey 不能同时挂在同一 Row 的两个子树上（debug 会报
              // Duplicate keys），所以 AI 按钮与工具栏共用一个手势排除区包装。
              if (_showsPageLevelAiCreate() ||
                  _aiBatchLabelKey() != null ||
                  canShowActions ||
                  sourceNovel?.contentDatabasePath != null) ...[
                SizedBox(width: trailingGap),
                // 这个 key 会被 DesktopWindowFrame 用来排除标题栏拖拽命中；
                // 否则双击 Save/History/Preview 等按钮可能同时触发窗口缩放。
                // ConstrainedBox 限宽 + ClipRect 裁切：工具栏再宽也压不到左侧面包屑上。
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: trailingMaxWidth),
                  child: ClipRect(
                    child: KeyedSubtree(
                      key: headerGestureExclusionKey,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // AI 批量直调：章纲补齐 / 角色阵容 / 伏笔台账 / 素材卡片。
                          // 不走 agent 会话，进度弹窗里可取消。
                          if (_aiBatchLabelKey() case final batchLabel
                              when batchLabel != null) ...[
                            RevericIconButton(
                              icon: RevericIcons.auto_fix_high_outlined,
                              tooltip: context.t(batchLabel),
                              // 保持可点：服务未就绪时在处理器内 toast 提示，
                              // 避免 disabled 状态下点击完全无反馈。
                              onPressed: () {
                                unawaited(_runAiBatchGeneration(context, ref));
                              },
                            ),
                            const SizedBox(width: RevericSpacing.md),
                          ],
                          if (_showsPageLevelAiCreate()) ...[
                            RevericIconButton(
                              icon: RevericIcons.auto_awesome_outlined,
                              tooltip: context.t(LocaleKeys.workspaceAiCreate),
                              onPressed: onRunShortcutAction == null
                                  ? null
                                  : () {
                                      final id = _pageLevelAiActionId();
                                      final action = pageLevelAiShortcutActions
                                          .firstWhere((a) => a.id == id);
                                      onRunShortcutAction!(action);
                                    },
                            ),
                            if (canShowActions ||
                                sourceNovel?.contentDatabasePath != null)
                              const SizedBox(width: RevericSpacing.x2l),
                          ],
                          if (canShowActions)
                            _buildEditorToolbar(
                              context,
                              isSaving: isSavingEntry,
                              onSave: switch (selection.section) {
                                NovelWorkspaceSection.chapters => onSaveChapter,
                                NovelWorkspaceSection.canvas =>
                                  () => _saveCanvas(context, ref),
                                _ => onSaveEntry,
                              },
                              onDiscardCreateDraft: onDiscardCreateDraft,
                              selectedCanvasLocked: false,
                            )
                          else if (sourceNovel?.contentDatabasePath != null)
                            IconButton(
                              tooltip: context.t(
                                LocaleKeys.screenplayViewSource,
                              ),
                              icon: RevericIcon(
                                RevericIcons.book_open,
                                size: 18,
                                color: colors.textMuted,
                              ),
                              onPressed: () {
                                unawaited(
                                  readingWindowSession.openNovel(
                                    sourceNovel!,
                                    theme: DetachedWindowTheme.fromSettings(
                                      ref
                                          .read(appSettingsNotifierProvider)
                                          .asData
                                          ?.value,
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildBody(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(novelGoalProvider(novel.id)).value;
    final styleSample = ref.watch(novelStyleProvider(novel.id)).value;
    // 深度画像只在作者点过「采纳」后才有值，没采纳时注入回到纯统计。
    final styleProfile = ref.watch(novelStyleProfileProvider(novel.id)).value;
    switch (selection.section) {
      case NovelWorkspaceSection.overview:
        // 剧本作品的概览是集 / 场次 / 时长口径，和小说的章节字数口径不通用。
        if (novel.contentKind == contentKindScreenplay) {
          return _buildScreenplayOverview();
        }
        return NovelOverview(
          onContinueWriting: onContinueWriting,
          novel: novel,
          chapters: chapters,
          lastWrittenChapter: lastWrittenChapter,
          characterProfiles: characterProfiles,
          worldbuildingEntries: worldbuildingEntries,
          outlineEntries: outlineEntries,
          foreshadowings: foreshadowings,
          canOpenCoverStudio: canOpenCoverStudio,
          onOpenCoverStudio: onOpenCoverStudio,
          onUploadCover: onUploadCover,
          onSelectionChanged: onSelectionChanged,
          onEditNovel: onEditNovel,
          coverThumbnailKey: coverThumbnailKey,
          coverMenuTrigger: coverMenuTrigger,
          goal: goal,
          onEditGoal: () => _showGoalDialog(context, ref),
          onPlanChapters: () => _planChapters(context, ref),
          onEditStyle: () => _showStyleDialog(context, ref),
        );
      case NovelWorkspaceSection.maps:
        return _buildMapsPanel(context);
      case NovelWorkspaceSection.novel_description:
        return _buildNovelDescriptionEditor(context);
      case NovelWorkspaceSection.story_progress:
        return StoryProgressPanel(
          databasePath: databasePath,
          chapters: chapters,
        );
      case NovelWorkspaceSection.chapters:
        final selectedChapterMeta = chapters
            .where((chapter) => chapter.id == selection.itemId)
            .firstOrNull;
        final selectedChapter = selectedChapterDetails?.id == selection.itemId
            ? selectedChapterDetails
            : selectedChapterMeta;
        if (selectedChapter?.isVolume ?? false) {
          return VolumeEditor(
            volume: selectedChapter!,
            volumeNumber: selectedChapterMeta?.volumeNum,
            titleController: chapterTitleController,
            outlineController: chapterOutlineController,
            titleFocusNode: chapterTitleFocusNode,
            outlineFocusNode: chapterOutlineFocusNode,
          );
        }
        final narrationPath = databasePath;
        final canNarrateSelection =
            supportsDesktopNarration &&
            selectedChapter != null &&
            selectedChapterDetails?.id == selectedChapter.id;
        // 上一次自动体检的分数：卷节点没有正文，不查也不出徽章。
        final styleCheckTarget = selectedChapter == null
            ? null
            : (novelId: novel.id, chapterId: selectedChapter.id);
        final styleCheckRecord = styleCheckTarget == null
            ? null
            : ref
                  .watch(chapterStyleCheckRecordProvider(styleCheckTarget))
                  .value;
        return ChapterEditor(
          key: ValueKey(selectedChapter?.id),
          chapters: chapters,
          selectedChapter: selectedChapter,
          chapterNumber: selectedChapterMeta?.chapterNum,
          characterProfiles: characterProfiles,
          locations: locations,
          skillEntries: skillEntries,
          items: items,
          creatureEntries: creatureEntries,
          factionEntries: factionEntries,
          titleController: chapterTitleController,
          outlineController: chapterOutlineController,
          outlineWindowSession: chapterOutlineWindowSession,
          contentController: chapterContentController,
          titleUndoController: chapterTitleUndoController,
          outlineUndoController: chapterOutlineUndoController,
          contentUndoController: chapterContentUndoController,
          titleFocusNode: chapterTitleFocusNode,
          outlineFocusNode: chapterOutlineFocusNode,
          contentFocusNode: chapterContentFocusNode,
          onCreateChapter: onCreateEntry,
          databasePath: databasePath,
          onAddSelectionToChat: onAddChapterSelectionToChat,
          onNarrateSelection: canNarrateSelection && narrationPath != null
              ? (text) => showNovelNarration(
                  context,
                  workId: novel.id,
                  databasePath: narrationPath,
                  text: text,
                )
              : null,
          onWriteChapter: () => onWriteChapterPressed(
            context,
            selectedChapter!,
            goal: goal,
            styleSample: styleSample,
            styleProfile: styleProfile,
          ),
          onSettleChapter: () => onSettleChapterPressed(
            context,
            ref,
            selectedChapter!,
            listed:
                ref.watch(settleListedProvider(selectedChapter.id)).value ??
                false,
          ),
          onDraftOutline: () => onDraftOutlinePressed(
            context,
            selectedChapter!,
            goal: goal,
            styleSample: styleSample,
            styleProfile: styleProfile,
          ),
          onReviewChapter: () => _reviewChapter(
            context,
            selectedChapter!,
            goal: goal,
            styleSample: styleSample,
            styleProfile: styleProfile,
          ),
          onStyleCheck: () =>
              _styleCheckChapter(context, selectedChapter!, styleSample ?? ''),
          styleCheckBadge: styleCheckRecord?.score,
          targetWordsPerChapter: goal?.wordsPerChapter,
          onNavigateToChapter: onNavigateToChapter,
          onRewriteSelection: onScreenplayAiPrompt,
          onAutoStyleCheck: selectedChapter == null
              ? null
              : (prose) => _autoStyleCheck(
                  ref,
                  selectedChapter.id,
                  styleSample ?? '',
                  prose,
                ),
          settleListed: (selectedChapter == null
              ? false
              : ref.watch(settleListedProvider(selectedChapter.id)).value ??
                    false),
        );

      case NovelWorkspaceSection.world_manual:
        return WorldManualPanel(
          databasePath: databasePath,
          novelId: novel.id,
          novelTitle: novel.title,
          chapterCount: chapters.where((chapter) => !chapter.isVolume).length,
          factions: [
            for (final faction in factionEntries)
              WorldEntityBrief(
                name: faction.title,
                hasContent: faction.content.trim().isNotEmpty,
              ),
          ],
          locations: [
            for (final location in locations)
              WorldEntityBrief(
                name: location.name,
                hasContent: location.description.trim().isNotEmpty,
              ),
          ],
          characters: [
            for (final character in characterProfiles)
              WorldEntityBrief(
                name: character.name,
                hasContent: character.biography.trim().isNotEmpty,
              ),
          ],
          unrecoveredForeshadowings: [
            for (final foreshadowing in foreshadowings)
              if (foreshadowing.payoff.trim().isEmpty) foreshadowing.title,
          ],
          onAskAi: onContinueWritingWithReferences,
        );
      case NovelWorkspaceSection.lore:
        return _buildSimpleEntryEditor(
          context,
          title: context.t(LocaleKeys.workspaceLore),
          description: context.t(LocaleKeys.workspaceLoreHint),
        );
      case NovelWorkspaceSection.outlines:
        if (selection.itemId == null) {
          return selection.isViewingAllOutlines
              ? AllOutlinesArchitectureView(
                  outlines: outlineEntries,
                  onOpenOutline: (documentId) => onSelectionChanged(
                    WorkspaceSelection(
                      section: NovelWorkspaceSection.outlines,
                      itemId: documentId,
                    ),
                  ),
                  onSyncChapters: _allOutlineBeatsChapterBuilder(ref),
                  onPlanChaptersFromOutline: () =>
                      _runOutlineChapterSync(context, ref),
                  onSyncCharacters: () => _runAiBatchGeneration(
                    context,
                    ref,
                    targetSection: NovelWorkspaceSection.characters,
                  ),
                  onSyncForeshadowings: () => _runAiBatchGeneration(
                    context,
                    ref,
                    targetSection: NovelWorkspaceSection.foreshadowings,
                  ),
                )
              : OutlinesLandingState(
                  onViewAll: () => onSelectionChanged(
                    const WorkspaceSelection(
                      section: NovelWorkspaceSection.outlines,
                      isViewingAllOutlines: true,
                    ),
                  ),
                  onCreate: onCreateEntry,
                );
        }
        return OutlineEditor(
          draft: selectedOutline,
          onChanged: onOutlineChanged,
          onCreateFirstBeat: onCreateEntry,
          onRunShortcutAction: onRunShortcutAction,
          onBuildBeatChapters: _beatChapterBuilder(
            ref: ref,
            draft: selectedOutline,
          ),
          titleErrorText: selection.isCreating
              ? createFieldError
              : entryTitleFieldError,
        );
      case NovelWorkspaceSection.materials:
        return _buildSimpleEntryEditor(
          context,
          title: context.t(LocaleKeys.workspaceMaterials),
          description: context.t(LocaleKeys.workspaceMaterialsHint),
        );
      case NovelWorkspaceSection.characters:
        return _buildCharacterEditor(context);
      case NovelWorkspaceSection.skills:
        return _buildSimpleEntryEditor(
          context,
          title: context.t(LocaleKeys.workspaceSkills),
          description: context.t(LocaleKeys.workspaceSkillsHint),
          nameType: NameType.skill,
        );
      case NovelWorkspaceSection.items:
        return _buildSimpleEntryEditor(
          context,
          title: context.t(LocaleKeys.workspaceItems),
          description: context.t(LocaleKeys.workspaceItemsHint),
          nameType: NameType.item,
        );
      case NovelWorkspaceSection.factions:
        return _buildSimpleEntryEditor(
          context,
          title: context.t(LocaleKeys.workspaceFactions),
          description: context.t(LocaleKeys.workspaceFactionsHint),
        );
      case NovelWorkspaceSection.creatures:
        return _buildSimpleEntryEditor(
          context,
          title: context.t(LocaleKeys.workspaceCreatures),
          description: context.t(LocaleKeys.workspaceCreaturesHint),
          nameType: NameType.creature,
        );
      case NovelWorkspaceSection.foreshadowings:
        return _buildForeshadowingEditor(context);
      case NovelWorkspaceSection.entity_graph:
        return _buildEntityGraphPanel(context);
      case NovelWorkspaceSection.canvas:
        return ideationCanvasEnabled
            ? _buildCanvasPanel(context)
            : const SizedBox.shrink();
      case NovelWorkspaceSection.screenplay_script:
        return ScreenplayScriptRegion(
          novel: novel,
          registerFlush: onRegisterScreenplaySceneFlush ?? (_) {},
          onSendAiPrompt: onScreenplayAiPrompt,
        );
      case NovelWorkspaceSection.screenplay_outline:
        return ScreenplayOutlineRegion(
          novel: novel,
          registerFlush: onRegisterScreenplaySceneFlush ?? (_) {},
        );
      case NovelWorkspaceSection.storyboard:
        return ProductionRegion(
          novel: novel,
          selectedClipId: selection.itemId,
          onAsk: onProductionPrompt,
          chat: productionChat,
          registerFlush: onRegisterScreenplaySceneFlush ?? (_) {},
        );
      case NovelWorkspaceSection.screenplay_scenes:
        return ScreenplayScenesRegion(
          novel: novel,
          onSendAiPrompt: onScreenplayAiPrompt,
        );
    }
  }

  /// 「生成章纲」：五字段模板 + 本章设定上下文，让 AI 直接把章纲写进 outline 字段。
  /// 章纲是自由文本时最常见的缺口是「章末钩子」，于是写出来的章读起来是断的；
  /// 这里把五项结构固定下来，并要求落盘到 chapters/{id}/outline。
  Future<void> onDraftOutlinePressed(
    BuildContext context,
    Chapter chapter, {
    NovelGoal? goal,
    String? styleSample,
    StyleAiProfile? styleProfile,
  }) async {
    final prompt = context.t(
      LocaleKeys.chapterOutlineDraftPrompt,
      namedArgs: {'label': chapterLabel(context, chapter), 'id': chapter.id},
    );
    final briefing = buildChapterBriefingReference(
      novel: novel,
      chapter: chapter,
      chapters: chapters,
      characters: characterProfiles,
      lore: worldbuildingEntries,
      foreshadowings: foreshadowings,
      materials: materialEntries,
      outlines: outlineEntries,
      compendium: compendiumEntries,
      label: context.t(LocaleKeys.flowBriefingLabel),
      goal: goal,
      styleSample: styleSample,
      styleProfile: styleProfile,
      beatContext: _beatContextFor(chapter),
    );
    final sendWithReferences = onContinueWritingWithReferences;
    if (sendWithReferences != null) {
      sendWithReferences(prompt, [briefing]);
    } else {
      onContinueWriting(prompt);
    }
  }

  /// 「写本章」：章纲是硬前置。缺章纲时先给两个出口（去写章纲 / 仍然直接写），
  /// 不静默放行，因为无章纲的草稿正是复验里"设定全空、人物漂移"的直接来源。
  Future<void> onWriteChapterPressed(
    BuildContext context,
    Chapter chapter, {
    NovelGoal? goal,
    String? styleSample,
    StyleAiProfile? styleProfile,
  }) async {
    if (!isOutlineReady(chapter)) {
      final outlineState = chapterOutlineStateOf(chapter);
      final chars = chapterOutlineCharCount(chapter.outline.trim());
      final proceed = await showConfirmDialog(
        context,
        title: context.t(
          outlineState == ChapterOutlineState.empty
              ? LocaleKeys.chapterWriteNeedOutline
              : LocaleKeys.chapterWriteOutlineThin,
        ),
        message: context.t(
          outlineState == ChapterOutlineState.empty
              ? LocaleKeys.chapterWriteNeedOutlineBody
              : LocaleKeys.chapterWriteOutlineThinBody,
          namedArgs: {'chars': '$chars'},
        ),
        confirmLabel: context.t(LocaleKeys.chapterWriteAnyway),
        cancelLabel: context.t(LocaleKeys.chapterWriteGoOutline),
      );
      if (!proceed) {
        chapterOutlineFocusNode.requestFocus();
        return;
      }
      if (!context.mounted) return;
    }
    // 上一章没沉淀就往下写，是"接不上"最常见的成因：上一章的角色状态和新伏笔
    // 从未进过设定库，这一章的上下文里自然读不到。这里只拦一次，作者仍可强写。
    // 判「上一章有没有正文」只能看 wordCount：章节树不带 content，读
    // previous.content 这里恒为空串，闸门等于从来没生效过。
    final previous = _previousBodyChapter(chapter);
    if (previous != null &&
        previous.wordCount > 0 &&
        (normalizeChapterStat(previous.stat) == chapterStatDraft ||
            normalizeChapterStat(previous.stat) == chapterStatWriting)) {
      final proceed = await showConfirmDialog(
        context,
        title: context.t(LocaleKeys.chapterWritePrevUnsettled),
        message: context.t(
          LocaleKeys.chapterWritePrevUnsettledBody,
          namedArgs: {'label': chapterLabel(context, previous)},
        ),
        confirmLabel: context.t(LocaleKeys.chapterWritePrevAnyway),
        cancelLabel: context.t(LocaleKeys.chapterWritePrevGoSettle),
      );
      if (!proceed) {
        onSelectionChanged(
          WorkspaceSelection(
            section: NovelWorkspaceSection.chapters,
            itemId: previous.id,
          ),
        );
        return;
      }
      if (!context.mounted) return;
    }
    // 本章已有正文时，AI 生成的是"候选稿"：原稿必须由作者决定是否让位。
    // AI 的写入本身走「待处理变更」，但很多人开了自动保存，等于默认覆盖；
    // 这里先问一句，把"我的原稿会不会被冲掉"这个判断交回作者。
    if (chapter.content.trim().isNotEmpty && chapter.brief.trim().isNotEmpty) {
      final overwrite = await showConfirmDialog(
        context,
        title: context.t(LocaleKeys.chapterWriteOverwriteTitle),
        message: context.t(
          LocaleKeys.chapterWriteOverwriteBody,
          namedArgs: {'label': chapterLabel(context, chapter)},
        ),
        confirmLabel: context.t(LocaleKeys.chapterWriteOverwriteGo),
        cancelLabel: context.t(LocaleKeys.flowGoalCancel),
      );
      if (!overwrite) return;
      if (!context.mounted) return;
    }
    final briefing = buildChapterBriefingReference(
      novel: novel,
      chapter: chapter,
      chapters: chapters,
      characters: characterProfiles,
      lore: worldbuildingEntries,
      foreshadowings: foreshadowings,
      materials: materialEntries,
      outlines: outlineEntries,
      compendium: compendiumEntries,
      label: context.t(LocaleKeys.flowBriefingLabel),
      goal: goal,
      styleSample: styleSample,
      styleProfile: styleProfile,
      beatContext: _beatContextFor(chapter),
    );
    final sendWithReferences = onContinueWritingWithReferences;
    void send(String prompt) {
      if (sendWithReferences != null) {
        sendWithReferences(prompt, [briefing]);
      } else {
        onContinueWriting(prompt);
      }
    }

    // 两段式：先出写前简报（场景清单），确认后再起草正文。
    // 一次生成整章是返工与漂移的主因，竞品的做法也是"先计划、后落笔"。
    if (chapter.brief.trim().isEmpty) {
      send(
        context.t(
          LocaleKeys.chapterBriefDraftPrompt,
          namedArgs: {
            'label': chapterLabel(context, chapter),
            'id': chapter.id,
          },
        ),
      );
      return;
    }

    onSetChapterStat?.call(chapter.id, chapterStatWriting);
    send(
      context.t(
        LocaleKeys.chapterWriteThisPrompt,
        namedArgs: {'label': chapterLabel(context, chapter)},
      ),
    );
  }

  /// 本章之前、最近一个有正文的普通章节（跳过卷）。
  ///
  /// 「有正文」判 wordCount：树查询不带 content（重字段），看 content 会恒为空。
  Chapter? _previousBodyChapter(Chapter target) {
    final bodies =
        chapters
            .where((item) => !item.isVolume && item.id != target.id)
            .toList()
          ..sort((a, b) => a.siblingOrder.compareTo(b.siblingOrder));
    Chapter? latest;
    for (final item in bodies) {
      if (item.wordCount <= 0) continue;
      if (item.siblingOrder < target.siblingOrder) latest = item;
    }
    return latest;
  }

  /// 设定/修改全书目标（目标章数 + 每章字数），保存后写进 AppStates。
  Future<void> _showGoalDialog(BuildContext context, WidgetRef ref) async {
    final database = ref.read(appDatabaseProvider);
    final current =
        await readNovelGoal(database, novel.id) ??
        const NovelGoal(
          chapters: defaultTargetChapters,
          wordsPerChapter: defaultWordsPerChapter,
        );
    final chaptersController = TextEditingController(
      text: '${current.chapters}',
    );
    final wordsController = TextEditingController(
      text: '${current.wordsPerChapter}',
    );
    if (!context.mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.t(LocaleKeys.flowGoalDialogTitle)),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dialogContext.t(LocaleKeys.flowGoalDialogBody),
                style: RevericTheme.typographyOf(dialogContext).uiSmall
                    .copyWith(
                      color: RevericTheme.colorsOf(dialogContext).textMuted,
                    ),
              ),
              const SizedBox(height: RevericSpacing.x2l),
              TextField(
                controller: chaptersController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: dialogContext.t(LocaleKeys.flowGoalChaptersLabel),
                ),
              ),
              const SizedBox(height: RevericSpacing.md),
              TextField(
                controller: wordsController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: dialogContext.t(LocaleKeys.flowGoalWordsLabel),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.t(LocaleKeys.flowGoalCancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.t(LocaleKeys.flowGoalSave)),
          ),
        ],
      ),
    );
    final chapters = int.tryParse(chaptersController.text.trim()) ?? 0;
    final words = int.tryParse(wordsController.text.trim()) ?? 0;
    chaptersController.dispose();
    wordsController.dispose();
    if (saved != true || chapters <= 0 || words <= 0) return;
    await writeNovelGoal(
      database,
      novel.id,
      NovelGoal(chapters: chapters, wordsPerChapter: words),
    );
    ref.invalidate(novelGoalProvider(novel.id));
  }

  /// 文风样文：贴自己的正文，本机算句长/段长/对白密度并常驻注入。
  /// 对话框内部做实时预览，落库与缓存失效仍在这里，保存只存原文。
  Future<void> _showStyleDialog(BuildContext context, WidgetRef ref) async {
    final database = ref.read(appDatabaseProvider);
    final current = await readNovelStyle(database, novel.id) ?? '';
    if (!context.mounted) {
      return;
    }
    final storedProfile = decodeStyleAiProfile(
      await readNovelStyleProfile(database, novel.id),
    );
    if (!context.mounted) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StyleSampleDialog(
        initialText: current,
        initialProfile: storedProfile,
        onGenerateProfile: (sample) async {
          final client = nameAssistantAiService;
          if (client == null) {
            throw const StyleProfileUnavailableException('client');
          }
          final clipped = clipStyleAiProfileSample(sample);
          // 提示词模板同样走 LocaleKeys：AI 输入也要跟着界面语言走。
          return requestStyleAiProfile(
            aiClient: client,
            systemPrompt: dialogContext.t(LocaleKeys.styleProfilePromptSystem),
            userPrompt: dialogContext.t(
              LocaleKeys.styleProfilePromptUser,
              namedArgs: {
                'length': '${styleProfileSampleBaseline(clipped)}',
                'sample': clipped,
              },
            ),
            sampleCharCount: styleProfileSampleBaseline(clipped),
          );
        },
        onAdoptProfile: (profile) async {
          final payload = profile.copyWith(
            supplement: styleProfileSupplementText(context, profile),
          );
          final encoded = encodeStyleAiProfile(payload);
          if (encoded == null) {
            return false;
          }
          try {
            await writeNovelStyleProfile(database, novel.id, encoded);
            ref.invalidate(novelStyleProfileProvider(novel.id));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.t(LocaleKeys.styleProfileAdoptToast)),
                ),
              );
            }
            return true;
          } catch (error, stackTrace) {
            _log.error(
              'Style profile adopt failed id=${novel.id}',
              error: error,
              stackTrace: stackTrace,
            );
            return false;
          }
        },
        onClearProfile: () async {
          try {
            await writeNovelStyleProfile(database, novel.id, null);
            ref.invalidate(novelStyleProfileProvider(novel.id));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.t(LocaleKeys.styleProfileClearedToast)),
                ),
              );
            }
            return true;
          } catch (error, stackTrace) {
            _log.error(
              'Style profile clear failed id=${novel.id}',
              error: error,
              stackTrace: stackTrace,
            );
            return false;
          }
        },
        onSave: (text) async {
          try {
            await writeNovelStyle(database, novel.id, text);
            return true;
          } catch (error, stackTrace) {
            _log.error(
              'Style sample save failed id=${novel.id}',
              error: error,
              stackTrace: stackTrace,
            );
            return false;
          }
        },
      ),
    );
    if (saved != true) {
      return;
    }
    ref.invalidate(novelStyleProvider(novel.id));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.styleSavedToast))),
      );
    }
  }

  /// 「文风体检」：样文档案与编辑器里的当前正文做纯本机比对，跑完分再弹对话框。
  Future<void> _styleCheckChapter(
    BuildContext context,
    Chapter chapter,
    String styleSample,
  ) async {
    final profile = analyzeStyleSample(styleSample);
    final checkedText = chapterContentController.text;
    final result = runStyleCheck(profile: profile, chapterText: checkedText);
    if (!context.mounted) {
      return;
    }
    await showStyleCheckDialog(
      context,
      result: result,
      sampleProfile: profile,
      onLocate: (paragraphIndex) {
        _locateStyleFinding(checkedText, paragraphIndex);
      },
      onSendToChat: () {
        _sendStyleRevisionToChat(context, chapter, result, profile);
      },
    );
  }

  /// 「定位到原文」：把报告里的段落号换算成 [checkedText] 的字符偏移，光标落到段首，
  /// 再复用查找替换那条 [TextFindReplaceScope.revealRange] 把段落滚进视口
  /// （章节正文是 TextField，外层 ScrollView 不会因程序化改 selection 自动滚动）。
  /// 分段口径与 [runStyleCheck] 同源；段号越界（0 = 全篇性结论）或正文已与体检时
  /// 不一致（切了章）都直接忽略，不把光标插到错位的地方。
  void _locateStyleFinding(String checkedText, int paragraphIndex) {
    final offset = styleParagraphOffset(checkedText, paragraphIndex);
    if (offset == null) {
      _log.debug('style locate skipped: paragraph #$paragraphIndex not found');
      return;
    }
    if (chapterContentController.text != checkedText) {
      _log.debug('style locate skipped: chapter body changed since check');
      return;
    }
    chapterContentController.selection = TextSelection.collapsed(
      offset: offset,
    );
    chapterContentFocusNode.requestFocus();
    TextFindReplaceScope.revealRange(
      editorFocusNode: chapterContentFocusNode,
      range: TextRange.collapsed(offset),
    );
  }

  /// 把体检清单当作「修订请求」追加到当前 AI 会话：附上本章正文引用，
  /// 提示词要求逐条给对照、等作者确认，禁止整章覆盖，因此不需要写回逻辑。
  void _sendStyleRevisionToChat(
    BuildContext context,
    Chapter chapter,
    StyleCheckResult result,
    StyleProfile profile,
  ) {
    final report = buildStyleCheckReport(
      context,
      result,
      sampleProfile: profile,
    );
    final prompt = context.t(
      LocaleKeys.styleCheckRevisePrompt,
      namedArgs: {'report': report},
    );
    final sendWithReferences = onContinueWritingWithReferences;
    if (sendWithReferences != null) {
      sendWithReferences(prompt, <AiContextReference>[
        buildChapterSettleReference(
          chapter: chapter,
          label: context.t(LocaleKeys.styleCheckReviseBodyLabel),
        ),
      ]);
    } else {
      // 退而求其次：只发文字。正文引用没跟上，但报告本身已含原文片段。
      onContinueWriting(prompt);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.t(LocaleKeys.styleCheckSentToChat))),
    );
  }

  /// 写完正文之后的静默体检：分数落进 app_state 供章节徽章使用。
  ///
  /// 这条链路只在背后跑：样文不够、算不出分、写库失败都只留日志，
  /// 绝不弹框或打断写章（AI 刚灌完正文时作者最不想看到模态窗）。
  Future<int?> _autoStyleCheck(
    WidgetRef ref,
    String chapterId,
    String styleSample,
    String prose,
  ) async {
    try {
      // 只在首个 await 之前同步读 provider：WidgetRef 在异步之后可能已失效。
      final database = ref.read(appDatabaseProvider);
      final profile = analyzeStyleSample(styleSample);
      if (!profile.injectable) {
        return null;
      }
      final result = runStyleCheck(profile: profile, chapterText: prose);
      final score = result.score;
      if (score == null) {
        return null;
      }
      await writeChapterStyleCheckRecord(
        database,
        novel.id,
        chapterId,
        record: ChapterStyleCheckRecord(
          score: score,
          band: (result.band ?? StyleCheckBand.far).name,
          at: DateTime.now(),
        ),
      );
      return score;
    } catch (error, stackTrace) {
      _log.error(
        'Auto style check failed chapter=$chapterId',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// 审校 prompt 末尾的文风体检摘要；样文太短或正文为空时返回 null 不附加。
  String? _styleCheckSummaryForPrompt(
    BuildContext context,
    String? styleSample,
    Chapter chapter,
  ) {
    final profile = analyzeStyleSample(styleSample ?? '');
    if (!profile.injectable) {
      return null;
    }
    final result = runStyleCheck(
      profile: profile,
      chapterText: chapter.content,
    );
    if (!result.hasScore) {
      return null;
    }
    final band = result.band;
    final sampleHits = styleSampleFlavorHits(profile);
    final proseHits = styleProseFlavorHits(result);
    final lines = <String>[
      for (final dimension in result.dimensions)
        () {
          final isAiFlavor =
              dimension.dimension == StyleCheckDimension.aiFlavor;
          return context.t(
            LocaleKeys.chapterReviewStyleLine,
            namedArgs: {
              'dimension': styleCheckDimensionLabel(
                context,
                dimension.dimension,
              ),
              'weight': '${dimension.weight}',
              'sample': styleCheckMetricText(
                context,
                dimension.dimension,
                profile.metrics,
                flavorHits: isAiFlavor ? sampleHits : null,
              ),
              'prose': styleCheckMetricText(
                context,
                dimension.dimension,
                result.proseMetrics,
                flavorHits: isAiFlavor ? proseHits : null,
              ),
              'deviation': styleCheckBandLabel(
                context,
                styleCheckBandForDeviation(dimension.deviation),
              ),
            },
          );
        }(),
    ];
    return context.t(
      LocaleKeys.chapterReviewStyleSummary,
      namedArgs: {
        'score': '${result.score ?? 0}',
        'band': band == null ? '—' : styleCheckBandLabel(context, band),
        'lines': lines.join('\n'),
      },
    );
  }

  /// 「审校本章」：只出问题清单（错字、人名、时间线、未收伏笔、AI 味），不改正文。
  Future<void> _reviewChapter(
    BuildContext context,
    Chapter chapter, {
    NovelGoal? goal,
    String? styleSample,
    StyleAiProfile? styleProfile,
  }) async {
    var prompt = context.t(
      LocaleKeys.chapterReviewPrompt,
      namedArgs: {'label': chapterLabel(context, chapter)},
    );
    // 本地文风体检已经把偏差算成数字，附进 prompt，AI 才不用自己重新猜节奏。
    final styleSummary = _styleCheckSummaryForPrompt(
      context,
      styleSample,
      chapter,
    );
    if (styleSummary != null) {
      prompt = '$prompt\n\n$styleSummary';
    }
    final references = <AiContextReference>[
      buildChapterBriefingReference(
        novel: novel,
        chapter: chapter,
        chapters: chapters,
        characters: characterProfiles,
        lore: worldbuildingEntries,
        foreshadowings: foreshadowings,
        materials: materialEntries,
        outlines: outlineEntries,
        compendium: compendiumEntries,
        label: context.t(LocaleKeys.flowBriefingLabel),
        goal: goal,
        styleSample: styleSample,
        styleProfile: styleProfile,
        beatContext: _beatContextFor(chapter),
      ),
      buildChapterSettleReference(
        chapter: chapter,
        label: context.t(LocaleKeys.chapterReviewBodyLabel),
      ),
    ];
    final sendWithReferences = onContinueWritingWithReferences;
    if (sendWithReferences != null) {
      sendWithReferences(prompt, references);
    } else {
      onContinueWriting(prompt);
    }
  }

  /// 「按目标排章」：让 AI 依据已有大纲与目标，批量创建章节节点并写入章纲。
  ///
  /// 有分卷时**按卷推进**：一次把当前卷补齐（上限 35 章），并强制传 volume_id，
  /// 避免章节平铺到根目录或跨卷挂错；没有分卷时才退回全书补齐（一次 10 章）。
  Future<void> _planChapters(BuildContext context, WidgetRef ref) async {
    final goal = await readNovelGoal(ref.read(appDatabaseProvider), novel.id);
    if (goal == null || !goal.isUsable) return;
    final styleSample = await ref.read(novelStyleProvider(novel.id).future);
    // 排章阶段也要带上已采纳的深度画像，否则章纲的腔调和之后写正文对不上。
    final styleProfile = await ref.read(
      novelStyleProfileProvider(novel.id).future,
    );

    final bodyChapters =
        chapters.where((chapter) => chapter.isNumberedChapter).toList()
          ..sort((a, b) => (a.chapterNum ?? 0).compareTo(b.chapterNum ?? 0));
    final volumes = chapters.where((chapter) => chapter.isVolume).toList()
      ..sort((a, b) => (a.volumeNum ?? 0).compareTo(b.volumeNum ?? 0));

    final currentVolumeId = currentVolumeIdOf(bodyChapters);
    Chapter? currentVolume;
    var volumeIndex = -1;
    for (var index = 0; index < volumes.length; index++) {
      if (volumes[index].id == currentVolumeId) {
        currentVolume = volumes[index];
        volumeIndex = index;
        break;
      }
    }

    String prompt;
    if (currentVolume == null) {
      // 还没分卷：退回全书补齐，一次 10 章，避免一次铺上百章难纠偏。
      final planned = bodyChapters
          .where((chapter) => chapter.outline.trim().isNotEmpty)
          .length;
      final remaining = goal.chapters - planned;
      if (remaining <= 0) return;
      final count = remaining > 10 ? 10 : remaining;
      prompt = context.t(
        LocaleKeys.flowPlanChaptersPrompt,
        namedArgs: {
          'chapters': '${goal.chapters}',
          'per': '${goal.wordsPerChapter}',
          'existing': '$planned',
          'batch': '$count',
        },
      );
    } else {
      // 分卷后按卷补齐：本卷章数按全书目标均分，末卷吃掉余数。
      final volume = currentVolume;
      final targetVolumeChapters = volumeIndex == volumes.length - 1
          ? goal.chapters -
                (goal.chapters ~/ volumes.length) * (volumes.length - 1)
          : goal.chapters ~/ volumes.length;
      final volumeChapters = bodyChapters
          .where((chapter) => (chapter.parentId?.trim() ?? '') == volume.id)
          .toList();
      final remaining = targetVolumeChapters - volumeChapters.length;
      if (remaining <= 0) return;
      final count = remaining > 35 ? 35 : remaining;
      // 章号全书连续：始终接在全书最后一章之后，不按卷重置。
      // 旧数据若已是"每卷从第 1 章开始"，这里也会从当前最大号继续往后排，不会回落。
      final startNum = bodyChapters.isEmpty
          ? 1
          : (bodyChapters.last.chapterNum ?? 0) + 1;
      prompt = context.t(
        LocaleKeys.flowPlanVolumeChaptersPrompt,
        namedArgs: {
          'volume': volume.title ?? volume.displayTitle,
          'volumeId': volume.id,
          'volumeChapters': '$targetVolumeChapters',
          'existing': '${volumeChapters.length}',
          'chapters': '${goal.chapters}',
          'per': '${goal.wordsPerChapter}',
          'batch': '$count',
          'start': '$startNum',
        },
      );
    }

    final briefing = buildPlanChaptersBriefingReference(
      novel: novel,
      chapters: chapters,
      characters: characterProfiles,
      lore: worldbuildingEntries,
      foreshadowings: foreshadowings,
      materials: materialEntries,
      outlines: outlineEntries,
      compendium: compendiumEntries,
      label: context.t(LocaleKeys.flowBriefingLabel),
      goal: goal,
      styleSample: styleSample,
      styleProfile: styleProfile,
    );
    final sendWithReferences = onContinueWritingWithReferences;
    if (sendWithReferences != null) {
      sendWithReferences(prompt, [briefing]);
    } else {
      onContinueWriting(prompt);
    }
  }

  /// 「沉淀本章」两段式：先出清单（不动库），确认后才入库。
  ///
  /// 之前是一步到位：按一下，AI 直接把角色状态、伏笔写进设定库。
  /// 问题是作者没有机会在上库前把清单过一遍——写错的条目一旦进库，
  /// 后面的章节就会照错的写。现在拆成"出清单 → 确认入库"，
  /// 按钮文案随之从「沉淀本章」变成「确认入库」。
  Future<void> onSettleChapterPressed(
    BuildContext context,
    WidgetRef ref,
    Chapter chapter, {
    bool listed = false,
  }) async {
    final database = ref.read(appDatabaseProvider);
    final key = settleListedKey(chapter.id);

    if (listed) {
      onSetChapterStat?.call(chapter.id, chapterStatReviewed);
      final prompt = context.t(
        LocaleKeys.chapterSettleApplyPrompt,
        namedArgs: {'label': chapterLabel(context, chapter)},
      );
      final settleReference = buildChapterSettleReference(
        chapter: chapter,
        label: context.t(LocaleKeys.flowBriefingLabel),
      );
      final sendWithReferences = onContinueWritingWithReferences;
      if (sendWithReferences != null) {
        sendWithReferences(prompt, [settleReference]);
      } else {
        onContinueWriting(prompt);
      }
      await database.appStateDao.remove(key);
      ref.invalidate(settleListedProvider(chapter.id));
      return;
    }

    final prompt = context.t(
      LocaleKeys.chapterSettleListPrompt,
      namedArgs: {'label': chapterLabel(context, chapter)},
    );
    final settleReference = buildChapterSettleReference(
      chapter: chapter,
      label: context.t(LocaleKeys.flowBriefingLabel),
    );
    final sendWithReferences = onContinueWritingWithReferences;
    if (sendWithReferences != null) {
      sendWithReferences(prompt, [settleReference]);
    } else {
      onContinueWriting(prompt);
    }
    await database.appStateDao.set(
      key: key,
      value: DateTime.now().toIso8601String(),
    );
    ref.invalidate(settleListedProvider(chapter.id));
  }

  String chapterLabel(BuildContext context, Chapter chapter) {
    final title = (chapter.title ?? '').trim();
    if (chapter.isExtra) {
      return title.isEmpty ? context.t(LocaleKeys.workspaceExtra) : title;
    }
    final number = chapter.chapterNum;
    final head = number == null
        ? ''
        : context.t(
            LocaleKeys.commonChapterNumber,
            namedArgs: {'number': '$number'},
          );
    return title.isEmpty ? head : '$head《$title》';
  }

  /// 剧本概览需要 screenplay 根 id；根还没读出来时先留白，不闪错误态。
  /// 本章所属节拍的上下文（节拍名、这一段共几章、本章是第几章、这一段要完成什么）。
  ///
  /// 章纲只讲这一章，节拍讲这几章合起来的动作。缺了它，模型写到节拍中段
  /// 就忘了这一段的终点，章节与大纲继续各写各的。
  String? _beatContextFor(Chapter chapter) {
    final beatId = chapter.beatId;
    if (beatId == null) return null;
    final siblings =
        chapters
            .where((item) => !item.isVolume && item.beatId == beatId)
            .toList()
          ..sort((a, b) => a.siblingOrder.compareTo(b.siblingOrder));
    final position = siblings.indexWhere((item) => item.id == chapter.id) + 1;
    for (final outline in outlineEntries) {
      for (final beat in outline.beats) {
        if (beat.id != beatId) continue;
        return beatContextSection(
          beatTitle: beat.title,
          beatChapterCount: beat.chapterCount,
          indexInBeat: position < 1 ? 1 : position,
          beatContent: beat.content,
        );
      }
    }
    return null;
  }

  /// 按大纲节拍建章：把每个节拍声明的章数落成真章节，返回新建章数。
  ///
  /// 只补差额——节拍说 3 章而库里已有 2 章时只新建 1 章，
  /// 已有正文的章节不会被覆盖。节拍尚未保存（id 是临时值）时不提供该动作。
  Future<int> Function()? _beatChapterBuilder({
    required WidgetRef ref,
    required OutlineDraft? draft,
  }) {
    final path = databasePath;
    if (path == null || draft == null) return null;
    final beats = <OutlineBeatDraft>[
      for (final beat in draft.beats)
        if (!beat.isNew && beat.chapterCount > 0) beat,
    ];
    if (beats.isEmpty) return null;
    return () async {
      final service = ref.read(
        workContentServiceProvider((path: path, novelId: novel.id)),
      );
      var created = 0;
      for (final beat in beats) {
        final ids = await service.ensureChaptersForBeat(
          beatId: beat.id,
          beatTitle: beat.title,
          chapterCount: beat.chapterCount,
          beatContent: beat.content,
        );
        created += ids.length;
      }
      return created;
    };
  }

  /// 总纲「同步章节」：把所有大纲的全部已保存节拍落进章节库（纯本地、幂等），
  /// 返回新建章数。与单大纲的 [_beatChapterBuilder] 同一套 ensure 语义。
  Future<int> Function()? _allOutlineBeatsChapterBuilder(WidgetRef ref) {
    final path = databasePath;
    if (path == null) return null;
    final beats = <OutlineBeatDraft>[
      for (final outline in outlineEntries)
        for (final beat in outline.beats)
          if (!beat.isNew && beat.chapterCount > 0) beat,
    ];
    if (beats.isEmpty) return null;
    return () async {
      final service = ref.read(
        workContentServiceProvider((path: path, novelId: novel.id)),
      );
      var created = 0;
      for (final beat in beats) {
        final ids = await service.ensureChaptersForBeat(
          beatId: beat.id,
          beatTitle: beat.title,
          chapterCount: beat.chapterCount,
          beatContent: beat.content,
        );
        created += ids.length;
      }
      return created;
    };
  }

  /// 总纲 → 章节：先把总纲读成章节骨架（AI，不写库），再出差异清单，
  /// 作者确认后才按章号幂等落库。纯文本总纲没有节拍，走的就是这条路。
  Future<void> _runOutlineChapterSync(
    BuildContext context,
    WidgetRef ref,
  ) async {
    try {
      final path = databasePath;
      final aiClient = nameAssistantAiService;
      if (path == null || aiClient == null) {
        _showAiBatchToast(context, context.t(LocaleKeys.aiBatchNoAiService));
        return;
      }
      if (outlineEntries.every((outline) => outline.content.trim().isEmpty)) {
        _showAiBatchToast(
          context,
          context.t(LocaleKeys.workspaceOutlineSplitNoContent),
        );
        return;
      }
      final contentService = ref.read(
        workContentServiceProvider((path: path, novelId: novel.id)),
      );
      final goal = await readNovelGoal(ref.read(appDatabaseProvider), novel.id);

      OutlineSkeletonPlan? plan;
      Object? failure;
      if (!context.mounted) return;
      await showAiBatchProgressDialog(
        context,
        title: context.t(LocaleKeys.workspaceOutlineSplitTitle),
        run: (onProgress, cancellation) async {
          onProgress(0, 1);
          try {
            plan = await requestOutlineChapterSkeleton(
              aiClient: aiClient,
              novel: novel,
              outlines: outlineEntries,
              existingChapters: chapters,
              goal: goal,
              cancellation: cancellation,
            );
          } catch (error) {
            failure = error;
            return AiBatchOutcome(
              done: 0,
              total: 1,
              error: describeOutlineSkeletonError(error),
            );
          }
          onProgress(1, 1);
          return const AiBatchOutcome(done: 1, total: 1);
        },
      );
      final skeleton = plan;
      if (skeleton == null) {
        if (context.mounted && failure != null) {
          _showAiBatchToast(
            context,
            context.t(
              LocaleKeys.workspaceOutlineSplitFailed,
              namedArgs: {'error': describeOutlineSkeletonError(failure!)},
            ),
          );
        }
        return;
      }

      // 差异用最新章节树算：生成骨架期间可能已经新建了章。
      final tree = await ref.read(chapterTreeProvider(path).future);
      final diff = diffOutlineSkeleton(plan: skeleton, chapters: tree);
      if (!context.mounted) return;
      if (diff.isNoop) {
        _showAiBatchToast(
          context,
          context.t(LocaleKeys.workspaceOutlineSplitNoCreate),
        );
        return;
      }

      final choice = await showOutlineChapterSyncDialog(
        context,
        plan: skeleton,
        diff: diff,
      );
      if (choice == null || !context.mounted) return;

      final created = await contentService.ensureChaptersFromSkeleton(
        diff.toCreate,
      );
      if (!context.mounted) return;
      _showAiBatchToast(
        context,
        context.t(
          LocaleKeys.workspaceOutlineSplitDone,
          namedArgs: {'count': '${created.length}'},
        ),
      );

      // 建完章立刻把章纲写足：拆章只给一句话 synopsis，章纲必须在这一步成形，
      // 否则又会攒出一批"只有一句话"的章纲，后面还得单独补。
      // 范围只能是本次新建的章：按全书筛会把以前遗留的缺纲章一起重跑
      // （动辄上百章、每章数分钟），还会覆盖作者已经改过的旧章纲。
      if (!choice.planOutlines) return;
      final createdIds = created.toSet();
      if (createdIds.isEmpty) return;
      final latestTree = await ref.read(chapterTreeProvider(path).future);
      final pendingCount = latestTree
          .where((node) => createdIds.contains(node.id))
          .where(needsOutlineFormation)
          .length;
      if (pendingCount == 0) return;
      final styleSample = await ref.read(novelStyleProvider(novel.id).future);
      final styleProfile = await ref.read(
        novelStyleProfileProvider(novel.id).future,
      );
      if (!context.mounted) return;
      final outcome = await showAiBatchProgressDialog(
        context,
        title: context.t(LocaleKeys.workspaceOutlineSplitForming),
        run: (onProgress, cancellation) async {
          final result = await fillMissingChapterOutlines(
            aiClient: aiClient,
            contentService: contentService,
            novel: novel,
            chapters: latestTree,
            characters: characterProfiles,
            lore: worldbuildingEntries,
            foreshadowings: foreshadowings,
            materials: materialEntries,
            outlines: outlineEntries,
            goal: goal,
            styleSample: styleSample,
            styleProfile: styleProfile,
            chapterIds: createdIds,
            onProgress: onProgress,
            cancellation: cancellation,
          );
          return AiBatchOutcome(
            done: result.filled,
            total: result.filled + result.failed.length + result.pending,
            failures: result.failed
                .map((failure) => '${failure.title}：${failure.error}')
                .toList(),
            aborted: result.aborted,
          );
        },
      );
      if (!context.mounted) return;
      _showAiBatchResult(context, outcome);
    } catch (error, stackTrace) {
      _log.error(
        '[OutlineSplit] failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        _showAiBatchToast(
          context,
          context.t(
            LocaleKeys.workspaceOutlineSplitFailed,
            namedArgs: {'error': describeOutlineSkeletonError(error)},
          ),
        );
      }
    }
  }

  Widget _buildScreenplayOverview() {
    final path = novel.contentDatabasePath;
    if (path == null || path.isEmpty) {
      return const SizedBox.shrink();
    }
    return Consumer(
      builder: (context, ref, _) {
        final screenplayId = ref.watch(screenplayRootProvider(path)).value?.id;
        if (screenplayId == null) {
          return const SizedBox.shrink();
        }
        return ScreenplayOverviewRegion(
          novel: novel,
          screenplayId: screenplayId,
          onEditNovel: onEditNovel,
          onSendAiPrompt: onScreenplayAiPrompt,
        );
      },
    );
  }

  Widget _buildNovelDescriptionEditor(BuildContext context) {
    return NovelDescriptionEditor(
      novelTitle: novel.title,
      controller: novelDescriptionController,
      focusNode: novelDescriptionFocusNode,
    );
  }

  Widget _buildSimpleEntryEditor(
    BuildContext context, {
    required String title,
    required String description,
    NameType? nameType,
  }) {
    // 图鉴四类共用一个空状态：四种「还没有选中势力/生物/物品/技能」在合并后
    // 只是同一个面板的不同落点，对用户是同一件事。用整句而不是 `{type}` 插值，
    // 因为「选择一个图鉴」「新建图鉴」都不通。
    final isCompendium = isCompendiumSection(selection.section);
    final typeLabel = _labelForSection(context, selection.section);
    final hasCompendiumEntries = isCompendium && _currentEntries().isNotEmpty;
    final hideMetadataInEditor =
        selection.section == NovelWorkspaceSection.materials &&
        !selection.isCreating;
    return WorkspaceEntryEditor(
      selectedItemId: selection.itemId,
      isCreating: selection.isCreating,
      entries: _currentEntries(),
      title: title,
      description: description,
      typeLabel: typeLabel,
      emptyStateTitle: isCompendium
          ? context.t(LocaleKeys.workspaceCompendiumNoSelection)
          : null,
      emptyStateMessage: isCompendium
          ? context.t(
              hasCompendiumEntries
                  ? LocaleKeys.workspaceCompendiumSelectToEdit
                  : LocaleKeys.workspaceCompendiumCreateFirst,
            )
          : null,
      categoryHint: context.t(_entryCategoryHintLocaleKey(selection.section)),
      newEntryLabel: context.t(
        isCompendium
            ? LocaleKeys.workspaceNewCompendiumEntry
            : _newEntryLocaleKey(selection.section),
      ),
      titleController: entryTitleController,
      contentController: entryContentController,
      categoryController: entryCategoryController,
      titleFocusNode: entryTitleFocusNode,
      contentFocusNode: entryContentFocusNode,
      categoryFocusNode: entryCategoryFocusNode,
      showMetadataFields: !hideMetadataInEditor,
      titleErrorText: selection.isCreating
          ? createFieldError
          : entryTitleFieldError,
      onCreateEntry: onCreateEntry,
      editorFontFamily: editorFontFamily,
      editorFontSize: editorFontSize,
      nameAssistantAiService: nameAssistantAiService,
      novel: novel,
      nameType: nameType,
      photos: isCompendium ? itemPhotos : null,
      isPhotoAdding: isCompendium && isItemPhotoAdding,
      isImageGenerationConfigured:
          !selection.isCreating && isImageGenerationConfigured,
      onAddPhoto: isCompendium ? onAddItemPhoto : null,
      onRemovePhoto: isCompendium ? onRemoveItemPhoto : null,
      onGeneratePhoto: selection.section == NovelWorkspaceSection.items
          ? onGenerateItemPhoto
          : null,
    );
  }

  Widget _buildCharacterEditor(BuildContext context) {
    return characterEditor;
  }

  Widget _buildForeshadowingEditor(BuildContext context) {
    return ForeshadowingEditor(
      selectedItemId: selection.itemId,
      isCreating: selection.isCreating,
      foreshadowings: foreshadowings,
      titleController: entryTitleController,
      setupController: foreshadowSetupController,
      payoffController: foreshadowPayoffController,
      titleFocusNode: foreshadowTitleFocusNode,
      setupFocusNode: foreshadowSetupFocusNode,
      payoffFocusNode: foreshadowPayoffFocusNode,
      titleErrorText: selection.isCreating
          ? createFieldError
          : entryTitleFieldError,
      selectedStatus: selectedStatus,
      onStatusChanged: onStatusChanged,
      positions: foreshadowPositions,
      onPositionsChanged: onForeshadowPositionsChanged,
      onCreateForeshadowing: onCreateEntry,
      editorFontFamily: editorFontFamily,
      databasePath: databasePath,
      onNavigateToChapter: onNavigateToChapter,
      onNavigateToPosition: (target) {
        if (target.scene == null) {
          onNavigateToChapter?.call(target.id);
          return;
        }
        final path = novel.contentDatabasePath;
        if (path == null) {
          return;
        }
        // 全程同步：`read(autoDisposeProvider.future)` 没有监听者时会随读取一起
        // 释放，future 等不到值，点击表现为毫无反应。family 参数取 novel 自身，
        // 与消费方 ScreenplayScriptRegion 一致。
        final container = ProviderScope.containerOf(context);
        final provider = screenplayWorkspaceStateControllerProvider(
          novel.id,
          path,
        );
        container
            .read(provider.notifier)
            .update(
              container
                  .read(provider)
                  .copyWith(
                    section: ScreenplayWorkspaceSection.script,
                    seasonId: target.seasonId,
                    episodeId: target.scene!.episodeId,
                    sceneId: target.id,
                  ),
            );
        container
            .read(workspaceNavigationProvider.notifier)
            .request(
              WorkspaceNavigationRequest(
                section: NovelWorkspaceSection.screenplay_script,
                itemId: target.id,
              ),
            );
      },
    );
  }

  Widget _buildEntityGraphPanel(BuildContext context) {
    if (databasePath == null) {
      return Center(
        child: Text(context.t(LocaleKeys.workspaceDatabasePathLoadFailed)),
      );
    }

    return EntityGraphPanel(
      novelId: novel.id,
      databasePath: databasePath!,
      selectedEntityKey: selection.itemId,
      onSelectedEntityKeyChanged: (entityKey) {
        onSelectionChanged(
          WorkspaceSelection(
            section: NovelWorkspaceSection.entity_graph,
            itemId: entityKey,
          ),
        );
      },
    );
  }

  /// 画布嵌在工作区主内容区，复用工作区那一个聊天面板（不再单开路由页）。
  Widget _buildCanvasPanel(BuildContext context) {
    final canvasId = selection.itemId;
    final path = databasePath;
    if (canvasId == null || canvasId.isEmpty || path == null) {
      return _buildCanvasEmptyState(context);
    }
    return CanvasRegion(
      canvasId: canvasId,
      databasePath: path,
      workId: novel.id,
      exportSource: (id: novel.id, contentKind: novel.contentKind),
    );
  }

  Future<void> _saveCanvas(BuildContext context, WidgetRef ref) async {
    final canvasId = selection.itemId;
    final path = databasePath;
    if (canvasId == null || path == null) {
      return;
    }
    try {
      await ref
          .read(canvasServiceProvider(path))
          .refreshReferenceTitlesForCanvas(canvasId);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.commonSaved))),
        );
      }
    } catch (error, stackTrace) {
      _log.error(
        'Canvas save failed id=$canvasId',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
        );
      }
    }
  }

  Widget _buildCanvasEmptyState(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.x3l),
        child: Text(
          context.t(LocaleKeys.canvasEmptyHint),
          style: typo.ui.copyWith(color: colors.textMuted),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildMapsPanel(BuildContext context) {
    if (databasePath == null) {
      return Center(
        child: Text(context.t(LocaleKeys.workspaceDatabasePathLoadFailed)),
      );
    }

    return MapStudioPage(
      novelId: novel.id,
      databasePath: databasePath!,
      worldId: selection.itemId,
      onWorldSelected: (worldId) {
        onSelectionChanged(
          WorkspaceSelection(
            section: NovelWorkspaceSection.maps,
            itemId: worldId,
          ),
        );
      },
    );
  }

  Widget _buildEditorToolbar(
    BuildContext context, {
    required bool isSaving,
    required Future<void> Function() onSave,
    VoidCallback? onDiscardCreateDraft,
    required bool selectedCanvasLocked,
  }) {
    final resourceId = selection.itemId;
    final dbPath = databasePath;
    final showHistoryButton =
        resourceId != null &&
        dbPath != null &&
        selection.section != NovelWorkspaceSection.overview &&
        selection.section != NovelWorkspaceSection.novel_description &&
        selection.section != NovelWorkspaceSection.outlines &&
        selection.section != NovelWorkspaceSection.chapters &&
        selection.section != NovelWorkspaceSection.canvas;

    final isLocked =
        selection.section == NovelWorkspaceSection.canvas &&
        selectedCanvasLocked;
    final showEditorSettingsButton =
        selection.section == NovelWorkspaceSection.chapters;
    final selectedChapter = selection.section == NovelWorkspaceSection.chapters
        ? chapters
              .where((chapter) => chapter.id == selection.itemId)
              .firstOrNull
        : null;
    final showChapterPreviewButton =
        selectedChapter != null && !selectedChapter.isVolume;
    final showChapterCopyButton = showChapterPreviewButton;

    return Align(
      alignment: Alignment.centerRight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selection.isCreating) ...[
            Text(
              context.t(LocaleKeys.commonUnsaved),
              style: RevericTheme.typographyOf(context).uiSmall.copyWith(
                color: RevericTheme.colorsOf(context).textMuted,
              ),
            ),
            const SizedBox(width: RevericSpacing.sm),
            TextButton(
              onPressed: isSaving ? null : onDiscardCreateDraft,
              child: Text(context.t(LocaleKeys.commonDiscard)),
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          if (showHistoryButton) ...[
            ResourceHistoryButton(
              novelId: novel.id,
              databasePath: dbPath,
              resourceId: resourceId,
              resourceLabel: _resourceHistoryLabel(context),
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          if (showChapterPreviewButton) ...[
            _ChapterUndoControls(
              titleUndoController: chapterTitleUndoController,
              outlineUndoController: chapterOutlineUndoController,
              contentUndoController: chapterContentUndoController,
              titleFocusNode: chapterTitleFocusNode,
              outlineFocusNode: chapterOutlineFocusNode,
              contentFocusNode: chapterContentFocusNode,
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          if (showChapterCopyButton) ...[
            IconButton(
              tooltip: context.t(LocaleKeys.workspaceChapterCopy),
              icon: RevericIcon(
                RevericIcons.copy_outlined,
                size: 18,
                color: RevericTheme.colorsOf(context).textMuted,
              ),
              onPressed: () {
                showChapterCopyReplace(
                  context,
                  contentController: chapterContentController,
                );
              },
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          if (showEditorSettingsButton) ...[
            IconButton(
              tooltip: context.t(LocaleKeys.settingsFonts),
              icon: RevericIcon(
                RevericIcons.settings_outlined,
                size: 18,
                color: RevericTheme.colorsOf(context).textMuted,
              ),
              onPressed: () {
                showSettingsSectionDialog(context, 'editor');
              },
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          if (supportsDesktopNarration &&
              showChapterPreviewButton &&
              dbPath != null) ...[
            ChapterNarrationButton(
              workId: novel.id,
              databasePath: dbPath,
              controller: chapterContentController,
              isChapterReady: selectedChapterDetails?.id == resourceId,
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          if (showChapterPreviewButton) ...[
            IconButton(
              tooltip: context.t(LocaleKeys.workspacePreview),
              onPressed: () {
                showDialog<void>(
                  context: context,
                  builder: (_) => ChapterPreviewDialog(
                    chapterTitle: chapterTitleController.text,
                    chapterContent: chapterContentController.text,
                  ),
                );
              },
              icon: RevericIcon(
                RevericIcons.visibility_outlined,
                size: 18,
                color: RevericTheme.colorsOf(context).textMuted,
              ),
            ),
            const SizedBox(width: RevericSpacing.sm),
          ],
          _ShortcutActionsMenu(
            location: _shortcutLocationForSelection(),
            onRunShortcutAction: onRunShortcutAction,
          ),
          const SizedBox(width: RevericSpacing.sm),
          if (selection.section == NovelWorkspaceSection.chapters ||
              selection.section == NovelWorkspaceSection.canvas)
            NovelWorkspaceSaveButton(onSave: onSave, isLocked: isLocked)
          else
            FilledButton(
              onPressed: (isSaving || isLocked) ? null : onSave,
              child: Text(
                isSaving
                    ? context.t(LocaleKeys.commonSaving)
                    : context.t(LocaleKeys.commonSave),
              ),
            ),
        ],
      ),
    );
  }

  AiShortcutActionLocation? _shortcutLocationForSelection() {
    if (selection.isCreating) {
      return null;
    }
    switch (selection.section) {
      case NovelWorkspaceSection.novel_description:
        return AiShortcutActionLocation.novel_description;
      case NovelWorkspaceSection.chapters:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.chapter;
      case NovelWorkspaceSection.outlines:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.outline;
      case NovelWorkspaceSection.lore:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.worldbuilding;
      case NovelWorkspaceSection.materials:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.material;
      case NovelWorkspaceSection.characters:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.character;
      case NovelWorkspaceSection.skills:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.skill_entry;
      case NovelWorkspaceSection.items:
        return selection.itemId == null ? null : AiShortcutActionLocation.item;
      case NovelWorkspaceSection.factions:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.faction;
      case NovelWorkspaceSection.creatures:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.creature;
      case NovelWorkspaceSection.foreshadowings:
        return selection.itemId == null
            ? null
            : AiShortcutActionLocation.foreshadowing;
      case NovelWorkspaceSection.overview:
      case NovelWorkspaceSection.maps:
      case NovelWorkspaceSection.world_manual:
      case NovelWorkspaceSection.entity_graph:
      case NovelWorkspaceSection.story_progress:
      case NovelWorkspaceSection.canvas:
      case NovelWorkspaceSection.screenplay_script:
      case NovelWorkspaceSection.screenplay_outline:
      case NovelWorkspaceSection.storyboard:
      case NovelWorkspaceSection.screenplay_scenes:
        return null;
    }
  }

  bool _showsHeaderActions() {
    if (selection.section == NovelWorkspaceSection.maps) {
      return false;
    }
    if (selection.isCreating) {
      return true;
    }
    if (selection.section != NovelWorkspaceSection.overview &&
        selection.section != NovelWorkspaceSection.novel_description &&
        selection.itemId == null) {
      return false;
    }

    if (selection.section == NovelWorkspaceSection.lore ||
        selection.section == NovelWorkspaceSection.outlines ||
        selection.section == NovelWorkspaceSection.materials) {
      final currentEntriesList = _currentEntries();
      dynamic currentEntry;
      for (final entry in currentEntriesList) {
        if (entry is OutlineDraft) {
          if (entry.documentId == selection.itemId) {
            currentEntry = entry;
            break;
          }
        } else if (entry.id == selection.itemId) {
          currentEntry = entry;
          break;
        }
      }

      if (currentEntry != null &&
          currentEntry is Document &&
          currentEntry.isFolder) {
        return false;
      }
    }

    switch (selection.section) {
      case NovelWorkspaceSection.overview:
      case NovelWorkspaceSection.maps:
        return false;
      case NovelWorkspaceSection.novel_description:
        return true;
      case NovelWorkspaceSection.chapters:
      case NovelWorkspaceSection.lore:
      case NovelWorkspaceSection.outlines:
      case NovelWorkspaceSection.materials:
      case NovelWorkspaceSection.characters:
      case NovelWorkspaceSection.skills:
      case NovelWorkspaceSection.items:
      case NovelWorkspaceSection.factions:
      case NovelWorkspaceSection.creatures:
      case NovelWorkspaceSection.foreshadowings:
        return true;
      case NovelWorkspaceSection.entity_graph:
      case NovelWorkspaceSection.story_progress:
      case NovelWorkspaceSection.world_manual:
      case NovelWorkspaceSection.screenplay_script:
      case NovelWorkspaceSection.screenplay_outline:
      case NovelWorkspaceSection.storyboard:
      case NovelWorkspaceSection.screenplay_scenes:
        return false;
      case NovelWorkspaceSection.canvas:
        return true;
    }
  }

  /// 页面级 AI 创作按钮的显示条件：仅在世界观/角色/大纲/章节四个内容页，
  /// 且当前不处于"新建条目"编辑态时显示。不依赖 itemId。
  bool _showsPageLevelAiCreate() {
    if (selection.isCreating) {
      return false;
    }
    return switch (selection.section) {
      NovelWorkspaceSection.lore ||
      NovelWorkspaceSection.characters ||
      NovelWorkspaceSection.outlines ||
      NovelWorkspaceSection.chapters => true,
      _ => false,
    };
  }

  /// 将当前 section 映射到 [pageLevelAiShortcutActions] 中对应的动作 id。
  String _pageLevelAiActionId() {
    return switch (selection.section) {
      NovelWorkspaceSection.lore => 'page_worldbuilding_create',
      NovelWorkspaceSection.characters => 'page_character_create',
      NovelWorkspaceSection.outlines => 'page_outline_create',
      NovelWorkspaceSection.chapters => 'page_chapter_create',
      _ => '',
    };
  }

  // ---------------------------------------------------------------------------
  // AI 批量直调（补齐章纲 / 角色阵容 / 伏笔台账 / 素材卡片）
  //
  // 与页面级 sparkle 按钮的区别：那个走 agent 会话、由模型自己调工具写库；
  // 这里直调模型拿严格 JSON，由代码写库，不占用对话，也不依赖模型记得调工具。
  // ---------------------------------------------------------------------------

  /// 哪些页面显示「AI 批量生成」入口；null 表示该页没有。
  String? _aiBatchLabelKey() {
    if (selection.isCreating) {
      return null;
    }
    return _aiBatchLabelKeyForSection(selection.section);
  }

  /// section → AI 批量动作标签。总纲页的「同步」入口跨板块调用时也用它取标题。
  String? _aiBatchLabelKeyForSection(NovelWorkspaceSection section) {
    return switch (section) {
      NovelWorkspaceSection.chapters => LocaleKeys.aiBatchFillOutlines,
      NovelWorkspaceSection.characters => LocaleKeys.aiBatchGenerateCharacters,
      NovelWorkspaceSection.foreshadowings =>
        LocaleKeys.aiBatchGenerateForeshadowings,
      NovelWorkspaceSection.materials => LocaleKeys.aiBatchGenerateMaterials,
      _ => null,
    };
  }

  void _showAiBatchToast(
    BuildContext context,
    String message, {
    int? maxLines,
  }) {
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          maxLines: maxLines,
          overflow: maxLines == null
              ? TextOverflow.clip
              : TextOverflow.ellipsis,
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// 批次结束后的辅助 toast：完整结果留在进度弹窗的结果态里，
  /// 这里只给一行摘要 + 最多两行聚合去重后的失败概要，控制在 3 行以内。
  void _showAiBatchResult(BuildContext context, AiBatchOutcome outcome) {
    final lines = <String>[];
    if (outcome.error != null) {
      lines.add(describeGenerationError(outcome.error!));
    } else if (outcome.aborted) {
      lines.add(
        context.t(
          LocaleKeys.aiBatchAbortedSummary,
          namedArgs: {'done': '${outcome.done}'},
        ),
      );
    } else {
      lines.add(
        context.t(
          LocaleKeys.aiBatchResultSummary,
          namedArgs: {
            'done': '${outcome.done}',
            'total': '${outcome.total}',
            'failed': '${outcome.failures.length}',
          },
        ),
      );
    }
    // 逐条拼明细会把同一条错误连贴数遍，这里按错误文本聚合后最多再占两行。
    for (final detail in summarizeAiBatchFailures(
      context,
      outcome.failures,
      maxLines: 2,
    )) {
      if (lines.length >= 3) {
        break;
      }
      lines.add(detail);
    }
    _showAiBatchToast(context, lines.join('\n'), maxLines: 3);
  }

  /// [targetSection] 由总纲页「同步」入口传入，跨板块执行既有 AI 批量；
  /// 不传则按当前选中板块执行。
  Future<void> _runAiBatchGeneration(
    BuildContext context,
    WidgetRef ref, {
    NovelWorkspaceSection? targetSection,
  }) async {
    // 整体兜底：unawaited 的 Future 抛错不会有任何界面反馈，这里必须接住。
    try {
      final path = databasePath;
      final aiClient = nameAssistantAiService;
      final section = targetSection ?? selection.section;
      _log.info(
        '[AiBatch] request section=${section.name} '
        'aiReady=${aiClient != null} dbReady=${path != null}',
      );
      if (path == null || aiClient == null) {
        _showAiBatchToast(context, context.t(LocaleKeys.aiBatchNoAiService));
        return;
      }
      final labelKey = targetSection == null
          ? _aiBatchLabelKey()
          : _aiBatchLabelKeyForSection(section);
      if (labelKey == null) {
        return;
      }
      if (section == NovelWorkspaceSection.chapters) {
        final pending = chapters.where(needsOutlineFormation).length;
        _log.info(
          '[AiBatch] chapters total=${chapters.length} pending=$pending',
        );
        if (pending == 0) {
          _showAiBatchToast(
            context,
            context.t(LocaleKeys.aiBatchNoPendingChapters),
          );
          return;
        }
      }
      final contentService = ref.read(
        workContentServiceProvider((path: path, novelId: novel.id)),
      );
      // goal / 文风要在弹模态之前读好——WidgetRef 跨 await 后可能已失效。
      final goal = await readNovelGoal(ref.read(appDatabaseProvider), novel.id);
      final styleSample = await ref.read(novelStyleProvider(novel.id).future);
      final styleProfile = await ref.read(
        novelStyleProfileProvider(novel.id).future,
      );
      if (!context.mounted) {
        _log.warning('[AiBatch] context unmounted before progress dialog');
        return;
      }
      final outcome = await showAiBatchProgressDialog(
        context,
        title: context.t(labelKey),
        run: (onProgress, cancellation) => _executeAiBatchGeneration(
          section: section,
          contentService: contentService,
          aiClient: aiClient,
          onProgress: onProgress,
          cancellation: cancellation,
          goal: goal,
          styleSample: styleSample,
          styleProfile: styleProfile,
        ),
      );
      if (!context.mounted) {
        _log.warning('[AiBatch] context unmounted after batch finished');
        return;
      }
      _showAiBatchResult(context, outcome);
    } catch (error, stackTrace) {
      _log.error(
        '[AiBatch] launch failed: $error',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        _showAiBatchToast(context, describeGenerationError(error));
      }
    }
  }

  Future<AiBatchOutcome> _executeAiBatchGeneration({
    required NovelWorkspaceSection section,
    required NovelContentService contentService,
    required AiClient aiClient,
    required void Function(int done, int total) onProgress,
    required AgentCancellationToken cancellation,
    required NovelGoal? goal,
    required String? styleSample,
    required StyleAiProfile? styleProfile,
  }) async {
    switch (section) {
      case NovelWorkspaceSection.chapters:
        final result = await fillMissingChapterOutlines(
          aiClient: aiClient,
          contentService: contentService,
          novel: novel,
          chapters: chapters,
          characters: characterProfiles,
          lore: worldbuildingEntries,
          foreshadowings: foreshadowings,
          materials: materialEntries,
          goal: goal,
          styleSample: styleSample,
          styleProfile: styleProfile,
          onProgress: onProgress,
          cancellation: cancellation,
        );
        return AiBatchOutcome(
          done: result.filled,
          total: result.filled + result.failed.length + result.pending,
          failures: result.failed
              .map((failure) => '${failure.title}：${failure.error}')
              .toList(),
          aborted: result.aborted,
        );
      case NovelWorkspaceSection.characters:
        final result = await generateCharacterRoster(
          aiClient: aiClient,
          contentService: contentService,
          novel: novel,
          chapters: chapters,
          existing: characterProfiles,
          lore: worldbuildingEntries,
          outlines: outlineEntries,
          goal: goal,
          cancellation: cancellation,
        );
        return AiBatchOutcome(
          done: result.created,
          total: result.created + result.failures.length,
          failures: result.failures,
        );
      case NovelWorkspaceSection.foreshadowings:
        final result = await generateForeshadowingPlan(
          aiClient: aiClient,
          contentService: contentService,
          novel: novel,
          chapters: chapters,
          existing: characterProfiles,
          existingForeshadowings: foreshadowings,
          lore: worldbuildingEntries,
          outlines: outlineEntries,
          goal: goal,
          cancellation: cancellation,
        );
        return AiBatchOutcome(
          done: result.created,
          total: result.created + result.failures.length,
          failures: result.failures,
        );
      case NovelWorkspaceSection.materials:
        final result = await generateMaterialCards(
          aiClient: aiClient,
          documentsService: contentService.documentsService,
          novel: novel,
          chapters: chapters,
          characters: characterProfiles,
          lore: worldbuildingEntries,
          existingMaterials: materialEntries,
          outlines: outlineEntries,
          goal: goal,
          cancellation: cancellation,
        );
        return AiBatchOutcome(
          done: result.created,
          total: result.created + result.failures.length,
          failures: result.failures,
        );
      default:
        return const AiBatchOutcome(
          done: 0,
          total: 0,
          error: 'unsupported section for AI batch generation',
        );
    }
  }

  Widget _buildStatusBar(
    BuildContext context, {
    required bool appBackgroundActive,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final selectedChapter = selection.section == NovelWorkspaceSection.chapters
        ? chapters
              .where((chapter) => chapter.id == selection.itemId)
              .firstOrNull
        : null;
    final showChapterMetrics =
        selectedChapter != null && !selectedChapter.isVolume;
    final showHistoryButton =
        selection.section != NovelWorkspaceSection.entity_graph;

    // 剧本正文的统计（自动保存 / 集 / 页 / 时长 / 场 / 台词）也落在这一条上：
    // mockup 里剧本只有一条底栏，统计在左、「历史」在右。分区自己再画一条
    // 就会和这一条上下叠成两层。
    final showScriptStatus =
        selection.section == NovelWorkspaceSection.screenplay_script &&
        novel.contentKind == contentKindScreenplay &&
        novel.contentDatabasePath != null;
    final showProductionStatus =
        selection.section == NovelWorkspaceSection.storyboard &&
        novel.contentDatabasePath != null;
    final primaryStatus = showScriptStatus
        ? ScreenplayScriptStatusItems(novel: novel)
        : showProductionStatus
        ? ProductionStatusItems(novel: novel)
        : selectedChapter == null
        ? const SizedBox.shrink()
        : NovelWorkspaceAutoSaveStatus(savedSignal: chapterAutoSaveFeedback);
    final secondaryStatus = showChapterMetrics
        ? NovelWorkspaceChapterStatusMetrics(
            controller: chapterContentController,
          )
        : null;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showChapterMetrics) ...[
          _StatusBarPunctuationReplaceButton(
            controller: chapterContentController,
            onSave: onSaveChapter,
          ),
          const SizedBox(width: RevericSpacing.md),
          _StatusBarAutoFormatButton(
            controller: chapterContentController,
            onSave: onSaveChapter,
            databasePath: databasePath,
            novelId: novel.id,
          ),
          const SizedBox(width: RevericSpacing.md),
        ],
        _PendingChangesBadge(
          databasePath: databasePath,
          onViewPendingChanges: onViewPendingChanges,
        ),
        if (showHistoryButton)
          TextButton.icon(
            onPressed: onViewHistory,
            icon: const RevericIcon(RevericIcons.history_rounded, size: 14),
            label: Text(context.t(LocaleKeys.historyOpen)),
            style: TextButton.styleFrom(
              foregroundColor: colors.textMuted,
              padding: const EdgeInsets.symmetric(
                horizontal: RevericSpacing.sm,
              ),
              minimumSize: const Size(0, RevericSizes.buttonHeightSm),
              textStyle: typo.uiTiny,
            ),
          ),
      ],
    );

    return Container(
      color: appChromeBackgroundColor(
        colors,
        appBackgroundActive,
        colors.surface,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.x3l,
        vertical: RevericSpacing.sm,
      ),
      child: NovelWorkspaceStatusBarLayout(
        primaryStatus: primaryStatus,
        secondaryStatus: secondaryStatus,
        actions: actions,
      ),
    );
  }

  Widget _breadcrumb(
    BuildContext context,
    String label, {
    bool active = false,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Text(
      label,
      style: (active ? typo.uiMedium : typo.ui).copyWith(
        color: active ? colors.textPrimary : colors.textMuted,
      ),
      // 面包屑挤在 48px 标题栏带里，必须单行 ellipsis 截断，
      // 否则窄面板下文字会溢出到右侧工具栏底下造成误点。
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _separator(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
      child: Text('>', style: typo.ui.copyWith(color: colors.textSubtle)),
    );
  }

  List<dynamic> _currentEntries() {
    switch (selection.section) {
      case NovelWorkspaceSection.novel_description:
        return const <dynamic>[];
      case NovelWorkspaceSection.entity_graph:
        return const <dynamic>[];
      case NovelWorkspaceSection.story_progress:
        return const <dynamic>[];
      case NovelWorkspaceSection.maps:
        return const <dynamic>[];
      case NovelWorkspaceSection.lore:
        return worldbuildingEntries;
      case NovelWorkspaceSection.outlines:
        return outlineEntries;
      case NovelWorkspaceSection.materials:
        return materialEntries;
      case NovelWorkspaceSection.characters:
        return characterProfiles;
      case NovelWorkspaceSection.skills:
        return skillEntries;
      case NovelWorkspaceSection.items:
        return items;
      case NovelWorkspaceSection.factions:
        return factionEntries;
      case NovelWorkspaceSection.creatures:
        return creatureEntries;
      case NovelWorkspaceSection.foreshadowings:
        return foreshadowings;
      case NovelWorkspaceSection.chapters:
        return chapters;
      case NovelWorkspaceSection.overview:
      case NovelWorkspaceSection.canvas:
      case NovelWorkspaceSection.world_manual:
      case NovelWorkspaceSection.screenplay_script:
      case NovelWorkspaceSection.screenplay_outline:
      case NovelWorkspaceSection.storyboard:
      case NovelWorkspaceSection.screenplay_scenes:
        return const <dynamic>[];
    }
  }

  String _labelForSection(BuildContext context, NovelWorkspaceSection section) {
    return context.t(sectionLocaleKey(section));
  }

  String _newEntryLocaleKey(NovelWorkspaceSection section) {
    return switch (section) {
      NovelWorkspaceSection.lore => LocaleKeys.workspaceNewWorldbuilding,
      NovelWorkspaceSection.outlines => LocaleKeys.workspaceNewOutline,
      NovelWorkspaceSection.materials => LocaleKeys.workspaceNewMaterial,
      NovelWorkspaceSection.skills => LocaleKeys.workspaceNewSkill,
      NovelWorkspaceSection.items => LocaleKeys.workspaceNewItem,
      NovelWorkspaceSection.factions => LocaleKeys.workspaceNewFaction,
      NovelWorkspaceSection.creatures => LocaleKeys.workspaceNewCreature,
      NovelWorkspaceSection.characters => LocaleKeys.workspaceNewCharacter,
      NovelWorkspaceSection.foreshadowings =>
        LocaleKeys.workspaceNewForeshadowing,
      _ => LocaleKeys.workspaceNewEntry,
    };
  }

  String _entryCategoryHintLocaleKey(NovelWorkspaceSection section) {
    return switch (section) {
      NovelWorkspaceSection.lore => LocaleKeys.workspaceEntryCategoryLoreHint,
      NovelWorkspaceSection.materials =>
        LocaleKeys.workspaceEntryCategoryMaterialsHint,
      NovelWorkspaceSection.skills =>
        LocaleKeys.workspaceEntryCategorySkillsHint,
      NovelWorkspaceSection.items => LocaleKeys.workspaceEntryCategoryItemsHint,
      NovelWorkspaceSection.factions =>
        LocaleKeys.workspaceEntryCategoryFactionsHint,
      NovelWorkspaceSection.creatures =>
        LocaleKeys.workspaceEntryCategoryCreaturesHint,
      _ => LocaleKeys.workspaceEntryCategoryHint,
    };
  }

  String _selectedItemLabel(
    BuildContext context, {
    String? selectedCanvasName,
  }) {
    final itemId = selection.itemId!;
    switch (selection.section) {
      case NovelWorkspaceSection.novel_description:
        return context.t(LocaleKeys.workspaceNovelDescription);
      case NovelWorkspaceSection.entity_graph:
        return _entityGraphSelectedLabel(context, itemId);
      case NovelWorkspaceSection.maps:
        return context.t(LocaleKeys.workspaceMaps);
      case NovelWorkspaceSection.chapters:
        final chapter = chapters
            .where((entry) => entry.id == itemId)
            .firstOrNull;
        if (chapter == null) {
          return context.t(LocaleKeys.workspaceChapters);
        }
        return _chapterBreadcrumbLabel(context, chapter);
      case NovelWorkspaceSection.lore:
        return worldbuildingEntries
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceLore);
      case NovelWorkspaceSection.outlines:
        return outlineEntries
                .where((entry) => entry.documentId == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceOutlines);
      case NovelWorkspaceSection.materials:
        return materialEntries
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceMaterials);
      case NovelWorkspaceSection.characters:
        return characterProfiles
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.name ??
            context.t(LocaleKeys.workspaceCharacters);
      case NovelWorkspaceSection.skills:
        return skillEntries
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceSkills);
      case NovelWorkspaceSection.items:
        return items.where((entry) => entry.id == itemId).firstOrNull?.title ??
            context.t(LocaleKeys.workspaceItems);
      case NovelWorkspaceSection.factions:
        return factionEntries
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceFactions);
      case NovelWorkspaceSection.creatures:
        return creatureEntries
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceCreatures);
      case NovelWorkspaceSection.foreshadowings:
        return foreshadowings
                .where((entry) => entry.id == itemId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceForeshadowings);
      case NovelWorkspaceSection.overview:
        return context.t(LocaleKeys.workspaceOverview);
      case NovelWorkspaceSection.story_progress:
        return context.t(LocaleKeys.workspaceStoryProgress);
      case NovelWorkspaceSection.world_manual:
        return context.t(LocaleKeys.workspaceWorldManual);
      case NovelWorkspaceSection.canvas:
        return selectedCanvasName ?? context.t(LocaleKeys.workspaceCanvas);
      case NovelWorkspaceSection.screenplay_script:
      case NovelWorkspaceSection.screenplay_outline:
      case NovelWorkspaceSection.storyboard:
      case NovelWorkspaceSection.screenplay_scenes:
        return context.t(sectionLocaleKey(selection.section));
    }
  }

  String _chapterBreadcrumbLabel(BuildContext context, Chapter chapter) {
    final title = chapter.title?.trim() ?? '';
    // 标题自带章号（导入的老稿）时直接用标题，避免「第120章 · 第120章 昭陵」。
    if (chapter.titleHasChapterNumber) {
      return title;
    }
    final prefix = _chapterBreadcrumbPrefix(context, chapter);
    if (title.isEmpty) {
      return prefix;
    }
    return '$prefix · $title';
  }

  String _chapterBreadcrumbPrefix(BuildContext context, Chapter chapter) {
    if (chapter.isVolume) {
      final volumeNum = chapter.volumeNum;
      if (volumeNum == null) {
        return context.t(LocaleKeys.workspaceVolume);
      }
      return context.t(
        LocaleKeys.workspaceVolumeNumber,
        namedArgs: {'number': '$volumeNum'},
      );
    }
    if (chapter.isExtra) {
      return context.t(LocaleKeys.workspaceExtra);
    }
    return context.t(
      LocaleKeys.commonChapterNumber,
      namedArgs: {'number': '${chapter.chapterNum ?? "?"}'},
    );
  }

  String _resourceHistoryLabel(BuildContext context) {
    final itemId = selection.itemId;
    if (itemId == null) {
      return _labelForSection(context, selection.section);
    }
    return _selectedItemLabel(context);
  }

  String _entityGraphSelectedLabel(BuildContext context, String entityKey) {
    final parts = entityKey.split('_');
    if (parts.length < 2) {
      return context.t(LocaleKeys.workspaceEntityGraph);
    }
    final entityType = parts.first;
    final entityId = parts.sublist(1).join('_');
    switch (entityType) {
      case entityTypeCharacter:
        return characterProfiles
                .where((entry) => entry.id == entityId)
                .firstOrNull
                ?.name ??
            context.t(LocaleKeys.workspaceEntityGraph);
      case entityTypeFaction:
        return factionEntries
                .where((entry) => entry.id == entityId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceEntityGraph);
      case entityTypeSkill:
        return skillEntries
                .where((entry) => entry.id == entityId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceEntityGraph);
      case entityTypeItem:
        return items
                .where((entry) => entry.id == entityId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceEntityGraph);
      case entityTypeCreature:
        return creatureEntries
                .where((entry) => entry.id == entityId)
                .firstOrNull
                ?.title ??
            context.t(LocaleKeys.workspaceEntityGraph);
      case entityTypeLocation:
        return locations
                .where((entry) => entry.id == entityId)
                .firstOrNull
                ?.name ??
            context.t(LocaleKeys.workspaceEntityGraph);
      default:
        return context.t(LocaleKeys.workspaceEntityGraph);
    }
  }
}

class _ShortcutActionsMenu extends ConsumerWidget {
  const _ShortcutActionsMenu({
    required this.location,
    required this.onRunShortcutAction,
  });

  final AiShortcutActionLocation? location;
  final ValueChanged<AiShortcutActionDefinition>? onRunShortcutAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shortcutLocation = location;
    if (shortcutLocation == null || onRunShortcutAction == null) {
      return const SizedBox.shrink();
    }
    final actions = ref.watch(
      enabledAiShortcutActionsForLocationProvider(shortcutLocation),
    );
    if (actions.isEmpty) {
      return const SizedBox.shrink();
    }
    return RevericIconButton(
      icon: RevericIcons.rocket_launch_outlined,
      tooltip: context.t(LocaleKeys.agentShortcutTitle),
      onPressed: () {
        final box = context.findRenderObject()! as RenderBox;
        showRevericContextMenu(
          context: context,
          position: box.localToGlobal(Offset(0, box.size.height)),
          entries: [
            for (final action in actions)
              RevericMenuItem(
                label: action.name,
                icon: RevericIcons.rocket_launch_outlined,
                onTap: () => onRunShortcutAction!(action),
              ),
          ],
        );
      },
    );
  }
}

@visibleForTesting
class NovelWorkspaceAutoSaveStatus extends StatefulWidget {
  const NovelWorkspaceAutoSaveStatus({
    super.key,
    required this.savedSignal,
    this.successDisplayDuration = const Duration(milliseconds: 1200),
    this.fadeDuration = const Duration(milliseconds: 180),
    this.now,
  });

  final ValueNotifier<int> savedSignal;
  final Duration successDisplayDuration;
  final Duration fadeDuration;
  final DateTime Function()? now;

  @override
  State<NovelWorkspaceAutoSaveStatus> createState() =>
      _NovelWorkspaceAutoSaveStatusState();
}

class _NovelWorkspaceAutoSaveStatusState
    extends State<NovelWorkspaceAutoSaveStatus> {
  Timer? _resetTimer;
  late int _lastSignal;
  DateTime? _savedAt;
  bool _showSuccess = false;

  @override
  void initState() {
    super.initState();
    _lastSignal = widget.savedSignal.value;
    widget.savedSignal.addListener(_handleSaved);
  }

  @override
  void didUpdateWidget(covariant NovelWorkspaceAutoSaveStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.savedSignal == widget.savedSignal) {
      return;
    }
    oldWidget.savedSignal.removeListener(_handleSaved);
    _lastSignal = widget.savedSignal.value;
    widget.savedSignal.addListener(_handleSaved);
  }

  void _handleSaved() {
    final signal = widget.savedSignal.value;
    if (signal == _lastSignal) {
      return;
    }
    _lastSignal = signal;
    _resetTimer?.cancel();
    setState(() {
      _savedAt = (widget.now ?? DateTime.now)();
      _showSuccess = true;
    });
    _resetTimer = Timer(widget.successDisplayDuration, () {
      if (!mounted) {
        return;
      }
      setState(() {
        _showSuccess = false;
      });
    });
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    widget.savedSignal.removeListener(_handleSaved);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final enabledLabel = context.t(LocaleKeys.workspaceAutoSaveEnabled);
    final succeededLabel = context.t(
      LocaleKeys.workspaceAutoSaveSucceeded,
      namedArgs: {
        'time': _savedAt == null ? '00:00:00' : _formatAutoSaveTime(_savedAt!),
      },
    );
    final sizingSucceededLabel = context.t(
      LocaleKeys.workspaceAutoSaveSucceeded,
      namedArgs: const {'time': '88:88:88'},
    );
    final effectiveFadeDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : widget.fadeDuration;
    final textStyle = typo.uiTiny.copyWith(color: colors.textMuted);

    return Semantics(
      key: const Key('auto-save-status-semantics'),
      liveRegion: _showSuccess,
      label: _showSuccess ? succeededLabel : enabledLabel,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericIcon(
              RevericIcons.save_outlined,
              size: 12,
              color: colors.textMuted,
            ),
            const SizedBox(width: RevericSpacing.xs),
            Stack(
              alignment: Alignment.centerLeft,
              children: [
                Opacity(
                  opacity: 0,
                  child: Text(sizingSucceededLabel, style: textStyle),
                ),
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedOpacity(
                      key: const Key('auto-save-enabled-opacity'),
                      opacity: _showSuccess ? 0 : 1,
                      duration: effectiveFadeDuration,
                      curve: Curves.easeOutQuart,
                      child: Text(enabledLabel, style: textStyle),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedOpacity(
                      key: const Key('auto-save-success-opacity'),
                      opacity: _showSuccess ? 1 : 0,
                      duration: effectiveFadeDuration,
                      curve: Curves.easeOutQuart,
                      child: Text(succeededLabel, style: textStyle),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _formatAutoSaveTime(DateTime value) {
  final local = value.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  final second = local.second.toString().padLeft(2, '0');
  return '$hour:$minute:$second';
}

@visibleForTesting
class NovelWorkspaceStatusBarLayout extends StatelessWidget {
  const NovelWorkspaceStatusBarLayout({
    super.key,
    required this.primaryStatus,
    required this.secondaryStatus,
    required this.actions,
  });

  final Widget primaryStatus;
  final Widget? secondaryStatus;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    // 字数是章节编辑的核心状态，始终保留；空间不足时让操作区换行。
    return OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      spacing: RevericSpacing.x3l,
      overflowAlignment: OverflowBarAlignment.start,
      overflowSpacing: RevericSpacing.sm,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 剧本正文的统计有六项，窄面板下要能折行；Row 直接塞会给子级
            // 无界宽度，Wrap 就永远不折，直接溢出。
            Flexible(child: primaryStatus),
            if (secondaryStatus != null) ...[
              const SizedBox(width: RevericSpacing.x3l),
              secondaryStatus!,
            ],
          ],
        ),
        actions,
      ],
    );
  }
}

/// 待处理变更数量徽标 — 自订阅 workingChanges，仅本徽标随变更重建，
/// 不连坐父级 NovelWorkspacePanel / ChapterEditor。
@visibleForTesting
int countReviewableWorkspaceChanges(Iterable<WorkingChange> changes) {
  return changes
      .where(
        (change) =>
            change.status == workingChangeStatusActive &&
            change.source == workingChangeSourceAi,
      )
      .length;
}

class _PendingChangesBadge extends ConsumerWidget {
  const _PendingChangesBadge({
    required this.databasePath,
    required this.onViewPendingChanges,
  });

  final String? databasePath;
  final VoidCallback onViewPendingChanges;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dbPath = databasePath;
    if (dbPath == null || dbPath.isEmpty) {
      return const SizedBox.shrink();
    }
    final changes = ref.watch(workingChangesProvider(dbPath)).asData?.value;
    final count = changes == null
        ? 0
        : countReviewableWorkspaceChanges(changes);
    if (count <= 0) {
      return const SizedBox.shrink();
    }
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: RevericSpacing.md),
      child: TextButton(
        onPressed: onViewPendingChanges,
        child: Text(
          context.t(
            LocaleKeys.workspaceChangesSummary,
            namedArgs: {'count': '$count'},
          ),
          style: typo.uiTiny.copyWith(color: colors.accent),
        ),
      ),
    );
  }
}

/// 章节编辑即时撤销/重做：每个字段维护独立历史，工具栏只路由到最近聚焦的字段。
class _ChapterUndoControls extends StatefulWidget {
  const _ChapterUndoControls({
    required this.titleUndoController,
    required this.outlineUndoController,
    required this.contentUndoController,
    required this.titleFocusNode,
    required this.outlineFocusNode,
    required this.contentFocusNode,
  });

  final UndoHistoryController titleUndoController;
  final UndoHistoryController outlineUndoController;
  final UndoHistoryController contentUndoController;
  final FocusNode titleFocusNode;
  final FocusNode outlineFocusNode;
  final FocusNode contentFocusNode;

  @override
  State<_ChapterUndoControls> createState() => _ChapterUndoControlsState();
}

class _ChapterUndoControlsState extends State<_ChapterUndoControls> {
  int? _activeFieldIndex;
  late final List<VoidCallback> _focusListeners = List<VoidCallback>.generate(
    3,
    (index) =>
        () => _handleFocusChanged(index),
  );

  List<UndoHistoryController> get _controllers => [
    widget.titleUndoController,
    widget.outlineUndoController,
    widget.contentUndoController,
  ];

  List<FocusNode> get _focusNodes => [
    widget.titleFocusNode,
    widget.outlineFocusNode,
    widget.contentFocusNode,
  ];

  @override
  void initState() {
    super.initState();
    _attachListeners();
  }

  @override
  void didUpdateWidget(covariant _ChapterUndoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllersChanged =
        oldWidget.titleUndoController != widget.titleUndoController ||
        oldWidget.outlineUndoController != widget.outlineUndoController ||
        oldWidget.contentUndoController != widget.contentUndoController;
    final focusNodesChanged =
        oldWidget.titleFocusNode != widget.titleFocusNode ||
        oldWidget.outlineFocusNode != widget.outlineFocusNode ||
        oldWidget.contentFocusNode != widget.contentFocusNode;
    if (!controllersChanged && !focusNodesChanged) {
      return;
    }
    _detachListeners(oldWidget);
    _activeFieldIndex = null;
    _attachListeners();
  }

  @override
  void dispose() {
    _detachListeners(widget);
    super.dispose();
  }

  void _attachListeners() {
    for (var index = 0; index < _focusNodes.length; index++) {
      _focusNodes[index].addListener(_focusListeners[index]);
      _controllers[index].addListener(_handleUndoHistoryChanged);
      if (_focusNodes[index].hasFocus) {
        _activeFieldIndex = index;
      }
    }
  }

  void _detachListeners(_ChapterUndoControls source) {
    final focusNodes = [
      source.titleFocusNode,
      source.outlineFocusNode,
      source.contentFocusNode,
    ];
    final controllers = [
      source.titleUndoController,
      source.outlineUndoController,
      source.contentUndoController,
    ];
    for (var index = 0; index < focusNodes.length; index++) {
      focusNodes[index].removeListener(_focusListeners[index]);
      controllers[index].removeListener(_handleUndoHistoryChanged);
    }
  }

  void _handleFocusChanged(int index) {
    if (_focusNodes[index].hasFocus && _activeFieldIndex != index) {
      setState(() => _activeFieldIndex = index);
    }
  }

  void _handleUndoHistoryChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _invoke({required bool redo}) {
    final index = _activeFieldIndex;
    if (index == null) {
      return;
    }
    final controller = _controllers[index];
    // UndoHistory 会恢复完整 TextEditingValue（含 selection）。先恢复编辑器焦点，
    // 避免 post-frame requestFocus 覆盖撤销刚恢复的光标位置。
    _focusNodes[index].requestFocus();
    if (redo) {
      controller.redo();
    } else {
      controller.undo();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final activeIndex = _activeFieldIndex;
    final activeController = activeIndex == null
        ? null
        : _controllers[activeIndex];
    final canUndo = activeController?.value.canUndo ?? false;
    final canRedo = activeController?.value.canRedo ?? false;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: context.t(LocaleKeys.workspaceUndo),
          onPressed: canUndo ? () => _invoke(redo: false) : null,
          icon: RevericIcon(
            RevericIcons.undo,
            size: 18,
            color: canUndo ? colors.textMuted : colors.textSubtle,
          ),
        ),
        IconButton(
          tooltip: context.t(LocaleKeys.workspaceRedo),
          onPressed: canRedo ? () => _invoke(redo: true) : null,
          icon: RevericIcon(
            RevericIcons.redo,
            size: 18,
            color: canRedo ? colors.textMuted : colors.textSubtle,
          ),
        ),
      ],
    );
  }
}

@visibleForTesting
class NovelWorkspaceChapterStatusMetrics extends StatelessWidget {
  const NovelWorkspaceChapterStatusMetrics({
    super.key,
    required this.controller,
  });

  final TextEditingController controller;

  void _showWordCountDetails(BuildContext context, String text) {
    showDialog<void>(
      context: context,
      builder: (_) => _WordCountDetailsDialog(text: text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return FrameSafeTextEditingValueBuilder(
      controller: controller,
      builder: (context, value, _) {
        final text = value.text;
        final wordCount = countTextUnits(text);
        final formattedWordCount = formatCompactWordCount(
          wordCount,
          languageCode: Localizations.localeOf(context).languageCode,
        );

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: context.t(
                LocaleKeys.workspaceReadingTime,
                namedArgs: {'minutes': '${(wordCount / 200).ceil()}'},
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(RevericRadius.small),
                onTap: () => _showWordCountDetails(context, text),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.xs,
                    vertical: RevericSpacing.xxs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RevericIcon(
                        RevericIcons.text_fields_outlined,
                        size: 12,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: RevericSpacing.xs),
                      Text(
                        context.t(
                          LocaleKeys.workspaceWordCount,
                          namedArgs: {'count': formattedWordCount},
                        ),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _WordCountDetailsDialog extends StatelessWidget {
  const _WordCountDetailsDialog({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final stats = countTextUnitStats(text);
    final screenSize = MediaQuery.sizeOf(context);
    final width = screenSize.width.clamp(420.0, 560.0);

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RevericRadius.x2l),
        side: BorderSide(color: colors.borderSubtle),
      ),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.x3l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  RevericIcon(
                    RevericIcons.text_fields_outlined,
                    size: 18,
                    color: colors.textMuted,
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Expanded(
                    child: Text(
                      context.t(LocaleKeys.workspaceWordCountDetails),
                      style: typo.heading2.copyWith(color: colors.textPrimary),
                    ),
                  ),
                  IconButton(
                    tooltip: context.t(LocaleKeys.commonClose),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: RevericIcon(
                      RevericIcons.close_rounded,
                      size: 18,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              Text(
                context.t(LocaleKeys.workspaceWordCountDetailsHint),
                style: typo.uiSmall.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: RevericSpacing.x2l),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceWordUnits),
                value: stats.wordUnits,
                emphasized: true,
              ),
              _WordCountDivider(color: colors.borderSubtle),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceCjkCharacters),
                value: stats.cjkCharacters,
              ),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceLatinWords),
                value: stats.latinWords,
              ),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspacePunctuation),
                value: stats.punctuation,
              ),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceArabicDigits),
                value: stats.arabicDigits,
              ),
              _WordCountDivider(color: colors.borderSubtle),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceTextCharacters),
                value: stats.characters,
              ),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceWhitespace),
                value: stats.whitespace,
              ),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceIndents),
                value: stats.indents,
              ),
              _WordCountStatRow(
                label: context.t(LocaleKeys.workspaceParagraphs),
                value: stats.paragraphs,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WordCountStatRow extends StatelessWidget {
  const _WordCountStatRow({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final int value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final labelStyle = emphasized ? typo.uiSemibold : typo.ui;
    final valueStyle = emphasized ? typo.heading2 : typo.uiSemibold;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: labelStyle.copyWith(color: colors.textMuted),
            ),
          ),
          Text(
            _formatStatNumber(value),
            style: valueStyle.copyWith(color: colors.textPrimary),
          ),
        ],
      ),
    );
  }
}

class _WordCountDivider extends StatelessWidget {
  const _WordCountDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xs),
      child: Divider(height: 1, thickness: 1, color: color),
    );
  }
}

String _formatStatNumber(int value) {
  final raw = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final remaining = raw.length - i;
    buffer.write(raw[i]);
    if (remaining > 1 && remaining % 3 == 1) {
      buffer.write(',');
    }
  }
  return buffer.toString();
}

@visibleForTesting
class NovelWorkspaceSaveButton extends StatefulWidget {
  const NovelWorkspaceSaveButton({
    super.key,
    required this.onSave,
    required this.isLocked,
    this.minimumBusyDuration = const Duration(milliseconds: 400),
  });

  final Future<void> Function() onSave;
  final bool isLocked;
  final Duration minimumBusyDuration;

  @override
  State<NovelWorkspaceSaveButton> createState() =>
      _NovelWorkspaceSaveButtonState();
}

class _NovelWorkspaceSaveButtonState extends State<NovelWorkspaceSaveButton> {
  bool _isSaving = false;

  Future<void> _save() async {
    if (_isSaving || widget.isLocked) {
      return;
    }
    setState(() {
      _isSaving = true;
    });
    final stopwatch = Stopwatch()..start();
    try {
      await widget.onSave();
    } finally {
      final remaining = widget.minimumBusyDuration - stopwatch.elapsed;
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: (_isSaving || widget.isLocked) ? null : _save,
      child: Text(
        _isSaving
            ? context.t(LocaleKeys.commonSaving)
            : context.t(LocaleKeys.commonSave),
      ),
    );
  }
}

class _StatusBarPunctuationReplaceButton extends StatelessWidget {
  const _StatusBarPunctuationReplaceButton({
    required this.controller,
    required this.onSave,
  });

  final TextEditingController controller;
  final Future<void> Function() onSave;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Tooltip(
      message: context.t(LocaleKeys.workspaceChapterReplace),
      child: TextButton.icon(
        onPressed: () {
          showChapterPunctuationReplace(
            context,
            contentController: controller,
            onReplace: (replaced) async {
              controller.value = TextEditingValue(
                text: replaced,
                selection: TextSelection.collapsed(offset: replaced.length),
              );
              await onSave();
            },
          );
        },
        icon: RevericIcon(
          RevericIcons.swap_horiz_rounded,
          size: 14,
          color: colors.textMuted,
        ),
        label: Text(context.t(LocaleKeys.workspaceChapterReplace)),
        style: TextButton.styleFrom(
          foregroundColor: colors.textMuted,
          padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
          minimumSize: const Size(0, RevericSizes.buttonHeightSm),
          textStyle: typo.uiTiny,
        ),
      ),
    );
  }
}

/// 提供本章排版按钮与全部章节排版菜单。
class _StatusBarAutoFormatButton extends ConsumerStatefulWidget {
  const _StatusBarAutoFormatButton({
    required this.controller,
    required this.onSave,
    required this.novelId,
    this.databasePath,
  });

  final TextEditingController controller;
  final Future<void> Function() onSave;
  final String novelId;

  /// 当前小说内容库路径。为 null 时「格式化全部章节」不可用。
  final String? databasePath;

  @override
  ConsumerState<_StatusBarAutoFormatButton> createState() =>
      _StatusBarAutoFormatButtonState();
}

class _StatusBarAutoFormatButtonState
    extends ConsumerState<_StatusBarAutoFormatButton> {
  bool _formatAllRunning = false;

  void _formatCurrent() {
    final original = widget.controller.text;
    final formatted = formatText(
      original,
      indentCount: ref.read(editorFormatIndentCountProvider),
      blankLineBetweenParagraphs:
          ref.read(editorFormatParagraphSpacingProvider) ==
          EditorParagraphSpacing.one_blank_line,
      allowSpaces: ref.read(editorFormatAllowSpacesProvider),
    );
    if (formatted == original) {
      return;
    }
    widget.controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  Future<void> _formatAll() async {
    final databasePath = widget.databasePath;
    if (databasePath == null || _formatAllRunning) {
      return;
    }
    // 先落盘当前章节，避免批量排版读到过期基线、或保存时把排版结果盖回旧文。
    await widget.onSave();
    if (!mounted) {
      return;
    }
    final service = ref.read(
      workContentServiceProvider((path: databasePath, novelId: widget.novelId)),
    );
    final indentCount = ref.read(editorFormatIndentCountProvider);
    final blankLineBetweenParagraphs =
        ref.read(editorFormatParagraphSpacingProvider) ==
        EditorParagraphSpacing.one_blank_line;
    final allowSpaces = ref.read(editorFormatAllowSpacesProvider);
    final chapterIds = await service.getChapterIdsWithContent();
    if (!mounted) {
      return;
    }
    final pendingCount = chapterIds.length;
    if (pendingCount == 0) {
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: context.t(LocaleKeys.workspaceChapterFormatConfirmTitle),
      message: context.t(
        LocaleKeys.workspaceChapterFormatConfirmMessage,
        namedArgs: {'count': '$pendingCount'},
      ),
    );
    if (!confirmed || !mounted) {
      return;
    }
    setState(() {
      _formatAllRunning = true;
    });
    try {
      final (count, error) = await showFormatAllProgressDialog(
        context,
        run: (onProgress) => formatAllChapterContents(
          contentService: service,
          chapterIds: chapterIds,
          indentCount: indentCount,
          blankLineBetweenParagraphs: blankLineBetweenParagraphs,
          allowSpaces: allowSpaces,
          onProgress: onProgress,
        ),
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error != null
                ? context.t(
                    LocaleKeys.workspaceChapterFormatFailed,
                    namedArgs: {'count': '$count'},
                  )
                : context.t(
                    LocaleKeys.workspaceChapterFormatDone,
                    namedArgs: {'count': '$count'},
                  ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _formatAllRunning = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final formatAllAvailable =
        widget.databasePath != null && !_formatAllRunning;

    return FrameSafeTextEditingValueBuilder(
      controller: widget.controller,
      builder: (context, value, _) {
        final alreadyFormatted =
            value.text.isEmpty ||
            isChapterBodyFormatted(
              value.text,
              indentCount: ref.watch(editorFormatIndentCountProvider),
              blankLineBetweenParagraphs:
                  ref.watch(editorFormatParagraphSpacingProvider) ==
                  EditorParagraphSpacing.one_blank_line,
              allowSpaces: ref.watch(editorFormatAllowSpacesProvider),
            );

        // 左侧按钮点击直接排版本章；右侧箭头区域才弹出「格式化全部章节」菜单。
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: context.t(LocaleKeys.workspaceChapterAutoFormat),
              child: TextButton.icon(
                onPressed: alreadyFormatted ? null : _formatCurrent,
                icon: RevericIcon(
                  RevericIcons.auto_fix_high_outlined,
                  size: 14,
                  color: alreadyFormatted
                      ? colors.textSubtle
                      : colors.textMuted,
                ),
                label: Text(context.t(LocaleKeys.workspaceChapterAutoFormat)),
                style: TextButton.styleFrom(
                  foregroundColor: alreadyFormatted
                      ? colors.textSubtle
                      : colors.textMuted,
                  padding: const EdgeInsets.symmetric(
                    horizontal: RevericSpacing.sm,
                  ),
                  minimumSize: const Size(0, RevericSizes.buttonHeightSm),
                  textStyle: typo.uiTiny,
                ),
              ),
            ),
            Builder(
              builder: (buttonContext) => RevericIconButton(
                icon: RevericIcons.expand_more,
                tooltip: context.t(LocaleKeys.commonMoreActions),
                onPressed: () {
                  final box = buttonContext.findRenderObject()! as RenderBox;
                  showRevericContextMenu(
                    context: context,
                    position: box.localToGlobal(Offset(0, box.size.height)),
                    entries: [
                      RevericMenuItem(
                        label: context.t(LocaleKeys.workspaceChapterFormatAll),
                        icon: RevericIcons.auto_fix_high_outlined,
                        enabled: formatAllAvailable,
                        onTap: _formatAll,
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
