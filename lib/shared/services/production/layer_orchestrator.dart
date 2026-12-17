// 职责: 把识图图层规划落地成同尺寸透明图层组，并支持显隐、去背景、透明裁边与合成。
// 关联文件:
//   lib/shared/models/production/image_layers.dart
//   lib/shared/services/production/image_edit_service.dart
//   lib/shared/services/production/image_edit_orchestrator.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/image_edit/layer_group_panel.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/data-deletion.md
//
// 图层组与提取流程改写自 ddcat-ai/open-ai-canvas 的
// web/src/lib/canvas/canvas-image-layer-plan.ts（MIT，见 THIRD_PARTY_NOTICES.md）。

import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:easy_localization/easy_localization.dart';

import '../../database/novel_content_database.dart';
import '../../localization/locale_keys.dart';
import '../../models/production/image_layers.dart';
import '../../models/production/media.dart';
import 'canvas_history.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart' show MediaCancellation;
import 'image_edit_orchestrator.dart';
import 'image_edit_service.dart';

/// 节点元数据里标记图层组的 key。
const String layerGroupMetadataKey = 'imageLayerGroup';

/// 节点元数据里标记单个图层的 key。
const String layerMetadataKey = 'imageLayer';

/// 为 generate 图层生成像素（通常是调用图片模型）；返回 null 或抛错时按降级处理。
typedef LayerGenerationCallback =
    Future<Uint8List?> Function({
      required ImageLayerPlanItem item,
      required Uint8List sourceBytes,
      required String mimeType,
    });

class LayerOrchestrator {
  const LayerOrchestrator();

  bool _cancelled(MediaCancellation? cancellation) =>
      cancellation?.cancelled == true;

  /// 按规划从原图提取同尺寸图层，创建素材节点并挂成普通分组。
  ///
  /// [generateLayer] 为空或 generate 层生成失败时降级为区域提取并记录降级标记与警告；
  /// 缺失坐标的层回退为整张原图并记录警告。
  Future<
    ({CanvasNode group, List<CanvasNode> layers, List<String> warnings})
  >
  createFromPlan({
    required ProductionCanvasService service,
    required CanvasNode source,
    required Uint8List sourceBytes,
    required ImageLayerPlan plan,
    String? sourceAssetId,
    String mimeType = 'image/png',
    LayerGenerationCallback? generateLayer,
    MediaCancellation? cancellation,
  }) async {
    const editor = ImageEditService();
    final orchestrator = const ImageEditOrchestrator();
    final size = editor.readSize(sourceBytes);
    final warnings = [...plan.warnings];
    var degraded = plan.degraded;
    final layers = <CanvasNode>[];
    for (final item in plan.layers) {
      if (_cancelled(cancellation)) {
        throw const MediaException(MediaFailure.cancelled);
      }
      Uint8List? bytes;
      var extraction = item.extraction;
      var generated = false;
      if (item.extraction == LayerExtractionMethod.generate) {
        Uint8List? output;
        if (generateLayer != null) {
          try {
            output = await generateLayer(
              item: item,
              sourceBytes: sourceBytes,
              mimeType: mimeType,
            );
          } catch (_) {
            output = null;
          }
        }
        if (output != null && output.isNotEmpty) {
          generated = true;
          extraction = LayerExtractionMethod.generate;
          final rect = item.region?.toPixels(size.width, size.height);
          bytes = editor.placeGeneratedLayer(
            output,
            canvasWidth: size.width,
            canvasHeight: size.height,
            x: rect?.x ?? 0,
            y: rect?.y ?? 0,
            width: rect?.width ?? size.width,
            height: rect?.height ?? size.height,
          );
        } else {
          degraded = true;
          warnings.add(
            generateLayer == null
                ? 'generate_unavailable:${item.name}'
                : 'generation_failed:${item.name}',
          );
          extraction = item.region != null
              ? LayerExtractionMethod.sourceRegion
              : LayerExtractionMethod.source;
        }
      }
      if (!generated) {
        if (extraction == LayerExtractionMethod.sourceRegion &&
            item.region != null) {
          final rect = item.region!.toPixels(size.width, size.height);
          bytes = editor.extractLayer(
            sourceBytes,
            x: rect.x,
            y: rect.y,
            width: rect.width,
            height: rect.height,
            shape: item.region!.shape,
          );
        } else {
          // source 层保留完整原图；缺区域坐标的区域层回退整图，避免静默丢内容。
          if (extraction == LayerExtractionMethod.sourceRegion) {
            warnings.add('missing_region:${item.name}');
          }
          extraction = LayerExtractionMethod.source;
          bytes = sourceBytes;
        }
      }
      final asset = await orchestrator.importBytes(
        service,
        bytes!,
        name: '${source.title}_${item.name}'.trim(),
        cancellation: cancellation,
      );
      final created = await service.addImageAssetNode(
        source: source,
        assetId: asset.id,
        title: item.name,
        metadata: {
          layerMetadataKey: {
            'index': item.index,
            'name': item.name,
            'description': item.description,
            'kind': item.isBackground ? 'background' : 'object',
            'extraction': extraction.value,
            'generated': generated,
            'visible': true,
            'region': ?item.region?.toJson(),
            'generationPrompt': item.generationPrompt,
            'sourceAssetId': ?sourceAssetId,
          },
        },
      );
      layers.add(created);
    }
    if (_cancelled(cancellation)) {
      throw const MediaException(MediaFailure.cancelled);
    }
    var left = double.infinity;
    var top = double.infinity;
    var right = double.negativeInfinity;
    var bottom = double.negativeInfinity;
    for (final layer in layers) {
      left = left < layer.x ? left : layer.x;
      top = top < layer.y ? top : layer.y;
      final width = layer.width ?? 300;
      final height = layer.height ?? 220;
      if (layer.x + width > right) right = layer.x + width;
      if (layer.y + height > bottom) bottom = layer.y + height;
    }
    final group = await service.groups.createFree(
      source.canvasId,
      frame: Rect.fromLTRB(left - 16, top - 40, right + 16, bottom + 16),
      memberIds: layers.map((layer) => layer.id).toList(growable: false),
      title: source.title.isEmpty
          ? tr(LocaleKeys.productionLayerGroupTitle)
          : tr(
              LocaleKeys.productionLayerGroupName,
              namedArgs: {'title': source.title},
            ),
      style: const {'groupKind': 'layers'},
    );
    final withMetadata = await service.updateNodeMetadata(group.id, (metadata) {
      return {
        ...?metadata,
        layerGroupMetadataKey: {
          'sourceNodeId': source.id,
          'sourceAssetId': ?sourceAssetId,
          'layout': plan.layout,
          'degraded': degraded,
          'warnings': warnings,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      };
    });
    return (group: withMetadata, layers: layers, warnings: warnings);
  }

  Future<CanvasNode> setLayerVisible(
    ProductionCanvasService service,
    CanvasNode layer,
    bool visible, {
    CanvasHistory? history,
  }) => service.updateNodeMetadata(layer.id, (metadata) {
    final raw = metadata?[layerMetadataKey];
    final current = raw is Map
        ? {
            for (final entry in raw.entries)
              if (entry.key is String) entry.key as String: entry.value,
          }
        : <String, dynamic>{};
    return {
      ...?metadata,
      layerMetadataKey: {...current, 'visible': visible},
    };
  }, history: history);

  /// 用新的像素替换图层资产，保留图层元数据。
  Future<CanvasNode> replaceLayerPixels(
    ProductionCanvasService service,
    CanvasNode layer,
    Uint8List bytes, {
    String? name,
    CanvasHistory? history,
    MediaCancellation? cancellation,
  }) async {
    final orchestrator = const ImageEditOrchestrator();
    final asset = await orchestrator.importBytes(
      service,
      bytes,
      name: name ?? layer.title,
      cancellation: cancellation,
    );
    return service.updateImageAssetNode(
      layer.id,
      asset.id,
      title: name ?? layer.title,
      metadata: layer.metadata,
      history: history,
    );
  }

  /// 合成所有可见图层为一个新图片节点；图层尺寸不一致时抛错。
  Future<CanvasNode> compositeVisible(
    ProductionCanvasService service,
    CanvasNode group,
    List<CanvasNode> layers, {
    String? title,
    CanvasHistory? history,
    MediaCancellation? cancellation,
  }) async {
    const editor = ImageEditService();
    final orchestrator = const ImageEditOrchestrator();
    final visible = layers.where(isLayerVisible).toList()
      ..sort((left, right) => layerIndex(left).compareTo(layerIndex(right)));
    if (visible.isEmpty) {
      throw const ImageEditException('no_visible_layers');
    }
    final bytes = <Uint8List>[];
    for (final layer in visible) {
      final loaded = await orchestrator.load(service, layer);
      bytes.add(loaded.bytes);
      if (_cancelled(cancellation)) {
        throw const MediaException(MediaFailure.cancelled);
      }
    }
    final composited = editor.compositeLayers(bytes);
    final asset = await orchestrator.importBytes(
      service,
      composited,
      name: title ?? '${group.title}_composite',
      cancellation: cancellation,
    );
    return service.addImageAssetNode(
      source: group,
      assetId: asset.id,
      title: title ??
          tr(
            LocaleKeys.productionLayerCompositeName,
            namedArgs: {'title': group.title},
          ),
      history: history,
    );
  }

  static bool isLayerVisible(CanvasNode node) {
    final raw = node.metadata?[layerMetadataKey];
    if (raw is! Map) return true;
    return raw['visible'] != false;
  }

  static int layerIndex(CanvasNode node) {
    final raw = node.metadata?[layerMetadataKey];
    if (raw is Map && raw['index'] is int) return raw['index'] as int;
    return node.sortOrder;
  }
}
