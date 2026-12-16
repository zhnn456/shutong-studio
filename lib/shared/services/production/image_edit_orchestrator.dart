// 职责: 把本地图片像素编辑结果导入资产库并落成新节点/更新无损调色节点，衔接画布历史。
// 关联文件:
//   lib/shared/services/production/image_edit_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/models/production/image_edit.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md
//   .agents/rules/enum-naming.md

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../database/app_database.dart' show AssetRow;
import '../../models/asset_purpose.dart';
import '../../models/production/image_edit.dart';
import '../../database/novel_content_database.dart';
import 'canvas_history.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart' show MediaCancellation;

class ImageEditOrchestrator {
  const ImageEditOrchestrator();

  /// 读取节点当前采用/引用的图片资产与字节。
  Future<({AssetRow asset, Uint8List bytes})> load(
    ProductionCanvasService service,
    CanvasNode node,
  ) async {
    final asset = await service.currentMediaAsset(node.id);
    final file = File(service.library.resolve(asset));
    return (asset: asset, bytes: await file.readAsBytes());
  }

  /// 读取指定资产 id 的图片字节（无损调色节点回读原图用）。
  Future<({AssetRow asset, Uint8List bytes})> loadAsset(
    ProductionCanvasService service,
    String assetId,
  ) async {
    final asset = await service.requireAsset(assetId, type: 'image');
    final file = File(service.library.resolve(asset));
    return (asset: asset, bytes: await file.readAsBytes());
  }

  /// 把图片字节写入临时文件并走受控导入流程登记成资产。
  Future<AssetRow> importBytes(
    ProductionCanvasService service,
    Uint8List bytes, {
    required String name,
    MediaCancellation? cancellation,
  }) async {
    final safeName = name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    final fileName = safeName.toLowerCase().endsWith('.png')
        ? safeName
        : '$safeName.png';
    final temporary = await Directory.systemTemp.createTemp(
      'reveric_image_edit_',
    );
    try {
      final file = File(p.join(temporary.path, 'result.png'));
      await file.writeAsBytes(bytes, flush: true);
      return await service.library.importFile(
        file,
        name: fileName,
        novelId: service.novelId,
        purpose: AssetPurpose.production_image_edit,
        cancellation: cancellation ?? MediaCancellation(),
        source: 'generated',
      );
    } finally {
      await temporary.delete(recursive: true);
    }
  }

  /// 另存为右侧新图片素材节点；[metadata] 可携带无损调色/图层来源信息。
  Future<CanvasNode> saveAsNewNode(
    ProductionCanvasService service, {
    required CanvasNode source,
    required Uint8List bytes,
    required String name,
    Map<String, dynamic>? metadata,
    CanvasHistory? history,
  }) async {
    final asset = await importBytes(service, bytes, name: name);
    return service.addImageAssetNode(
      source: source,
      assetId: asset.id,
      title: name,
      metadata: metadata,
      history: history,
    );
  }

  /// 保存/更新无损调色节点：新节点记录来源资产与原图调色参数；
  /// 已有调色节点则重算资产并就地更新，重开仍保留参数。
  Future<CanvasNode> saveColorGrade({
    required ProductionCanvasService service,
    required CanvasNode source,
    required String sourceAssetId,
    required ColorGrade grade,
    required Uint8List gradedBytes,
    required String name,
    CanvasHistory? history,
  }) async {
    final metadata = {
      ...?source.metadata,
      imageEditMetadataKey: ColorGradeSource(
        sourceAssetId: sourceAssetId,
        grade: grade,
      ).toJson(),
    };
    final existing = ColorGradeSource.tryParse(
      source.metadata?[imageEditMetadataKey],
    );
    if (existing != null &&
        source.type == canvasNodeTypeMedia &&
        source.refType == canvasNodeRefTypeAsset) {
      final asset = await importBytes(service, gradedBytes, name: name);
      return service.updateImageAssetNode(
        source.id,
        asset.id,
        title: name,
        metadata: metadata,
        history: history,
      );
    }
    return saveAsNewNode(
      service,
      source: source,
      bytes: gradedBytes,
      name: name,
      metadata: metadata,
      history: history,
    );
  }
}
