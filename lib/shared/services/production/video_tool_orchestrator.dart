// 职责: 对视频节点的视频截帧、分离音轨、静音或裁剪，产物入资产库并作为派生节点挂到画布上（可由画布指定落点并让位）。
// 关联文件:
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/library_service.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/file-access.md

import 'package:easy_localization/easy_localization.dart';
import 'package:path/path.dart' as p;
import '../../database/app_database.dart' show AssetRow;
import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import '../../localization/locale_keys.dart';
import '../../models/production/media.dart';
import '../../models/production/video_remake.dart';
import '../../models/production/video_shot_detection.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../storyboard/service.dart' show StoryboardException;
import '../working_overlay.dart';
import 'canvas_history.dart';
import 'canvas_service.dart';
import 'ffmpeg_runner.dart';
import 'media_service.dart';

final _log = AppLogger.forModule('VideoTool');

/// 截帧位置：[at] 为 null 时按 [last] 取首帧或尾帧。
typedef VideoFramePosition = ({Duration? at, bool last});

/// 本次执行使用的素材和产物登记回调；省略时从当前节点解析。
typedef VideoToolSource = ({
  AssetRow asset,
  String path,
  void Function(AssetRow) onImported,
});

/// 自动拆镜产出的一段结果（可序列化进节点元数据用于幂等复用）。
class AutoShotSegment {
  const AutoShotSegment({
    required this.index,
    required this.startMs,
    required this.endMs,
    required this.nodeId,
    required this.videoAssetId,
    required this.keyframeAssetId,
  });

  final int index;
  final int startMs;
  final int endMs;
  final String nodeId;
  final String videoAssetId;
  final String keyframeAssetId;

  Map<String, dynamic> toJson() => {
    'index': index,
    'startMs': startMs,
    'endMs': endMs,
    'nodeId': nodeId,
    'videoAssetId': videoAssetId,
    'keyframeAssetId': keyframeAssetId,
  };

  static AutoShotSegment? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final index = raw['index'];
    final startMs = raw['startMs'];
    final endMs = raw['endMs'];
    final nodeId = raw['nodeId'];
    final videoAssetId = raw['videoAssetId'];
    final keyframeAssetId = raw['keyframeAssetId'];
    if (index is! int ||
        startMs is! int ||
        endMs is! int ||
        nodeId is! String ||
        videoAssetId is! String ||
        keyframeAssetId is! String) {
      return null;
    }
    return AutoShotSegment(
      index: index,
      startMs: startMs,
      endMs: endMs,
      nodeId: nodeId,
      videoAssetId: videoAssetId,
      keyframeAssetId: keyframeAssetId,
    );
  }
}

/// 可批量回填分镜表的镜头草稿数据。
class AutoShotDraft {
  const AutoShotDraft({
    required this.index,
    required this.startMs,
    required this.endMs,
    required this.videoAssetId,
    required this.keyframeAssetId,
    required this.title,
  });

  final int index;
  final int startMs;
  final int endMs;
  final String videoAssetId;
  final String keyframeAssetId;
  final String title;

  Map<String, dynamic> toJson() => {
    'index': index,
    'startMs': startMs,
    'endMs': endMs,
    'videoAssetId': videoAssetId,
    'keyframeAssetId': keyframeAssetId,
    'title': title,
  };

  static AutoShotDraft? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final index = raw['index'];
    final startMs = raw['startMs'];
    final endMs = raw['endMs'];
    final videoAssetId = raw['videoAssetId'];
    final keyframeAssetId = raw['keyframeAssetId'];
    final title = raw['title'];
    if (index is! int ||
        startMs is! int ||
        endMs is! int ||
        endMs <= startMs ||
        videoAssetId is! String ||
        keyframeAssetId is! String) {
      return null;
    }
    return AutoShotDraft(
      index: index,
      startMs: startMs,
      endMs: endMs,
      videoAssetId: videoAssetId,
      keyframeAssetId: keyframeAssetId,
      title: title is String ? title : '',
    );
  }
}

/// 自动拆镜回填分镜表的结果；[createdClipIds] 可用于撤销回填。
class AutoShotBackfillResult {
  const AutoShotBackfillResult({
    required this.createdClipIds,
    required this.skippedTitles,
  });

  final List<String> createdClipIds;
  final List<String> skippedTitles;
}

class AutoShotDetectionResult {
  const AutoShotDetectionResult({
    required this.signature,
    required this.cuts,
    required this.segments,
    required this.reused,
  });

  final String signature;
  final List<Duration> cuts;
  final List<AutoShotSegment> segments;
  final bool reused;
}

class VideoToolOrchestrator {
  Future<CanvasNode> frame(
    ProductionCanvasService service,
    String nodeId,
    VideoFramePosition position, {
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) => _run(
    service,
    nodeId,
    'frame',
    (media, path, token) => media.extractFrame(
      path,
      at: position.at ?? Duration.zero,
      last: position.at == null && position.last,
      cancellation: token,
    ),
    (stem) => position.at != null
        ? '${stem}_${position.at!.inMilliseconds}ms.png'
        : '${stem}_${position.last ? 'last' : 'first'}.png',
    place,
    source,
    cancellation,
  );

  Future<CanvasNode> separateAudio(
    ProductionCanvasService service,
    String nodeId, {
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) async {
    final asset = await separateAudioAsset(
      service,
      source?.asset ?? await service.videoSource(nodeId),
      path: source?.path,
      cancellation: cancellation ?? MediaCancellation(),
    );
    source?.onImported(asset);
    return service.addDerivedOutput(nodeId, asset.id, placement: place?.call());
  }

  Future<AssetRow> separateAudioAsset(
    ProductionCanvasService service,
    AssetRow source, {
    String? path,
    required MediaCancellation cancellation,
  }) async {
    final library = service.library;
    final result = await library.media.extractAudio(
      path ?? library.resolve(source),
      cancellation: cancellation,
    );
    try {
      return await library.importFile(
        result.file,
        name: '${p.basenameWithoutExtension(source.name)}_audio.m4a',
        novelId: service.novelId,
        purpose: AssetPurpose.production_video_tool,
        cancellation: cancellation,
      );
    } finally {
      await result.dispose();
    }
  }

  Future<CanvasNode> mute(
    ProductionCanvasService service,
    String nodeId, {
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) => _run(
    service,
    nodeId,
    'mute',
    (media, path, token) => media.mute(path, cancellation: token),
    (stem) => '${stem}_muted.mp4',
    place,
    source,
    cancellation,
  );

  Future<CanvasNode> trim(
    ProductionCanvasService service,
    String nodeId,
    Duration start,
    Duration end, {
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) => _run(
    service,
    nodeId,
    'trim',
    (media, path, token) => media.trim(path, start, end, cancellation: token),
    (stem) => '${stem}_${start.inMilliseconds}-${end.inMilliseconds}ms.mp4',
    place,
    source,
    cancellation,
  );

  /// 画面空间裁切（FFmpeg），产物作为派生视频节点挂到画布。
  Future<CanvasNode> crop(
    ProductionCanvasService service,
    String nodeId, {
    required int x,
    required int y,
    required int width,
    required int height,
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) => _run(
    service,
    nodeId,
    'crop',
    (media, path, token) => media.crop(
      path,
      x: x,
      y: y,
      width: width,
      height: height,
      cancellation: token,
    ),
    (stem) => '${stem}_crop_${x}_${y}_${width}x$height.mp4',
    place,
    source,
    cancellation,
  );

  /// 按切点把视频拆分为多个子视频节点；切点经校验、去重并限制在上限内。
  Future<List<({Duration start, Duration end, CanvasNode node})>> split(
    ProductionCanvasService service,
    String nodeId,
    List<Duration> cuts, {
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final asset = source?.asset ?? await service.videoSource(nodeId);
    final path = source?.path ?? service.library.resolve(asset);
    final info = await service.library.media.probe(path, cancellation: token);
    if (!info.hasVideo) throw const MediaException(MediaFailure.invalid_media);
    final unique = [...cuts]
      ..sort()
      ..toSet()
      ..toList();
    final clamped = unique
        .where(
          (cut) => cut > Duration.zero && cut < info.duration,
        )
        .toList();
    if (clamped.length > maxVideoCutPoints) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final segments = segmentsFromCuts(clamped, info.duration);
    final results = <({Duration start, Duration end, CanvasNode node})>[];
    for (final segment in segments) {
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final node = await trim(
        service,
        nodeId,
        segment.start,
        segment.end,
        place: place,
        source: source,
        cancellation: token,
      );
      results.add((start: segment.start, end: segment.end, node: node));
    }
    return results;
  }

  /// 自动拆镜：FFmpeg 场景检测 → 去抖合并 → 逐段裁剪 + 关键帧 → 子视频节点。
  ///
  /// 幂等：同一源资产 + 阈值 + 切点集合已有结果且节点未删除时直接复用。
  Future<AutoShotDetectionResult> autoDetectShots(
    ProductionCanvasService service,
    String nodeId, {
    double threshold = 0.35,
    ProductionNodePlacement? Function()? place,
    VideoToolSource? source,
    MediaCancellation? cancellation,
  }) async {
    final token = cancellation ?? MediaCancellation();
    final node = await service.requireNode(nodeId);
    final asset = source?.asset ?? await service.videoSource(nodeId);
    final path = source?.path ?? service.library.resolve(asset);
    final media = service.library.media;
    final info = await media.probe(path, cancellation: token);
    if (!info.hasVideo) throw const MediaException(MediaFailure.invalid_media);
    final candidates = await media.detectScenes(
      path,
      threshold: threshold,
      cancellation: token,
    );
    final cuts = normalizeSceneCuts(candidates, duration: info.duration);
    final signature = autoShotSignature(
      assetId: asset.id,
      threshold: threshold,
      cuts: cuts,
    );
    final existing = _savedAutoShots(node.metadata, signature);
    if (existing != null) {
      final reused = await _loadAutoShots(service, existing);
      if (reused != null) {
        return AutoShotDetectionResult(
          signature: signature,
          cuts: cuts,
          segments: reused,
          reused: true,
        );
      }
    }
    final segments = segmentsFromCuts(cuts, info.duration);
    final drafts = <AutoShotDraft>[];
    final results = <AutoShotSegment>[];
    final stem = p.basenameWithoutExtension(asset.name);
    for (var index = 0; index < segments.length; index++) {
      if (token.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final segment = segments[index];
      final trimmed = await media.trim(
        path,
        segment.start,
        segment.end,
        cancellation: token,
      );
      try {
        final videoAsset = await service.library.importFile(
          trimmed.file,
          name: '${stem}_shot${index + 1}.mp4',
          novelId: service.novelId,
          purpose: AssetPurpose.production_video_tool,
          cancellation: token,
        );
        source?.onImported(videoAsset);
        final keyframe = await media.extractFrame(
          path,
          at: segment.start,
          cancellation: token,
        );
        try {
          final keyframeAsset = await service.library.importFile(
            keyframe.file,
            name: '${stem}_shot${index + 1}_key.png',
            novelId: service.novelId,
            purpose: AssetPurpose.production_video_tool,
            cancellation: token,
          );
          final child = await service.addDerivedOutput(
            nodeId,
            videoAsset.id,
            placement: place?.call(),
          );
          results.add(
            AutoShotSegment(
              index: index + 1,
              startMs: segment.start.inMilliseconds,
              endMs: segment.end.inMilliseconds,
              nodeId: child.id,
              videoAssetId: videoAsset.id,
              keyframeAssetId: keyframeAsset.id,
            ),
          );
          drafts.add(
            AutoShotDraft(
              index: index + 1,
              startMs: segment.start.inMilliseconds,
              endMs: segment.end.inMilliseconds,
              videoAssetId: videoAsset.id,
              keyframeAssetId: keyframeAsset.id,
              title: tr(
                LocaleKeys.productionAutoShotTitle,
                namedArgs: {'index': '${index + 1}'},
              ),
            ),
          );
        } finally {
          await keyframe.dispose();
        }
      } finally {
        await trimmed.dispose();
      }
    }
    final result = AutoShotDetectionResult(
      signature: signature,
      cuts: cuts,
      segments: results,
      reused: false,
    );
    await service.updateNodeMetadata(nodeId, (metadata) {
      final previous = metadata?['autoShots'];
      final history = previous is Map && previous['signature'] != signature
          ? previous
          : null;
      return {
        ...?metadata,
        'autoShots': {
          'signature': signature,
          'segments': [for (final segment in results) segment.toJson()],
          'drafts': [for (final draft in drafts) draft.toJson()],
          if (history != null) 'previous': history,
        },
      };
    });
    return result;
  }

  Map<String, dynamic>? _savedAutoShots(
    Map<String, dynamic>? metadata,
    String signature,
  ) {
    final raw = metadata?['autoShots'];
    if (raw is! Map || raw['signature'] != signature) return null;
    return {
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }

  Future<List<AutoShotSegment>?> _loadAutoShots(
    ProductionCanvasService service,
    Map<String, dynamic> saved,
  ) async {
    final raw = saved['segments'];
    if (raw is! List || raw.isEmpty) return null;
    final result = <AutoShotSegment>[];
    for (final item in raw) {
      final segment = AutoShotSegment.tryParse(item);
      if (segment == null) return null;
      final exists = await (service.db.select(service.db.canvasNodes)..where(
            (t) =>
                t.id.equals(segment.nodeId) &
                t.deletedAt.equals(notDeletedSentinel),
          ))
          .getSingleOrNull();
      if (exists == null) return null;
      result.add(segment);
    }
    return result;
  }

  /// 把节点元数据里自动拆镜的草稿批量写入分镜表（`production_clips`）。
  ///
  /// 幂等：同一草稿序号已回填且片段仍在时跳过；同标题 + 时长 + 采用视频已存在的片段
  /// 也跳过，避免重复创建。回填记录写入 `autoShots.backfilled`，供 [undoAutoShotBackfill] 撤销。
  Future<AutoShotBackfillResult> backfillAutoShots(
    ProductionCanvasService service,
    String nodeId, {
    List<int>? indexes,
  }) async {
    final node = await service.requireNode(nodeId);
    final raw = node.metadata?['autoShots'];
    if (raw is! Map) throw const StoryboardException('invalid_config');
    final rawDrafts = raw['drafts'];
    if (rawDrafts is! List) throw const StoryboardException('invalid_config');
    final drafts = <AutoShotDraft>[];
    for (final item in rawDrafts) {
      final draft = AutoShotDraft.tryParse(item);
      if (draft == null) continue;
      if (indexes != null && !indexes.contains(draft.index)) continue;
      drafts.add(draft);
    }
    if (drafts.isEmpty) throw const StoryboardException('invalid_config');
    final clip = node.clipId == null
        ? null
        : await service.shots.getShot(node.clipId!);
    final episodeId = clip?.episodeId;
    if (episodeId == null) throw const StoryboardException('invalid_config');
    final backfilled = <Map<String, dynamic>>[];
    final previous = raw['backfilled'];
    if (previous is List) {
      for (final entry in previous) {
        if (entry is Map && entry['draftIndex'] is int && entry['clipId'] is String) {
          backfilled.add({
            'draftIndex': entry['draftIndex'],
            'clipId': entry['clipId'],
            'title': entry['title'] is String ? entry['title'] : '',
          });
        }
      }
    }
    final existing = await (service.db.select(service.db.productionClips)..where(
          (t) =>
              t.episodeId.equals(episodeId) &
              t.deletedAt.equals(notDeletedSentinel),
        ))
        .get();
    final created = <String>[];
    final skipped = <String>[];
    for (final draft in drafts) {
      final title = _autoShotTitle(draft);
      final durationMs = draft.endMs - draft.startMs;
      final recorded = backfilled
          .where((entry) => entry['draftIndex'] == draft.index)
          .firstOrNull;
      if (recorded != null &&
          existing.any(
            (row) =>
                row.id == recorded['clipId'] &&
                row.title == (recorded['title'] as String? ?? ''),
          )) {
        skipped.add(title);
        continue;
      }
      if (existing.any(
        (row) =>
            row.title == title &&
            row.durationMs == durationMs &&
            row.adoptedAssetId == draft.videoAssetId,
      )) {
        skipped.add(title);
        continue;
      }
      final values = <String, dynamic>{
        'title': title,
        'prompt': '',
        'duration_ms': durationMs,
        'adopted_asset_id': draft.videoAssetId,
      };
      final row = clip?.sceneId != null
          ? await service.shots.create(clip!.sceneId!, values: values)
          : await service.shots.createVideo(episodeId, values: values);
      // StoryboardService.apply 不处理 adopted_asset_id，回填后直接写入采用资产。
      if (draft.videoAssetId.isNotEmpty) {
        await (service.db.update(service.db.productionClips)
              ..where((t) => t.id.equals(row.id)))
            .write(
              ProductionClipsCompanion(
                adoptedAssetId: Value(draft.videoAssetId),
                updatedAt: Value(DateTime.now()),
              ),
            );
      }
      created.add(row.id);
      backfilled.removeWhere((entry) => entry['draftIndex'] == draft.index);
      backfilled.add({
        'draftIndex': draft.index,
        'clipId': row.id,
        'title': title,
      });
    }
    if (created.isNotEmpty) {
      await service.updateNodeMetadata(nodeId, (metadata) {
        final current = metadata?['autoShots'];
        return {
          ...?metadata,
          'autoShots': {
            if (current is Map)
              for (final entry in current.entries)
                if (entry.key is String) entry.key as String: entry.value,
            'backfilled': backfilled,
          },
        };
      });
    }
    return AutoShotBackfillResult(
      createdClipIds: created,
      skippedTitles: skipped,
    );
  }

  /// 撤销最近一次自动拆镜回填：软删除由回填创建且仍存在的分镜片段，并清理回填记录。
  Future<int> undoAutoShotBackfill(
    ProductionCanvasService service,
    String nodeId,
  ) async {
    final node = await service.requireNode(nodeId);
    final raw = node.metadata?['autoShots'];
    final previous = raw is Map ? raw['backfilled'] : null;
    if (previous is! List || previous.isEmpty) return 0;
    var removed = 0;
    for (final entry in previous) {
      final id = entry is Map ? entry['clipId'] : null;
      if (id is! String) continue;
      final row = await service.shots.getShot(id);
      if (row == null) continue;
      await service.shots.softDelete(id);
      removed++;
    }
    await service.updateNodeMetadata(nodeId, (metadata) {
      final current = metadata?['autoShots'];
      return {
        ...?metadata,
        'autoShots': {
          if (current is Map)
            for (final entry in current.entries)
              if (entry.key is String) entry.key as String: entry.value,
          'backfilled': const <Object?>[],
        },
      };
    });
    return removed;
  }

  /// 保存视频复刻/二创草稿到节点片段：只写提示词、时长与元数据，不发起任何生成请求。
  ///
  /// 用户已填写提示词且 [overwritePrompt] 为 false 时抛出 `prompt_exists`，由界面提示确认后再覆盖。
  Future<CanvasNode> saveVideoRemakeDraft(
    ProductionCanvasService service,
    String nodeId,
    VideoRemakeDraft draft, {
    bool overwritePrompt = false,
  }) async {
    if (!draft.canSubmit) {
      throw const StoryboardException('invalid_config');
    }
    final node = await service.requireNode(nodeId);
    final clipId = node.clipId;
    if (clipId == null) throw const StoryboardException('invalid_config');
    final clip = await service.shots.getShot(clipId);
    if (clip == null) throw const MediaException(MediaFailure.invalid_media);
    final existing = clip.prompt.trim();
    if (existing.isNotEmpty && !overwritePrompt) {
      throw const StoryboardException('prompt_exists');
    }
    final snapshot = service.shots.snapshot(clip);
    await service.shots.apply(clipId, {
      ...snapshot,
      'prompt': draft.prompt,
      if (draft.durationSeconds != null)
        'duration_ms': draft.durationSeconds! * 1000,
    });
    await service.updateNodeMetadata(nodeId, (metadata) {
      return {
        ...?metadata,
        'videoRemake': {
          'preset': draft.preset.value,
          'sourceVideoAssetId': draft.sourceVideoAssetId,
          'modelId': draft.model?.modelId,
          'ratio': draft.ratio,
          'resolution': draft.resolution,
          'warnings': draft.warnings,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        },
      };
    });
    return service.requireNode(nodeId);
  }

  String _autoShotTitle(AutoShotDraft draft) {
    final title = draft.title.trim();
    return title.isEmpty
        ? tr(
            LocaleKeys.productionAutoShotTitle,
            namedArgs: {'index': '${draft.index}'},
          )
        : title;
  }

  /// 分段重拍：复制原视频片段为同设定的新节点，把时长收窄为所选区间并附带补充要求，
  /// 返回新节点供界面按现有生成链路（能力门控）提交；不修改原节点。
  Future<CanvasNode> prepareRetakeSegment(
    ProductionCanvasService service,
    String nodeId, {
    required WorkingOverlayService overlay,
    required Duration start,
    required Duration end,
    String? instruction,
    CanvasHistory? history,
  }) async {
    final node = await service.requireNode(nodeId);
    final clip = node.clipId == null
        ? null
        : await service.shots.getShot(node.clipId!);
    if (clip == null || clip.kind != 'video' || end <= start) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final asset = await service.videoSource(nodeId);
    final info = await service.library.media.probe(
      service.library.resolve(asset),
    );
    if (!info.hasVideo ||
        start < Duration.zero ||
        end > info.duration ||
        end - start < const Duration(milliseconds: 500)) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final copy = await service.copyVideo(
      nodeId,
      overlay: overlay,
      history: history,
    );
    final copyClip = await service.shots.getShot(copy.clipId!);
    if (copyClip == null) {
      throw const MediaException(MediaFailure.invalid_media);
    }
    final extra = instruction?.trim() ?? '';
    final prompt = extra.isEmpty ? copyClip.prompt : '${copyClip.prompt} $extra'.trim();
    await service.shots.apply(copy.clipId!, {
      ...service.shots.snapshot(copyClip),
      'prompt': prompt,
      'duration_ms': (end - start).inMilliseconds,
      'title': tr(
        LocaleKeys.productionRetakeTitle,
        namedArgs: {
          'title': copyClip.title,
          'start': _formatSeconds(start),
          'end': _formatSeconds(end),
        },
      ),
    });
    return service.requireNode(copy.id);
  }

  String _formatSeconds(Duration value) =>
      '${(value.inMilliseconds / 1000).toStringAsFixed(1)}s';

  Future<CanvasNode> _run(
    ProductionCanvasService service,
    String nodeId,
    String operation,
    Future<EncodedMedia> Function(
      MediaService media,
      String path,
      MediaCancellation token,
    )
    transform,
    String Function(String stem) name,
    ProductionNodePlacement? Function()? place,
    VideoToolSource? inputSource,
    MediaCancellation? cancellation,
  ) async {
    _log.info('started operation=$operation node=$nodeId');
    final source = inputSource?.asset ?? await service.videoSource(nodeId);
    final token = cancellation ?? MediaCancellation();
    if (token.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final library = service.library;
    final result = await transform(
      library.media,
      inputSource?.path ?? library.resolve(source),
      token,
    );
    try {
      final asset = await library.importFile(
        result.file,
        name: name(p.basenameWithoutExtension(source.name)),
        novelId: service.novelId,
        purpose: AssetPurpose.production_video_tool,
        cancellation: token,
      );
      inputSource?.onImported(asset);
      // 已登记资产完成节点挂接；迟到取消由调用方连同输出一起返回。
      // 处理要几秒，落点在入库后再算，用的是画布此刻的布局。
      final node = await service.addDerivedOutput(
        nodeId,
        asset.id,
        placement: place?.call(),
      );
      _log.info(
        'completed operation=$operation node=$nodeId output=${node.id}',
      );
      return node;
    } finally {
      await result.dispose();
    }
  }
}
