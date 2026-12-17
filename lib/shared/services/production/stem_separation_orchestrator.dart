// 职责: 编排真实本地人声/伴奏分离：输入限制校验、FFmpeg 处理、资产入库、画布派生节点与取消清理。
// 关联文件:
//   lib/shared/models/production/audio_stems.dart
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/production/stem_separation_card.dart
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';

import '../../localization/locale_keys.dart';
import '../../models/asset_purpose.dart';
import '../../models/production/audio_stems.dart';
import '../../models/production/media.dart';
import '../../database/novel_content_database.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart';
import 'media_service.dart';

class EncodedAudioStems {
  EncodedAudioStems({
    required this.vocal,
    required this.accompaniment,
  });

  final EncodedMedia vocal;
  final EncodedMedia accompaniment;

  Future<void> dispose() async {
    await vocal.dispose();
    await accompaniment.dispose();
  }
}

class StemSeparationOrchestrator {
  const StemSeparationOrchestrator();

  /// 校验能力目录与输入限制；返回错误码或 null。
  String? preflight({
    required MediaInfo info,
    required int fileBytes,
    required bool ffmpegAvailable,
    String? capabilityId,
  }) {
    final available = availableStemSeparationCapabilities(
      ffmpegAvailable: ffmpegAvailable,
    );
    if (available.isEmpty) return 'stem_unavailable';
    final capability = capabilityId == null
        ? available.first
        : available.where((item) => item.id == capabilityId).firstOrNull;
    if (capability == null || !capability.supportsStemSeparation) {
      return 'stem_capability_unavailable';
    }
    return validateStemSeparationInput(
      info: info,
      fileBytes: fileBytes,
      capability: capability,
    );
  }

  /// 从音频节点/素材执行分离并创建人声、伴奏两个资产节点。
  Future<StemSeparationTaskResult> run({
    required ProductionCanvasService service,
    required CanvasNode sourceNode,
    required String sourceAssetId,
    required String sourcePath,
    required String sourceName,
    MediaCancellation? cancellation,
    String? capabilityId,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final asset = await service.requireAsset(sourceAssetId);
    final file = File(sourcePath);
    if (!await file.exists()) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final probe = await service.library.media.probe(
      sourcePath,
      cancellation: token,
    );
    final error = preflight(
      info: probe,
      fileBytes: await file.length(),
      ffmpegAvailable: await service.library.media.isFfmpegAvailable(),
      capabilityId: capabilityId,
    );
    if (error != null) {
      throw MediaException(MediaFailure.invalid_media, message: error);
    }
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    EncodedAudioStems? stems;
    try {
      final vocalFuture = service.library.media.extractVocals(
        sourcePath,
        cancellation: token,
      );
      final accompanimentFuture = service.library.media.extractAccompaniment(
        sourcePath,
        cancellation: token,
      );
      final vocal = await vocalFuture;
      EncodedMedia? accompaniment;
      try {
        accompaniment = await accompanimentFuture;
      } catch (_) {
        await vocal.dispose();
        rethrow;
      }
      stems = EncodedAudioStems(vocal: vocal, accompaniment: accompaniment);
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final importToken = token;
      final vocalAsset = await service.library.importFile(
        stems.vocal.file,
        name: tr(
          LocaleKeys.productionStemVocalName,
          namedArgs: {'name': sourceName},
        ),
        novelId: service.novelId,
        purpose: AssetPurpose.production_video_tool,
        cancellation: importToken,
        addToLibrary: true,
        source: 'stem_separation',
      );
      final accompanimentAsset = await service.library.importFile(
        stems.accompaniment.file,
        name: tr(
          LocaleKeys.productionStemAccompanimentName,
          namedArgs: {'name': sourceName},
        ),
        novelId: service.novelId,
        purpose: AssetPurpose.production_video_tool,
        cancellation: importToken,
        addToLibrary: true,
        source: 'stem_separation',
      );
      final vocalNode = await service.addDerivedOutput(
        sourceNode.id,
        vocalAsset.id,
        title: tr(
          LocaleKeys.productionStemVocalName,
          namedArgs: {'name': asset.name},
        ),
      );
      final accompanimentNode = await service.addDerivedOutput(
        sourceNode.id,
        accompanimentAsset.id,
        title: tr(
          LocaleKeys.productionStemAccompanimentName,
          namedArgs: {'name': asset.name},
        ),
      );
      return StemSeparationTaskResult(
        vocalNodeId: vocalNode.id,
        accompanimentNodeId: accompanimentNode.id,
        vocalAssetId: vocalAsset.id,
        accompanimentAssetId: accompanimentAsset.id,
      );
    } finally {
      await stems?.dispose();
    }
  }
}
