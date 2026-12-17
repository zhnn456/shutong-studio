// 职责: 选中画布节点时浮在节点上方的工具条：制作状态与样片转成片、结果弹层、预览与导出、作为参考、视频处理与截帧、导演台、跳转，以及「…」里的加入资产库、Seedance 合规校验、复制与删除。
// 关联文件:
//   lib/desktop/features/production/region.dart
//   lib/desktop/features/production/board.dart
//   lib/desktop/features/storyboard/inline_editor.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'text_view.dart';
import 'transcription_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../shared/components/reveric_popover.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/models/production/image_request.dart';
import '../../../shared/models/production/media_versions.dart';
import '../../../shared/models/video/request.dart'
    show VideoInput, VideoInputRole, VideoMediaKind;
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/production_images.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/providers/production_prompt_assistant.dart';
import '../../../shared/providers/settings_providers.dart';
import '../../../shared/providers/video_tasks.dart';
import '../../../shared/models/ai_provider.dart' show AiModelKind;
import '../../../shared/models/production/video_remake.dart';
import '../../../shared/models/provider_model.dart' show resolveVideoModel;
import '../../../shared/services/ai/prompt_assistant_service.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/generate_orchestrator.dart';
import '../../../shared/services/production/image_edit_orchestrator.dart';
import '../../../shared/services/production/image_edit_service.dart';
import '../../../shared/services/production/image_generate_orchestrator.dart';
import '../../../shared/services/production/video_tool_orchestrator.dart';
import '../../../shared/services/production/stem_separation_orchestrator.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/utils/image_clipboard.dart';
import '../asset/library_menu_item.dart';
import '../canvas/widgets/glass.dart';
import 'certification.dart';
import 'history.dart';
import 'history_region.dart';
import 'draft_completion.dart';
import 'grid/group_bar.dart';
import 'grid/session.dart';
import 'grid/split_bar.dart';
import 'view/actions.dart';
import 'view/region.dart';
import 'view/panorama_actions.dart';
import 'inline_media.dart';
import 'trim_dialog.dart';
import 'depth_dialog.dart';
import 'editing_node.dart'
    show previewProductionEditing, exportProductionEditing;
import '../editing/canvas_shell.dart' show CanvasEditingScope;
import 'image_history.dart';
import 'audio_history.dart';
import 'canvas_workspace_extras.dart';
import 'art_critique_dialog.dart';
import 'batch_table_node.dart';
import '../../../shared/models/production/batch_table.dart';
import '../../../shared/services/production/batch_table_service.dart';
import '../../../shared/services/production/storyboard_canvas_sync.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import 'image_edit/image_edit_dialog.dart';
import 'image_edit/layer_group_panel.dart';
import 'media_versions_panel.dart';
import 'node_card.dart' show ProductionSegmentTag;
import 'popover.dart';
import 'prompt_assistant_panel.dart';
import 'video_remake_dialog.dart';
import 'storage_dialog.dart';
import 'upload.dart';
import 'subject_picker.dart';
import 'voices.dart';
import 'support.dart';

class ProductionNodeBar extends HookConsumerWidget {
  const ProductionNodeBar({
    super.key,
    required this.service,
    required this.path,
    required this.node,
    required this.clip,
    required this.segmentLabels,
    required this.onPreview,
    required this.onSource,
    required this.onToSegments,
    required this.onCopy,
    required this.onDelete,
    required this.onOpenDirector,
    required this.onSelectNode,
    required this.onExport,
    this.placeDerived,
    this.openResults = false,
    this.menuRequest,
    this.onAttachToChat,
  });
  final ProductionCanvasService service;
  final String path;
  final CanvasNode node;

  /// 视频节点对应的片段 / 视频；素材节点为 null。
  final ProductionClipRow? clip;

  /// 片段 id → 「段 x-y」，给「作为参考」列表里的下游节点打标签。
  final Map<String, String> segmentLabels;

  /// 预览采用的视频或素材本身；没有可预览的内容时为 null。
  final VoidCallback? onPreview;
  final VoidCallback? onSource;
  final VoidCallback? onToSegments;
  final VoidCallback? onCopy;
  final VoidCallback onDelete;
  final ValueChanged<CanvasNode>? onAttachToChat;

  /// 打开某个导演台节点对应的调度。
  final ValueChanged<CanvasNode> onOpenDirector;
  final ValueChanged<CanvasNode> onSelectNode;

  /// 导演台节点导出静帧（true）或预演（false），完成后结果节点出现在右侧。
  final Future<void> Function(bool still) onExport;

  /// 视频处理产物的落点和让位移动，由画布按实际布局计算；null 时服务层自己找空位。
  final ProductionNodePlacement? Function(
    String sourceId, {
    required bool audio,
    Size? size,
  })?
  placeDerived;

  /// 挂载时直接展开「结果」（失败提醒上的「查看原因」）。
  final bool openResults;

  /// 节点右键：在 [at]（全局坐标）打开「…」菜单；n 变化即一次新请求。
  final ({Offset at, int n})? menuRequest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final node = ProductionViewNode.maybeOf(context) ?? this.node;
    final attachToChat = onAttachToChat == null
        ? null
        : () => onAttachToChat!(node);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final video = node.isGenerationNode;
    final segment = clip?.sceneId != null;
    final director = node.type == canvasNodeTypeStaging;
    final batchTable = node.type == canvasNodeTypeBatchTable;
    final batchData = batchTable
        ? BatchTableData.fromJson(node.metadata?[batchTableMetadataKey])
        : null;
    final adoptionHistory =
        (node.metadata?[storyboardAdoptionsKey] as List?)?.length ?? 0;
    final textEpisodeId =
        useFuture(
              useMemoized(
                () => node.type == canvasNodeTypeText
                    ? service.episodeForCanvas(node.canvasId)
                    : Future<String>.value(''),
                [service, node.canvasId, node.type],
              ),
              preserveState: true,
            ).data ??
        '';
    // 导演台节点看出边（它的导出结果），素材节点看入边（导出它的导演台）。
    final db = service.db;
    final linked =
        useStream(
          useMemoized(
            () =>
                (db.select(db.canvasEdges)..where(
                      (t) =>
                          t.type.equals(canvasEdgeTypeStagingOutput) &
                          (director
                              ? t.sourceNodeId.equals(node.id)
                              : t.targetNodeId.equals(node.id)),
                    ))
                    .watch()
                    .asyncMap((edges) async {
                      final nodes = <CanvasNode>[];
                      for (final edge in edges) {
                        final other = await db.canvasDao.getNodeById(
                          director ? edge.targetNodeId : edge.sourceNodeId,
                        );
                        if (other != null) {
                          nodes.add(other);
                        }
                      }
                      return nodes
                        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
                    }),
            [db, node.id, director],
          ),
        ).data ??
        const <CanvasNode>[];
    // 调度还没保存过就没有可导出的内容。
    final saved =
        useStream(
          useMemoized(
            () => node.stagingId == null
                ? Stream.value(false)
                : (db.select(db.videoStagings)
                        ..where((t) => t.id.equals(node.stagingId!)))
                      .watchSingleOrNull()
                      .map((row) => row?.document != null),
            [db, node.stagingId],
          ),
        ).data ??
        false;
    final exporting = useState<bool?>(null);
    Future<void> export(bool still) async {
      exporting.value = still;
      try {
        await onExport(still);
      } finally {
        if (context.mounted) {
          exporting.value = null;
        }
      }
    }

    final taskCount = useStream(
      useMemoized(
        () => node.clipId == null
            ? Stream.value(0)
            : service.library.database.generationTaskDao
                  .watchSource(
                    novelId: service.novelId,
                    sourceType: 'production_clip',
                    sourceId: node.clipId!,
                  )
                  .map((tasks) => tasks.length),
        [service, node.clipId],
      ),
    ).data;
    // 以这个节点的采用结果作为输入的下游节点。
    final uses =
        useStream(
          useMemoized(
            () => service.watchContent(node.canvasId).map((content) {
              final byId = {for (final row in content.nodes) row.id: row};
              return <(ProductionConnection, CanvasNode)>[
                for (final edge in content.edges)
                  if (edge.type == canvasEdgeTypeInput &&
                      edge.sourceNodeId == node.id &&
                      byId.containsKey(edge.targetNodeId))
                    (edge, byId[edge.targetNodeId]!),
              ];
            }),
            [service, node.id, node.canvasId],
          ),
        ).data ??
        const <(ProductionConnection, CanvasNode)>[];

    // 独立素材节点直接引用资产，生成节点使用已采用的结果。
    final libraryAssetId =
        node.mediaAssetId ??
        (node.isGenerationNode ? clip?.adoptedAssetId : null);
    final libraryAsset = useProductionAsset(service, libraryAssetId);
    final sourceVideo = libraryAsset?.type == 'video' ? libraryAsset : null;
    final ffmpegReady = ref.watch(ffmpegAvailableProvider).value ?? false;
    final promptOpener = ref.watch(promptAssistantClientOpenerProvider);
    final visionCheck = useFuture(
      useMemoized(
        () => PromptAssistantService(openClient: promptOpener)
            .checkAvailability(vision: true),
        [promptOpener],
      ),
    );
    final visionReady =
        visionCheck.connectionState == ConnectionState.done &&
        visionCheck.data == null;
    final mediaVideoId = node.type == canvasNodeTypeMedia
        ? sourceVideo?.id
        : null;
    final exportAssetId = video ? clip?.adoptedAssetId : mediaVideoId;
    final VoidCallback? exportAsset = exportAssetId == null
        ? null
        : () => productionRun(
            context,
            () => exportProductionAsset(service, exportAssetId),
          );
    final VoidCallback? copyImage =
        libraryAsset?.type == 'image' && libraryAsset?.path != null
        ? () => productionRun(context, () async {
            await copyImageToClipboard(
              File(service.library.resolve(libraryAsset!)),
              name: libraryAsset.name,
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.t(LocaleKeys.commonCopied))),
              );
            }
          })
        : null;
    final appDatabase = service.library.database;
    final certifyProviders = useCertificationProviders(appDatabase);
    final certifications = useCertifications(
      appDatabase,
      libraryAsset?.type == 'image' ? libraryAsset!.id : null,
    );
    final downstreamProviders = useDownstreamVideoProviders(service, node);
    // 「…」菜单；节点右键也打开同一份。
    void openMenu(Offset position) => showRevericContextMenu(
      context: context,
      position: position,
      entries: [
        if (attachToChat != null)
          RevericMenuItem(
            icon: RevericIcons.chat_bubble_outline,
            label: context.t(LocaleKeys.productionAddToChat),
            onTap: attachToChat,
          ),
        if (copyImage != null)
          RevericMenuItem(
            icon: RevericIcons.copy,
            label: context.t(LocaleKeys.commonCopy),
            onTap: copyImage,
          ),
        if (mediaVideoId != null)
          RevericMenuItem(
            icon: RevericIcons.download_simple,
            label: context.t(LocaleKeys.commonExport),
            onTap: exportAsset,
          ),
        if (libraryAsset != null)
          assetLibraryMenuItem(
            context,
            asset: libraryAsset,
            onToggle: () => productionRun(
              context,
              () => service.library.database.assetDao.setInLibrary(
                libraryAsset.id,
                !libraryAsset.inLibrary,
              ),
            ),
          ),
        if (libraryAsset?.type == 'image' && libraryAsset!.path != null)
          ...productionCertifyMenuItems(
            context,
            service: service,
            certification: ref.read(providerAssetServiceProvider),
            asset: libraryAsset,
            providers: certifyProviders ?? const [],
            records: certifications ?? const [],
            downstream: downstreamProviders ?? const {},
          ),
        if (onCopy != null)
          RevericMenuItem(
            icon: RevericIcons.copy,
            label: context.t(LocaleKeys.commonDuplicate),
            onTap: onCopy,
          ),
        RevericMenuItem(
          icon: RevericIcons.info_outline,
          label: context.t(LocaleKeys.productionNodeInfo),
          onTap: () => showProductionNodeInfoDialog(context, node: node),
        ),
        RevericMenuItem(
          icon: RevericIcons.delete_outline,
          label: context.t(LocaleKeys.commonDelete),
          iconColor: colors.error,
          labelColor: colors.error,
          onTap: onDelete,
        ),
      ],
    );
    // 右键请求：等片段、资产和认证状态都读到再弹，免得菜单少项；同一请求只弹一次。
    final menuReady =
        (!node.isGenerationNode || clip != null) &&
        (libraryAssetId == null || libraryAsset != null) &&
        certifyProviders != null &&
        certifications != null &&
        downstreamProviders != null;
    final openedMenu = useRef<int?>(null);
    useEffect(() {
      final request = menuRequest;
      if (request == null || !menuReady || openedMenu.value == request.n) {
        return null;
      }
      openedMenu.value = request.n;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          openMenu(request.at);
        }
      });
      return null;
    }, [menuRequest?.n, menuReady]);
    // 探测不出来时不预先禁用，交给处理时报错。
    final hasAudio =
        useFuture(
          useMemoized(
            () => sourceVideo?.path == null
                ? null
                : service.library.probePath(sourceVideo!.path!),
            [service, sourceVideo?.path],
          ),
        ).data?.hasAudio ??
        true;
    final processing = useState(false);
    void process(
      Future<CanvasNode> Function(
        VideoToolOrchestrator tools,
        ProductionNodePlacement? Function()? place,
      )
      action, {
      bool audio = false,
    }) => productionRun(context, () async {
      processing.value = true;
      final place = placeDerived;
      try {
        await action(
          VideoToolOrchestrator(),
          place == null ? null : () => place(node.id, audio: audio),
        );
      } finally {
        if (context.mounted) {
          processing.value = false;
        }
      }
    });
    void captureFrame(VideoFramePosition position) => process(
      (tools, place) => tools.frame(service, node.id, position, place: place),
    );
    final mediaVersions = parseMediaVersions(node.metadata);
    final isImageNode =
        node.type == canvasNodeTypeImage || libraryAsset?.type == 'image';
    final container = ProviderScope.containerOf(context, listen: false);
    String mimeOf(AssetRow asset) {
      final lower = asset.name.toLowerCase();
      if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        return 'image/jpeg';
      }
      if (lower.endsWith('.webp')) return 'image/webp';
      if (lower.endsWith('.mp4')) return 'video/mp4';
      if (lower.endsWith('.mov')) return 'video/quicktime';
      return 'image/png';
    }
    bool maskRedrawSupported() {
      final providerId = clip?.providerId;
      final modelId = clip?.modelId;
      if (providerId == null || modelId == null) return false;
      final settings = ref.read(appSettingsNotifierProvider).asData?.value;
      final provider = settings?.aiSettings.findConfigById(providerId);
      if (provider == null) return false;
      return ProductionImageCapabilities(provider, modelId).supportsMaskRedraw;
    }

    void editImage() => showProductionImageEditDialog(
      context,
      service: service,
      node: node,
      onCreated: onSelectNode,
    );

    Future<void> editBatchTable() async {
      final data = batchData;
      if (data == null) return;
      await showProductionBatchTableDialog(
        context,
        service: service,
        node: node,
        onSave: (next) => recordProductionChange<CanvasNode>(
          context,
          [node.id],
          () => BatchTableService(service).update(node.id, next),
        ),
      );
    }

    Future<void> undoBatchEnqueue() => productionRun(context, () async {
      final removed = await BatchTableService(
        service,
      ).undoLastEnqueue(node.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              LocaleKeys.productionBatchTableUndoDone,
              namedArgs: {'count': '$removed'},
            ),
          ),
        ),
      );
    });

    Future<void> enqueuePendingBatchRows({List<String>? rowIds}) =>
        productionRun(context, () async {
          final data = batchData;
          if (data == null) return;
          final count = rowIds == null
              ? data.pendingRows.length
              : data.rows
                    .where(
                      (row) => rowIds.contains(row.id) && !row.isComplete,
                    )
                    .length;
          if (count == 0) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  context.t(LocaleKeys.productionBatchTableNoPending),
                ),
              ),
            );
            return;
          }
          final confirmed = await showConfirmDialog(
            context,
            title: context.t(LocaleKeys.productionBatchTableConfirmTitle),
            message: context.t(
              LocaleKeys.productionBatchTableConfirmBody,
              namedArgs: {'count': '$count'},
            ),
            confirmLabel: context.t(LocaleKeys.productionGenerate),
          );
          if (!confirmed || !context.mounted) return;
          final result = await enqueueBatchTableRows(
            ref: ref,
            service: service,
            node: node,
            rowIds: rowIds,
          );
          if (!context.mounted) return;
          final queued = result.queuedNodeIds.length;
          final failed = result.failedRowIds.length;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                failed > 0
                    ? context.t(
                        LocaleKeys.productionBatchTableEnqueuedWithFailed,
                        namedArgs: {'count': '$queued', 'failed': '$failed'},
                      )
                    : context.t(
                        LocaleKeys.productionBatchTableEnqueued,
                        namedArgs: {'count': '$queued'},
                      ),
              ),
              action: queued > 0
                  ? SnackBarAction(
                      label: context.t(LocaleKeys.productionBatchTableUndo),
                      onPressed: undoBatchEnqueue,
                    )
                  : null,
            ),
          );
        });

    Future<void> revertStoryboardAdoption() => productionRun(context, () async {
      final result = await const StoryboardCanvasSyncService().revertAdoption(
        service: service,
        shots: service.shots,
        nodeId: node.id,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              result == null
                  ? LocaleKeys.productionRevertAdoptionNone
                  : LocaleKeys.productionRevertAdoptionDone,
            ),
          ),
        ),
      );
    });

    Future<void> adoptToStoryboard({required bool regenerateFollowing}) =>
        productionRun(context, () async {
          final result = await const StoryboardCanvasSyncService()
              .adoptResultToStoryboard(
                service: service,
                shots: service.shots,
                node: node,
                regenerateFollowing: regenerateFollowing,
              );
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.t(
                  result.regeneratedNextClipId != null
                      ? LocaleKeys.productionAdoptRegenerateDone
                      : LocaleKeys.productionAdoptDone,
                ),
              ),
              action: SnackBarAction(
                label: context.t(LocaleKeys.productionRevertAdoption),
                onPressed: revertStoryboardAdoption,
              ),
            ),
          );
        });

    Future<void> handoffScriptToStoryboard() =>
        productionRun(context, () async {
          final result = await const StoryboardCanvasSyncService()
              .sendScriptNodeToStoryboard(
                service: service,
                shots: service.shots,
                nodeId: node.id,
                episodeId: textEpisodeId.isEmpty ? null : textEpisodeId,
              );
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.t(
                  LocaleKeys.productionScriptHandoffDone,
                  namedArgs: {
                    'created': '${result.createdClipIds.length}',
                    'count': '${result.clipIds.length}',
                  },
                ),
              ),
            ),
          );
        });

    Future<void> artCritique() async {
      final asset = libraryAsset;
      if (asset == null) return;
      final clipId = clip?.id;
      String? assetPath;
      try {
        assetPath = asset.path == null ? null : service.library.resolve(asset);
      } catch (_) {
        assetPath = null;
      }
      if (!context.mounted) return;
      await showProductionArtCritiqueDialog(
        context,
        service: service,
        node: node,
        prompt: clip?.prompt ?? '',
        assetPath: assetPath,
        assetType: asset.type,
        onApplyPrompt: clipId == null
            ? null
            : (next) => productionRun(context, () async {
                final shot = await service.shots.getShot(clipId);
                if (shot == null) return;
                await service.saveDraft(
                  nodeId: node.id,
                  values: {...service.shots.snapshot(shot), 'prompt': next},
                  inputs: await service.draftInputs(node.id),
                  overlay: ref.read(workingOverlayServiceProvider(path)),
                );
              }),
      );
    }

    void separateAudioStems() {
      final asset = libraryAsset;
      if (asset == null || asset.path == null) return;
      final hub = ref.read(stemSeparationTaskHubProvider);
      final task = hub.create(sourceNodeId: node.id, title: asset.name);
      unawaited(
        task.start(
          (task, cancellation) => const StemSeparationOrchestrator().run(
            service: service,
            sourceNode: node,
            sourceAssetId: asset.id,
            sourcePath: service.library.resolve(asset),
            sourceName: asset.name,
            cancellation: cancellation,
          ),
        ),
      );
    }

    Future<void> submitMaskRedraw() => productionRun(context, () async {
      final preview = await ProductionImageGenerateOrchestrator().preview(
        service,
        node.id,
      );
      final jobs = ref.read(imageTaskServiceProvider);
      await jobs.submit(
        novelId: preview.novelId,
        sourceType: preview.sourceType,
        sourceId: preview.sourceId,
        request: preview.request,
      );
    });

    void maskRedraw() => showProductionImageEditDialog(
      context,
      service: service,
      node: node,
      onCreated: onSelectNode,
      initialMask: true,
      onMaskSubmitted: submitMaskRedraw,
    );

    Future<void> cutoutImage() => productionRun(context, () async {
      const orchestrator = ImageEditOrchestrator();
      final loaded = await orchestrator.load(service, node);
      final bytes = loaded.bytes;
      final result = await Isolate.run(
        () => const ImageEditService().removeBackground(bytes),
      );
      final created = await recordProductionChange<CanvasNode>(
        context,
        [node.id],
        () => orchestrator.saveAsNewNode(
          service,
          source: node,
          bytes: result,
          name: '${node.title}_cutout',
        ),
      );
      onSelectNode(created);
    });

    Future<void> planLayers() => productionRun(context, () async {
      const orchestrator = ImageEditOrchestrator();
      final loaded = await orchestrator.load(service, node);
      if (!context.mounted) return;
      await showProductionLayerPlanDialog(
        context,
        ref: container,
        service: service,
        node: node,
        bytes: loaded.bytes,
        mimeType: mimeOf(loaded.asset),
        sourceAssetId: loaded.asset.id,
        onCreated: onSelectNode,
      );
    });

    Future<void> reverseImage() => productionRun(context, () async {
      const orchestrator = ImageEditOrchestrator();
      final loaded = await orchestrator.load(service, node);
      if (!context.mounted) return;
      await showProductionReverseImageDialog(
        context,
        ref: container,
        bytes: loaded.bytes,
        mimeType: mimeOf(loaded.asset),
      );
    });

    bool hasAutoShotDrafts() {
      final raw = node.metadata?['autoShots'];
      if (raw is! Map) return false;
      final drafts = raw['drafts'];
      return drafts is List && drafts.isNotEmpty;
    }

    Future<void> videoRemake() async {
      final settings = ref
          .read(appSettingsNotifierProvider)
          .asData
          ?.value
          .aiSettings;
      final models = <VideoRemakeModelOption>[];
      if (settings != null) {
        for (final option in settings.availableModelOptionsForKind(
          AiModelKind.video,
        )) {
          final provider = settings.findConfigById(option.providerId);
          if (provider == null) continue;
          final spec = resolveVideoModel(provider, option.model);
          final caps = spec?.capabilities;
          if (caps == null) continue;
          models.add(
            VideoRemakeModelOption(
              providerId: option.providerId,
              modelId: option.model,
              supportsReferenceVideo:
                  (caps.references[VideoMediaKind.video]?.maxCount ?? 0) > 0,
              durations: caps.durations,
              ratios: caps.ratios,
              resolutions: caps.resolutions,
              maxReferenceImages:
                  caps.references[VideoMediaKind.image]?.maxCount ?? 0,
            ),
          );
        }
      }
      final references = <VideoRemakeReference>[];
      final inputs = await service.inputs(node.id);
      for (final input in inputs) {
        if (input.isPrompt) continue;
        final name = await service.inputName(input);
        references.add(
          VideoRemakeReference(
            assetId: input.refId,
            name: name.isEmpty ? input.refId : name,
            tags: [input.roleName],
          ),
        );
      }
      final cues = <VideoRemakeCue>[];
      final autoShots = node.metadata?['autoShots'];
      final segments = autoShots is Map ? autoShots['segments'] : null;
      if (segments is List) {
        for (final segment in segments) {
          if (segment is! Map) continue;
          final start = segment['startMs'];
          final end = segment['endMs'];
          if (start is! int || end is! int || end <= start) continue;
          final title = segment['title'];
          cues.add(
            VideoRemakeCue(
              startMs: start,
              endMs: end,
              description: title is String ? title : '',
            ),
          );
        }
      }
      final clip = node.clipId == null
          ? null
          : await service.shots.getShot(node.clipId!);
      if (!context.mounted) return;
      await showProductionVideoRemakeDialog(
        context,
        service: service,
        node: node,
        models: models,
        references: references,
        cues: cues,
        existingPrompt: clip?.prompt ?? '',
        onCreated: onSelectNode,
      );
    }

    Future<void> backfillShots() => productionRun(context, () async {
      final result = await VideoToolOrchestrator().backfillAutoShots(
        service,
        node.id,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              LocaleKeys.productionBackfillShotsDone,
              namedArgs: {'count': '${result.createdClipIds.length}'},
            ),
          ),
          action: result.createdClipIds.isEmpty
              ? null
              : SnackBarAction(
                  label: context.t(LocaleKeys.productionUndoBackfill),
                  onPressed: () => productionRun(
                    context,
                    () => VideoToolOrchestrator().undoAutoShotBackfill(
                      service,
                      node.id,
                    ),
                  ),
                ),
        ),
      );
    });

    Future<void> autoShots() async {
      processing.value = true;
      try {
        AutoShotDetectionResult? result;
        await productionRun(context, () async {
          final place = placeDerived;
          result = await recordProductionChange<AutoShotDetectionResult>(
            context,
            [node.id],
            () => VideoToolOrchestrator().autoDetectShots(
              service,
              node.id,
              place: place == null
                  ? null
                  : () => place(node.id, audio: false),
            ),
          );
        });
        if (result != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.t(
                  LocaleKeys.productionAutoShotsDone,
                  namedArgs: {'count': '${result!.segments.length}'},
                ),
              ),
              action: hasAutoShotDrafts()
                  ? SnackBarAction(
                      label: context.t(LocaleKeys.productionBackfillShots),
                      onPressed: backfillShots,
                    )
                  : null,
            ),
          );
        }
      } finally {
        if (context.mounted) processing.value = false;
      }
    }

    Future<void> cropVideo() => productionRun(context, () async {
      final video = sourceVideo;
      if (video?.path == null) return;
      final info = await service.library.probePath(video!.path!);
      if (!context.mounted) return;
      final rect = await showProductionVideoCropDialog(
        context,
        width: info.width ?? 0,
        height: info.height ?? 0,
      );
      if (rect == null || !context.mounted) return;
      process(
        (tools, place) => tools.crop(
          service,
          node.id,
          x: rect.x,
          y: rect.y,
          width: rect.width,
          height: rect.height,
          place: place,
        ),
      );
    });

    Future<void> retakeSegment(Duration start, Duration end) async {
      processing.value = true;
      try {
        await productionRun(context, () async {
          final overlay = ref.read(workingOverlayServiceProvider(path));
          final copy = await recordProductionChange<CanvasNode>(
            context,
            [node.id],
            () => VideoToolOrchestrator().prepareRetakeSegment(
              service,
              node.id,
              overlay: overlay,
              start: start,
              end: end,
            ),
          );
          onSelectNode(copy);
          final operation = ProductionGenerateOrchestrator();
          final preview = await operation.preview(service, copy.id);
          if (!context.mounted) return;
          final tasks = await ref.read(videoTaskServiceProvider.future);
          final needsStorage = await tasks.needsReferenceUpload(
            providerId: preview.providerId,
            modelId: preview.request.modelId,
            assetIds: preview.inputs.map((input) => input.assetId),
          );
          if (needsStorage &&
              !await ensureReferenceStorage(
                context,
                ref.read(referenceStorageServiceProvider),
                providerId: preview.providerId,
                modelId: preview.request.modelId,
                inputs: preview.inputs
                    .map(
                      (input) => VideoInput(
                        role: input.role,
                        assetId: input.assetId,
                        mimeType: input.mimeType,
                      ),
                    )
                    .toList(),
              )) {
            return;
          }
          await operation.submit(
            service,
            tasks,
            preview,
            acknowledgeReferenceUpload: true,
          );
        });
      } finally {
        if (context.mounted) processing.value = false;
      }
    }

    final videoModelAvailable =
        (ref
                .watch(appSettingsNotifierProvider)
                .asData
                ?.value
                .aiSettings
                .availableModelOptionsForKind(AiModelKind.video)
                .isNotEmpty) ??
            false;

    // 下拉按钮：点开在按钮下方弹出菜单。
    Widget menuButton(
      String icon,
      String label,
      List<RevericMenuItem> Function() entries,
    ) => Builder(
      builder: (context) => _BarButton(
        icon: icon,
        label: label,
        dropdown: true,
        onTap: processing.value
            ? null
            : () {
                final box = context.findRenderObject()! as RenderBox;
                showRevericContextMenu(
                  context: context,
                  position: box.localToGlobal(
                    Offset(0, box.size.height + RevericSpacing.xs),
                  ),
                  entries: entries(),
                );
              },
      ),
    );

    final image = node.type == canvasNodeTypeImage;
    final openEditing = CanvasEditingScope.maybeOf(context)?.open;
    void upload() => productionRun(
      context,
      () => uploadProductionResult(context, service, node),
    );
    void pickAdopted() => productionRun(context, () async {
      final asset = await pickProductionAsset(
        context,
        service,
        types: {node.type},
        confirmLabel: context.t(LocaleKeys.productionAdopt),
      );
      if (asset != null) {
        await service.adopt(node.id, asset.id);
      }
    });
    Widget separator() => Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: RevericSpacing.xxs),
      color: colors.borderSubtle,
    );
    Widget button(String icon, String label, VoidCallback? onPressed) =>
        RevericButton.text(
          icon: icon,
          label: label,
          size: RevericButtonSize.compact,
          onPressed: onPressed,
        );
    final split = ProductionGridSession.maybeOf(context);
    if (split?.active == true && split!.nodeId == node.id) {
      return ProductionSplitBar(
        service: service,
        node: node,
        onCreated: onSelectNode,
        place: (size) => placeDerived!(node.id, audio: false, size: size)!,
      );
    }
    if (node.type == canvasNodeTypeGroup) {
      if (isImageLayerGroup(node)) {
        return ProductionLayerGroupBar(
          service: service,
          node: node,
          onCreated: onSelectNode,
        );
      }
      return ProductionGroupBar(
        service: service,
        node: node,
        onCreated: onSelectNode,
        onAttachToChat: attachToChat,
        place: placeDerived == null
            ? null
            : (size) => placeDerived!(node.id, audio: false, size: size)!,
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: CanvasGlass(
        raised: true,
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
        child: SizedBox(
          height: 40,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (node.style?['panorama'] != null && libraryAsset != null)
                ProductionPanoramaActions(
                  service: service,
                  node: node,
                  assetId: libraryAsset.id,
                )
              else
                for (final (index, group) in [
                  // 当前内容：状态、结果和查看。
                  [
                    if (segment)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: RevericSpacing.sm,
                        ),
                        child: Text(
                          context.t(
                            clip!.adoptedAssetId == null
                                ? LocaleKeys.productionUnselected
                                : LocaleKeys.productionSelected,
                          ),
                          style: typo.uiSmallSemibold,
                        ),
                      ),
                    if (video && clip?.kind == 'video')
                      ProductionDraftBadge(service: service, clip: clip!),
                    if (video) ...[
                      RevericPopover(
                        initiallyOpen: openResults,
                        trigger: (context, open, toggle) => _BarButton(
                          icon: RevericIcons.movie_outlined,
                          label: context.t(
                            LocaleKeys.productionResults,
                            namedArgs: {'count': '${taskCount ?? 0}'},
                          ),
                          open: open,
                          onTap: toggle,
                        ),
                        panel: (_, close) => image
                            ? ProductionImageHistory(
                                service: service,
                                node: node,
                                path: path,
                                onUpload: () {
                                  close();
                                  upload();
                                },
                                onPick: () {
                                  close();
                                  pickAdopted();
                                },
                                onAdopted: close,
                              )
                            : node.type == canvasNodeTypeAudio
                            ? ProductionAudioHistory(
                                service: service,
                                node: node,
                                path: path,
                                onUpload: () {
                                  close();
                                  upload();
                                },
                                onPick: () {
                                  close();
                                  pickAdopted();
                                },
                                onAdopted: close,
                              )
                            : ProductionHistory(
                                service: service,
                                node: node,
                                onUpload: () {
                                  close();
                                  upload();
                                },
                                onPick: () {
                                  close();
                                  pickAdopted();
                                },
                                onAdopted: close,
                              ),
                      ),
                      // 版本栈入口：有历史版本时显示，含 V1。
                      if (mediaVersions.isNotEmpty)
                        RevericPopover(
                          trigger: (context, open, toggle) => _BarButton(
                            icon: RevericIcons.stack,
                            label: context.t(
                              LocaleKeys.productionVersions,
                              namedArgs: {'count': '${mediaVersions.length}'},
                            ),
                            open: open,
                            onTap: toggle,
                          ),
                          panel: (_, close) => ProductionMediaVersionsPanel(
                            service: service,
                            node: node,
                            currentAssetId: libraryAsset?.id,
                            isImage: isImageNode,
                            onCreated: (created) {
                              close();
                              onSelectNode(created);
                            },
                          ),
                        ),
                      // 图片查看大图，视频在弹窗播放；音频保留卡片内播放。
                      if (image || node.type == canvasNodeTypeVideo)
                        _BarButton(
                          icon: image
                              ? RevericIcons.visibility_outlined
                              : RevericIcons.play_arrow,
                          label: context.t(
                            image
                                ? LocaleKeys.commonView
                                : LocaleKeys.commonPlay,
                          ),
                          onTap: onPreview,
                        ),
                      if (clip?.characterId != null)
                        _BarButton(
                          icon: RevericIcons.music_notes,
                          label: context.t(LocaleKeys.productionVoices),
                          onTap: () => showProductionVoices(
                            context,
                            service,
                            clip!.characterId!,
                          ),
                        ),
                      if (clip?.hasSubject == true)
                        _BarButton(
                          icon: RevericIcons.text_snippet_outlined,
                          label: context.t(LocaleKeys.productionSubjectProfile),
                          onTap: () => productionRun(context, () async {
                            final selected = await showProductionSubjectProfile(
                              context,
                              service,
                              clip!,
                            );
                            if (selected != null) {
                              await service.adopt(node.id, selected);
                            }
                          }),
                        ),
                    ],
                    if (director)
                      button(
                        RevericIcons.cube,
                        context.t(LocaleKeys.productionOpenDirector),
                        () => onOpenDirector(node),
                      )
                    else if (node.type == canvasNodeTypeText)
                      // 文本没有媒体可播，「查看」在弹窗里放大编辑正文。
                      button(
                        RevericIcons.visibility_outlined,
                        context.t(LocaleKeys.commonView),
                        () => productionRun(
                          context,
                          () => showProductionTextView(context, service, node),
                        ),
                      )
                    else if (batchTable)
                      button(
                        RevericIcons.edit_outlined,
                        context.t(LocaleKeys.productionBatchTableEdit),
                        () => productionRun(context, editBatchTable),
                      )
                    else if (node.type == canvasNodeTypeEditing) ...[
                      // 剪辑节点没有现成文件：打开进剪辑工程，预览先渲染再弹窗播放。
                      button(
                        RevericIcons.arrow_square_out,
                        context.t(LocaleKeys.commonOpen),
                        openEditing == null || node.editingId == null
                            ? null
                            : () => productionRun(
                                context,
                                () => openEditing(node.id),
                              ),
                      ),
                      button(
                        RevericIcons.play_arrow,
                        context.t(LocaleKeys.productionPreviewAdopted),
                        node.editingId == null
                            ? null
                            : () => productionRun(
                                context,
                                () => previewProductionEditing(
                                  context,
                                  service,
                                  node,
                                ),
                              ),
                      ),
                      button(
                        RevericIcons.download_simple,
                        context.t(LocaleKeys.editingExportNode),
                        node.editingId == null
                            ? null
                            : () => productionRun(
                                context,
                                () => exportProductionEditing(
                                  context,
                                  service,
                                  node,
                                ),
                              ),
                      ),
                    ] else if (!video && libraryAsset?.type != 'audio')
                      button(
                        RevericIcons.play_arrow,
                        context.t(
                          node.mediaAssetId == null
                              ? LocaleKeys.productionPreviewAdopted
                              : libraryAsset?.type == 'video'
                              ? LocaleKeys.commonPlay
                              : LocaleKeys.commonView,
                        ),
                        onPreview,
                      ),
                  ],
                  if (copyImage != null)
                    [
                      button(
                        RevericIcons.copy,
                        context.t(LocaleKeys.commonCopy),
                        copyImage,
                      ),
                    ],
                  // 基于当前内容再创作。
                  [
                    if (image || libraryAsset?.type == 'image') ...[
                      ProductionViewActions(
                        onCreated: onSelectNode,
                        service: service,
                        node: node,
                        assetId: libraryAsset?.id,
                      ),
                      if (libraryAsset?.type == 'image' ||
                          mediaVersions.isNotEmpty)
                        button(
                          RevericIcons.edit_outlined,
                          context.t(LocaleKeys.productionImageEdit),
                          editImage,
                        ),
                      if (libraryAsset?.type == 'image')
                        menuButton(
                          RevericIcons.auto_awesome,
                          context.t(LocaleKeys.productionImageTools),
                          () => [
                            RevericMenuItem(
                              icon: RevericIcons.auto_awesome,
                              label: context.t(LocaleKeys.productionCutout),
                              onTap: cutoutImage,
                            ),
                            RevericMenuItem(
                              icon: RevericIcons.layers_outlined,
                              label: context.t(LocaleKeys.productionLayerSplit),
                              tooltip: visionReady
                                  ? null
                                  : context.t(
                                      LocaleKeys.productionPromptNoVisionModel,
                                    ),
                              enabled: visionReady,
                              onTap: visionReady ? planLayers : null,
                            ),
                            RevericMenuItem(
                              icon: RevericIcons.text_fields_outlined,
                              label: context.t(
                                LocaleKeys.productionReverseImage,
                              ),
                              onTap: reverseImage,
                            ),
                            RevericMenuItem(
                              icon: RevericIcons.brush_outlined,
                              label: context.t(LocaleKeys.productionMaskRedraw),
                              tooltip: maskRedrawSupported()
                                  ? null
                                  : context.t(
                                      LocaleKeys.productionMaskUnsupported,
                                    ),
                              enabled: maskRedrawSupported(),
                              onTap: maskRedrawSupported() ? maskRedraw : null,
                            ),
                          ],
                        ),
                    ],
                    if (libraryAsset != null &&
                        {'image', 'video'}.contains(libraryAsset.type))
                      _BarButton(
                        icon: RevericIcons.psychology_outlined,
                        label: context.t(LocaleKeys.productionArtCritique),
                        onTap: artCritique,
                      ),
                    if (segment &&
                        video &&
                        (clip?.adoptedAssetId ?? '').isNotEmpty) ...[
                      _BarButton(
                        icon: RevericIcons.movie_outlined,
                        label: context.t(LocaleKeys.productionAdoptToStoryboard),
                        onTap: () => adoptToStoryboard(regenerateFollowing: false),
                      ),
                      _BarButton(
                        icon: RevericIcons.auto_awesome,
                        label: context.t(
                          LocaleKeys.productionAdoptAndRegenerateNext,
                        ),
                        onTap: () => adoptToStoryboard(regenerateFollowing: true),
                      ),
                    ],
                    if (segment && adoptionHistory > 0)
                      _BarButton(
                        icon: RevericIcons.undo,
                        label: context.t(LocaleKeys.productionRevertAdoption),
                        onTap: revertStoryboardAdoption,
                      ),
                    if (node.type == canvasNodeTypeText &&
                        textEpisodeId.isNotEmpty)
                      _BarButton(
                        icon: RevericIcons.movie_outlined,
                        label: context.t(LocaleKeys.productionScriptHandoff),
                        onTap: handoffScriptToStoryboard,
                      ),
                    if (batchTable) ...[
                      _BarButton(
                        icon: RevericIcons.auto_awesome,
                        label: context.t(
                          LocaleKeys.productionBatchTableGeneratePending,
                          namedArgs: {
                            'count': '${batchData!.pendingRows.length}',
                          },
                        ),
                        onTap: batchData.pendingRows.isEmpty
                            ? null
                            : enqueuePendingBatchRows,
                      ),
                      if (batchData.undo != null)
                        _BarButton(
                          icon: RevericIcons.undo,
                          label: context.t(LocaleKeys.productionBatchTableUndo),
                          onTap: undoBatchEnqueue,
                        ),
                    ],
                    if (libraryAsset != null &&
                        {'audio', 'video'}.contains(libraryAsset.type))
                      ProductionTranscriptionAction(
                        key: ValueKey(node.id),
                        canvas: service,
                        nodeId: node.id,
                        assetId: libraryAsset.id,
                        hasAudio: sourceVideo == null || hasAudio,
                      ),
                    if (libraryAsset != null &&
                        libraryAsset.type == 'audio')
                      _BarButton(
                        icon: RevericIcons.waveform,
                        label: context.t(LocaleKeys.productionStemSeparate),
                        tooltip: ffmpegReady
                            ? context.t(LocaleKeys.productionStemCenterLabel)
                            : context.t(
                                LocaleKeys.productionFfmpegUnavailable,
                              ),
                        onTap: libraryAsset.path == null || !ffmpegReady
                            ? null
                            : separateAudioStems,
                      ),
                    if (sourceVideo != null) ...[
                      RevericPopover(
                        trigger: (context, open, toggle) => _BarButton(
                          icon: RevericIcons.scissors_outlined,
                          label: context.t(LocaleKeys.productionTrim),
                          tooltip: ffmpegReady
                              ? null
                              : context.t(
                                  LocaleKeys.productionFfmpegUnavailable,
                                ),
                          open: open,
                          onTap: ffmpegReady ? toggle : null,
                        ),
                        panel: (_, close) => ProductionVideoTrimPanel(
                          service: service,
                          node: node,
                          source: sourceVideo,
                          place: placeDerived == null
                              ? null
                              : () => placeDerived!(node.id, audio: false),
                          onCreated: (created) {
                            close();
                            onSelectNode(created);
                          },
                          onRetake: videoModelAvailable
                              ? (start, end) async {
                                  close();
                                  await retakeSegment(start, end);
                                }
                              : null,
                        ),
                      ),
                      menuButton(
                        RevericIcons.tune,
                        context.t(LocaleKeys.productionVideoTools),
                        () => [
                          RevericMenuItem(
                            icon: RevericIcons.speaker_slash,
                            label: context.t(LocaleKeys.productionMute),
                            tooltip: hasAudio
                                ? null
                                : context.t(LocaleKeys.productionVideoNoAudio),
                            enabled: hasAudio,
                            onTap: () => process(
                              (tools, place) =>
                                  tools.mute(service, node.id, place: place),
                            ),
                          ),
                          RevericMenuItem(
                            icon: RevericIcons.crop_square,
                            label: context.t(LocaleKeys.productionVideoCrop),
                            tooltip: ffmpegReady
                                ? null
                                : context.t(
                                    LocaleKeys.productionFfmpegUnavailable,
                                  ),
                            enabled: ffmpegReady,
                            onTap: ffmpegReady ? cropVideo : null,
                          ),
                          RevericMenuItem(
                            icon: RevericIcons.vertical_split_outlined,
                            label: context.t(LocaleKeys.productionAutoShots),
                            tooltip: ffmpegReady
                                ? null
                                : context.t(
                                    LocaleKeys.productionFfmpegUnavailable,
                                  ),
                            enabled: ffmpegReady,
                            onTap: ffmpegReady ? autoShots : null,
                          ),
                          RevericMenuItem(
                            icon: RevericIcons.list_alt_outlined,
                            label: context.t(
                              LocaleKeys.productionBackfillShots,
                            ),
                            enabled: hasAutoShotDrafts(),
                            onTap: hasAutoShotDrafts() ? backfillShots : null,
                          ),
                          RevericMenuItem(
                            icon: RevericIcons.auto_awesome,
                            label: context.t(LocaleKeys.productionVideoRemake),
                            onTap: videoRemake,
                          ),
                          RevericMenuItem(
                            icon: RevericIcons.text_fields_outlined,
                            label: context.t(LocaleKeys.productionReverseVideo),
                            onTap: () => showProductionReverseVideoDialog(
                              context,
                              ref: container,
                              service: service,
                              asset: sourceVideo,
                            ),
                          ),
                          if (Platform.isMacOS || Platform.isWindows)
                            RevericMenuItem(
                              icon: RevericIcons.layers_outlined,
                              label: context.t(
                                LocaleKeys.productionDepthCapture,
                              ),
                              onTap: () => showDepthDialog(
                                context,
                                novelId: service.novelId,
                                nodeId: node.id,
                              ),
                            ),
                        ],
                      ),
                      Tooltip(
                        message: hasAudio
                            ? ''
                            : context.t(LocaleKeys.productionVideoNoAudio),
                        child: _BarButton(
                          icon: RevericIcons.waveform,
                          label: context.t(LocaleKeys.productionSeparateAudio),
                          onTap: processing.value || !hasAudio
                              ? null
                              : () => process(
                                  (tools, place) => tools.separateAudio(
                                    service,
                                    node.id,
                                    place: place,
                                  ),
                                  audio: true,
                                ),
                        ),
                      ),
                      _BarButton(
                        icon: RevericIcons.info_outline,
                        label: context.t(LocaleKeys.productionNodeInfo),
                        onTap: () =>
                            showProductionNodeInfoDialog(context, node: node),
                      ),
                      menuButton(
                        RevericIcons.image_outlined,
                        context.t(LocaleKeys.productionCaptureFrame),
                        () {
                          // 卡片里正在播放（或停在某处）才有「当前帧」。
                          final current = productionInlinePosition(
                            ref.read(playbackServiceProvider),
                            node.id,
                          );
                          return [
                            RevericMenuItem(
                              label: context.t(
                                LocaleKeys.productionCaptureCurrent,
                              ),
                              tooltip: current == null
                                  ? context.t(
                                      LocaleKeys.productionCaptureCurrentHint,
                                    )
                                  : null,
                              enabled: current != null,
                              onTap: () =>
                                  captureFrame((at: current, last: false)),
                            ),
                            RevericMenuItem(
                              label: context.t(
                                LocaleKeys.productionCaptureFirst,
                              ),
                              onTap: () =>
                                  captureFrame((at: null, last: false)),
                            ),
                            RevericMenuItem(
                              label: context.t(
                                LocaleKeys.productionCaptureLast,
                              ),
                              onTap: () => captureFrame((at: null, last: true)),
                            ),
                          ];
                        },
                      ),
                      if (processing.value)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: RevericSpacing.sm,
                          ),
                          child: SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                    ],
                  ],
                  // 与其他节点、剧本的关联。
                  [
                    if (video)
                      RevericPopover(
                        trigger: (context, open, toggle) => _BarButton(
                          icon: RevericIcons.flow_arrow,
                          label: context.t(
                            LocaleKeys.productionUsedAsReference,
                            namedArgs: {'count': '${uses.length}'},
                          ),
                          open: open,
                          onTap: toggle,
                        ),
                        panel: (_, close) => ProductionPopoverPanel(
                          width: RevericSizes.productionResultsWidth,
                          maxHeight: RevericSizes.productionResultsMaxHeight,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ProductionPopoverHead(
                                title: clip?.title.isNotEmpty == true
                                    ? clip!.title
                                    : node.title,
                                detail: context.t(
                                  LocaleKeys.productionUsedAsReferenceHint,
                                ),
                              ),
                              if (uses.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: RevericSpacing.xs,
                                    vertical: RevericSpacing.md,
                                  ),
                                  child: Text(
                                    context.t(
                                      LocaleKeys.productionUsedAsReferenceEmpty,
                                    ),
                                    style: typo.uiSmall.copyWith(
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                              Flexible(
                                child: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (final (edge, target) in uses)
                                        ProductionPopoverItem(
                                          leading: ProductionSegmentTag(
                                            label: segmentLabels[target.clipId],
                                            image:
                                                target.type ==
                                                canvasNodeTypeImage,
                                          ),
                                          label: target.title,
                                          meta: switch (VideoInputRole.values
                                              .asNameMap()[edge.role]) {
                                            final role? => productionRole(
                                              context,
                                              role,
                                              middleFrameIndex:
                                                  edge.middleFrameIndex,
                                            ),
                                            null => null,
                                          },
                                          onTap: () {
                                            close();
                                            onSelectNode(target);
                                          },
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (director)
                      Builder(
                        builder: (context) => button(
                          RevericIcons.movie_outlined,
                          context.t(
                            LocaleKeys.productionDirectorOutputs,
                            namedArgs: {'count': '${linked.length}'},
                          ),
                          linked.isEmpty
                              ? null
                              : () {
                                  final box =
                                      context.findRenderObject()! as RenderBox;
                                  showRevericContextMenu(
                                    context: context,
                                    position: box.localToGlobal(
                                      Offset(
                                        0,
                                        box.size.height + RevericSpacing.xs,
                                      ),
                                    ),
                                    entries: [
                                      for (final output in linked.reversed)
                                        RevericMenuItem(
                                          label: output.title,
                                          onTap: () => onSelectNode(output),
                                        ),
                                    ],
                                  );
                                },
                        ),
                      ),
                    if (!director && linked.isNotEmpty)
                      button(
                        RevericIcons.cube,
                        context.t(LocaleKeys.productionOpenDirector),
                        () => onOpenDirector(linked.first),
                      ),
                    if (segment) ...[
                      _BarButton(
                        icon: RevericIcons.file_text,
                        label: context.t(LocaleKeys.storyboardSource),
                        onTap: onSource,
                      ),
                      _BarButton(
                        icon: RevericIcons.format_list_numbered,
                        label: context.t(LocaleKeys.productionToSegments),
                        onTap: onToSegments,
                      ),
                    ],
                  ],
                  // 导出产物。
                  [
                    if (video || mediaVideoId != null)
                      _BarButton(
                        icon: RevericIcons.download_simple,
                        label: context.t(LocaleKeys.commonExport),
                        onTap: exportAsset,
                      ),
                    if (director)
                      for (final still in [true, false])
                        RevericButton.text(
                          icon: still
                              ? RevericIcons.image_outlined
                              : RevericIcons.movie_outlined,
                          label: context.t(
                            still
                                ? LocaleKeys.productionExportStill
                                : LocaleKeys.productionExportMotion,
                          ),
                          size: RevericButtonSize.compact,
                          loading: exporting.value == still,
                          onPressed: saved && exporting.value == null
                              ? () => export(still)
                              : null,
                        ),
                  ],
                ].where((group) => group.isNotEmpty).indexed) ...[
                  if (index > 0) separator(),
                  ...group,
                ],
              if (attachToChat != null)
                RevericIconButton(
                  icon: RevericIcons.chat_bubble_outline,
                  tooltip: context.t(LocaleKeys.productionAddToChat),
                  onPressed: attachToChat,
                ),
              Builder(
                builder: (context) => RevericIconButton(
                  icon: RevericIcons.more_horiz,
                  tooltip: context.t(LocaleKeys.commonMoreActions),
                  onPressed: () {
                    final box = context.findRenderObject()! as RenderBox;
                    openMenu(
                      box.localToGlobal(
                        Offset(0, box.size.height + RevericSpacing.xs),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 工具条上的图标 + 文字按钮；带弹层的按钮展开时保持 hover 底色。
class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.open = false,
    this.dropdown = false,
  });
  final String icon;
  final String label;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool open;

  /// 点开是菜单，标签后面带下拉箭头。
  final bool dropdown;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final color = onTap == null
        ? colors.textSubtle
        : open
        ? colors.textPrimary
        : colors.textSecondary;
    final button = ProductionPill(
      open: open,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: typo.uiSmall.copyWith(
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (dropdown) ...[
            const SizedBox(width: 3),
            RevericIcon(RevericIcons.caret_down, size: 10, color: color),
          ],
        ],
      ),
    );
    final tip = tooltip;
    return tip == null || tip.isEmpty
        ? button
        : Tooltip(message: tip, child: button);
  }
}
