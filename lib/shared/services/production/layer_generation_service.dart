// 职责: 用已配置的图片模型为 AI 拆图的 generate 图层生成像素，失败或能力不足时返回 null 由调用方降级。
// 关联文件:
//   lib/shared/services/production/layer_orchestrator.dart
//   lib/shared/services/production/image_edit_service.dart
//   lib/shared/services/ai/image.dart
//   lib/shared/models/production/image_layers.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/ai-calling.md
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../models/ai_provider.dart';
import '../../models/image/channels.dart';
import '../../models/image/request.dart';
import '../../models/production/image_layers.dart';
import '../../models/production/image_request.dart';
import '../../models/provider_model.dart';
import '../ai/image.dart';
import '../ai/image/output.dart';
import '../ai/video/reference_storage_service.dart';
import 'image_edit_service.dart';

class LayerGenerationService {
  const LayerGenerationService();

  /// 按图层规划生成透明/主体像素；模型不可用、参数不合法或请求失败时抛错，
  /// 由 [LayerOrchestrator] 捕获后降级为区域提取。
  Future<Uint8List> generate({
    required AiProvider provider,
    required String modelId,
    required String sourceAssetId,
    required Uint8List sourceBytes,
    required String mimeType,
    required ImageLayerPlanItem item,
    ReferenceStorageService? referenceStorage,
  }) async {
    final capabilities = ProductionImageCapabilities(provider, modelId);
    if (!capabilities.isSupported ||
        !provider.enabled ||
        !provider.availableImageModels.contains(modelId)) {
      throw const FormatException('unsupported_layer_generation_model');
    }
    final effective = capabilities.effectiveCapabilities;
    final ratios = capabilities.ratios;
    final resolutions = capabilities.resolutions;
    if (ratios.isEmpty || resolutions.isEmpty) {
      throw const FormatException('missing_layer_generation_options');
    }
    final ratio = ratios.contains('1:1') ? '1:1' : ratios.first;
    final resolution = resolutions.contains('1K') ? '1K' : resolutions.first;
    final size = capabilities.size(ratio, resolution);
    final defaults =
        resolveImageModel(provider, modelId)?.rawDefaults ??
        const <String, dynamic>{};
    final context = ImageOutputContext(provider, taskId: const Uuid().v4());
    final temporary = await Directory.systemTemp.createTemp('reveric_layer_');
    try {
      final references = <PreparedImageReference>[];
      if (effective.allowsReferenceCount(1) && sourceBytes.isNotEmpty) {
        references.add(
          await _prepareReference(
            provider: provider,
            capabilities: effective,
            context: context,
            temporary: temporary,
            sourceAssetId: sourceAssetId,
            sourceBytes: sourceBytes,
            mimeType: mimeType,
            item: item,
            referenceStorage: referenceStorage,
          ),
        );
      }
      final prompt = item.description.trim().isEmpty
          ? item.generationPrompt
          : '${item.generationPrompt}\n画面说明：${item.description}';
      final input = SubmitImageInput(
        prompt: prompt,
        modelId: modelId,
        size: size,
        aspectRatio: ratio,
        resolution: resolution,
        references: references,
        defaults: defaults,
      );
      final result = await AiImageGenerationService(
        provider,
        model: modelId,
        referenceStorage: referenceStorage,
      ).generatePrepared(
        input,
        context: context,
        capabilities: effective,
      );
      try {
        final bytes = await _readResult(result);
        if (bytes == null || bytes.isEmpty) {
          throw StateError('empty_layer_generation_result');
        }
        return bytes;
      } finally {
        await result.disposeTemporary();
      }
    } finally {
      await context.disposeInputs();
      if (await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
    }
  }

  Future<PreparedImageReference> _prepareReference({
    required AiProvider provider,
    required ImageModelCapabilities capabilities,
    required ImageOutputContext context,
    required Directory temporary,
    required String sourceAssetId,
    required Uint8List sourceBytes,
    required String mimeType,
    required ImageLayerPlanItem item,
    ReferenceStorageService? referenceStorage,
  }) async {
    const editor = ImageEditService();
    var bytes = sourceBytes;
    var refMime = mimeType;
    final region = item.region;
    if (region != null) {
      final size = editor.readSize(sourceBytes);
      final rect = region.toPixels(size.width, size.height);
      bytes = editor.extractLayer(
        sourceBytes,
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        shape: region.shape,
      );
      refMime = 'image/png';
    }
    final extension = refMime.contains('jpeg') ? 'jpg' : 'png';
    final file = File('${temporary.path}/layer-reference.$extension');
    await file.writeAsBytes(bytes, flush: true);
    if (referenceStorage != null) {
      final prepared = await referenceStorage.prepareImages(
        [(ProductionImageReference(assetId: sourceAssetId), file, refMime)],
        provider: provider,
        transport: capabilities.referenceTransport,
        files: context.inputScope,
        taskId: context.inputScope.taskId,
      );
      return PreparedImageReference.fromJson(prepared.first);
    }
    if (capabilities.referenceTransport != ImageReferenceTransport.file) {
      throw const FormatException('layer_generation_reference_storage_required');
    }
    final info = await context.inputScope.register(
      file,
      name: file.uri.pathSegments.last,
      mimeType: refMime,
    );
    return PreparedImageReference(
      assetId: sourceAssetId,
      mimeType: refMime,
      source: ImageFileReference(info['handle'] as String),
    );
  }

  Future<Uint8List?> _readResult(AiImageGenerationResult result) async {
    final path = result.localFilePath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) return file.readAsBytes();
    }
    final base64 = result.imageBase64;
    if (base64 != null && base64.isNotEmpty) {
      return Uint8List.fromList(base64Decode(base64));
    }
    return null;
  }
}
