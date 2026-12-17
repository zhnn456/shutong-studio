// 职责: 短剧分镜与生产画布双向同步：段框/参考图/首帧/镜头表投影、采用到短剧写新版本与回退、
// 过期提示、生成统计与脚本节点交给短剧自动制作。所有投影幂等不重复建节点。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/storyboard/continuity_service.dart
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../database/novel_content_database.dart';
import '../../localization/locale_keys.dart';
import '../../models/production/continuity.dart';
import '../../models/production/media_versions.dart' show MediaVersionSource;
import '../../models/production/input.dart';
import '../../models/video/request.dart';
import '../storyboard/service.dart';
import 'canvas_service.dart';

const String storyboardProjectionKey = 'storyboardProjection';
const String storyboardAdoptionsKey = 'storyboardAdoptions';
const String storyboardScriptHandoffKey = 'storyboardScriptHandoff';

class StoryboardCanvasSyncResult {
  const StoryboardCanvasSyncResult({
    required this.canvasId,
    required this.segmentNodeIds,
    required this.createdNodeIds,
    required this.staleClipIds,
  });

  final String canvasId;
  final Map<String, String> segmentNodeIds;
  final List<String> createdNodeIds;
  final List<String> staleClipIds;

  bool get isEmpty => segmentNodeIds.isEmpty;
}

class StoryboardAdoptionResult {
  const StoryboardAdoptionResult({
    required this.clipId,
    required this.nodeId,
    required this.assetId,
    required this.previousAssetId,
    required this.historyCount,
    this.regeneratedNextClipId,
  });

  final String clipId;
  final String nodeId;
  final String assetId;
  final String? previousAssetId;
  final int historyCount;
  final String? regeneratedNextClipId;
}

class StoryboardCanvasStats {
  const StoryboardCanvasStats({
    required this.totalClips,
    required this.clipsWithResult,
    required this.canvasGeneratedClips,
    required this.versionCount,
    required this.staleClips,
    required this.adoptionCount,
  });

  final int totalClips;
  final int clipsWithResult;
  final int canvasGeneratedClips;
  final int versionCount;
  final int staleClips;
  final int adoptionCount;
}

class StoryboardScriptHandoffResult {
  const StoryboardScriptHandoffResult({
    required this.episodeId,
    required this.clipIds,
    required this.createdClipIds,
    required this.syncResult,
  });

  final String episodeId;
  final List<String> clipIds;
  final List<String> createdClipIds;
  final StoryboardCanvasSyncResult syncResult;
}

class StoryboardCanvasSyncService {
  const StoryboardCanvasSyncService();

  String _clipFingerprint(ProductionClipRow clip) => jsonEncode({
    'title': clip.title,
    'prompt': clip.prompt,
    'updated_at': clip.updatedAt.microsecondsSinceEpoch,
    'adopted_asset_id': clip.adoptedAssetId,
    'duration_ms': clip.durationMs,
    'clip_in_ms': clip.clipInMs,
    'clip_out_ms': clip.clipOutMs,
    'sort_order': clip.sortOrder,
    'scene_id': clip.sceneId,
    'ratio': clip.ratio,
    'resolution': clip.resolution,
    if (clip.continuityOut != null) 'continuity_out': clip.continuityOut,
  });

  Map<String, dynamic>? _projectionOf(CanvasNode node) {
    final raw = node.metadata?[storyboardProjectionKey];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  /// 把剧集分镜段投影到生产画布：段框/片段节点、按顺序的参考图节点、
  /// 首帧=上段尾帧、镜头表文本节点；幂等复用已有节点并记录指纹。
  Future<StoryboardCanvasSyncResult> syncEpisode({
    required ProductionCanvasService service,
    required StoryboardService shots,
    required String episodeId,
  }) async {
    final canvas = await shots.ensureCanvas(episodeId);
    final clips = await shots.episodeClips(episodeId);
    final nodes = await service.content(canvas.id);
    final existing = [...nodes.nodes];
    final existingEdgeIds = {for (final edge in nodes.edges) edge.id};
    final created = <String>[];
    final segmentNodeIds = <String, String>{};
    final stale = <String>[];
    final now = DateTime.now();
    Future<void> ensureProjectionEdge({
      required String clipId,
      required String role,
      required int order,
      required String sourceId,
      required String targetId,
      String type = canvasEdgeTypeAssociation,
      String? label,
    }) async {
      final edgeId = 'sbproj:$clipId:$role:$order';
      if (existingEdgeIds.contains(edgeId)) {
        return;
      }
      await service.db.canvasDao.insertEdge(
        CanvasEdge(
          id: edgeId,
          canvasId: canvas.id,
          sourceNodeId: sourceId,
          targetNodeId: targetId,
          type: type,
          label: label,
          createdAt: now,
          updatedAt: now,
        ),
      );
      existingEdgeIds.add(edgeId);
    }

    CanvasNode? findRole(String clipId, String role, [Object order = 0]) {
      for (final node in existing) {
        if (node.metadata?['storyboardClipId'] == clipId &&
            node.metadata?['storyboardRole'] == role &&
            (node.metadata?['storyboardOrder'] ?? 0) == order) {
          return node;
        }
      }
      return null;
    }

    final bySceneLastAsset = <String?, String?>{};
    final bySceneLastShot = <String?, String>{};
    for (final clip in clips) {
      final shot = await shots.ensureClipNode(clip.id);
      segmentNodeIds[clip.id] = shot.id;

      final fingerprint = _clipFingerprint(clip);
      final previousMeta = _projectionOf(shot);
      if (previousMeta != null &&
          previousMeta['fingerprint'] != null &&
          previousMeta['fingerprint'] != fingerprint) {
        stale.add(clip.id);
      }

      String? firstFrame;
      final sceneKey = clip.sceneId;
      if (sceneKey != null) {
        firstFrame = bySceneLastAsset[sceneKey];
      }

      // 首帧=上段尾帧：上段有采用图片结果时投影为独立参考图节点。
      CanvasNode? firstFrameNode;
      if (firstFrame != null && firstFrame.isNotEmpty) {
        final firstKey = findRole(clip.id, 'first_frame');
        if (firstKey != null) {
          firstFrameNode = firstKey;
        } else {
          final asset = await service.library.database.assetDao.getAsset(
            firstFrame,
          );
          if (asset != null && asset.type == 'image') {
            final node = await service.addImageAssetNode(
              source: shot,
              assetId: firstFrame,
              title: tr(LocaleKeys.productionStoryboardFirstFrameTitle),
              metadata: {
                'storyboardClipId': clip.id,
                'storyboardRole': 'first_frame',
                'storyboardOrder': 0,
              },
            );
            created.add(node.id);
            existing.add(node);
            firstFrameNode = node;
          }
        }
      }

      // 参考图按输入编号排序投影；同一资产只保留一个节点。
      final referenceAssets = <(String, String?)>[];
      for (final input in clip.inputs) {
        if (input.isPrompt) continue;
        if (input.role != VideoInputRole.reference_image) continue;
        if (input.refType == ProductionInputType.asset) {
          referenceAssets.add((input.refId, input.roleName));
        } else if (input.refType == ProductionInputType.node) {
          CanvasNode? refNode;
          for (final item in existing) {
            if (item.id == input.refId) {
              refNode = item;
              break;
            }
          }
          final assetId = refNode?.mediaAssetId;
          if (assetId != null && assetId.isNotEmpty) {
            referenceAssets.add((assetId, input.roleName));
          }
        }
      }
      final referenceNodes = <(int, CanvasNode)>[];
      for (var i = 0; i < referenceAssets.length; i++) {
        final (assetId, roleName) = referenceAssets[i];
        final refOrder = i + 1;
        final existingRef = findRole(clip.id, 'reference_image', refOrder);
        if (existingRef != null) {
          referenceNodes.add((refOrder, existingRef));
          continue;
        }
        final asset = await service.library.database.assetDao.getAsset(assetId);
        if (asset == null || asset.type != 'image') continue;
        final node = await service.addImageAssetNode(
          source: shot,
          assetId: assetId,
          title:
              '${tr(LocaleKeys.productionStoryboardReferenceTitle, namedArgs: {'index': refOrder.toString().padLeft(2, '0')})}'
              '${roleName == null || roleName.isEmpty ? '' : tr(LocaleKeys.productionStoryboardReferenceRole, namedArgs: {'role': roleName})}',
          metadata: {
            'storyboardClipId': clip.id,
            'storyboardRole': 'reference_image',
            'storyboardOrder': refOrder,
          },
        );
        created.add(node.id);
        existing.add(node);
        referenceNodes.add((refOrder, node));
      }

      // 镜头表文本节点：展示时间/参数/提示词/连续性出口。
      final continuity = ContinuityOut.tryParse(clip.continuityOut);
      final clipLabel = clip.title.isEmpty ? clip.kind : clip.title;
      final tableContent = [
        '| ${tr(LocaleKeys.productionStoryboardTableField)} | '
            '${tr(LocaleKeys.productionStoryboardTableContent)} |',
        '| --- | --- |',
        '| ${tr(LocaleKeys.productionStoryboardTableClip)} | $clipLabel |',
        '| ${tr(LocaleKeys.productionStoryboardTableDuration)} | ${clip.durationMs ?? 0} ms |',
        '| ${tr(LocaleKeys.productionStoryboardTableRange)} | ${clip.clipInMs ?? 0} / ${clip.clipOutMs ?? clip.durationMs ?? 0} ms |',
        '| ${tr(LocaleKeys.productionStoryboardTableFormat)} | ${clip.ratio} · ${clip.resolution} |',
        '| ${tr(LocaleKeys.productionStoryboardTableModel)} | ${clip.modelId ?? '—'} |',
        '| ${tr(LocaleKeys.productionStoryboardTableAsset)} | ${clip.adoptedAssetId ?? '—'} |',
        '| ${tr(LocaleKeys.productionStoryboardTablePrompt)} | ${clip.prompt.replaceAll('\n', ' ')} |',
        if (continuity != null && continuity.isNotEmpty)
          '| ${tr(LocaleKeys.productionStoryboardTableContinuityOut)} | ${continuity.formatForPrompt()} |',
        if (clip.continuityStale)
          '| ${tr(LocaleKeys.productionStoryboardTableContinuity)} | '
              '${tr(LocaleKeys.productionStoryboardTableContinuityStale)} |',
      ].join('\n');
      final tableNode = findRole(clip.id, 'shot_table');
      CanvasNode tableCurrent = tableNode ?? shot;
      if (tableNode == null) {
        final node = await service.addText(
          canvas.id,
          title: tr(
            LocaleKeys.productionStoryboardShotTableTitle,
            namedArgs: {'title': clipLabel},
          ),
          content: tableContent,
        );
        await service.updateNodeMetadata(
          node.id,
          (metadata) => {
            ...?metadata,
            'storyboardClipId': clip.id,
            'storyboardRole': 'shot_table',
            'storyboardOrder': 0,
          },
        );
        created.add(node.id);
        existing.add(node);
        tableCurrent = node;
      } else if (tableNode.content != tableContent) {
        await service.updateText(
          tableNode.id,
          title: tableNode.title,
          content: tableContent,
        );
      }

      // 投影边：把首帧/参考图/镜头表接到片段节点，段与段按顺序连成时间线。
      if (firstFrameNode != null) {
        await ensureProjectionEdge(
          clipId: clip.id,
          role: 'first_frame',
          order: 0,
          sourceId: firstFrameNode.id,
          targetId: shot.id,
          label: 'first_frame',
        );
      }
      for (final (refOrder, refNode) in referenceNodes) {
        await ensureProjectionEdge(
          clipId: clip.id,
          role: 'reference_image',
          order: refOrder,
          sourceId: refNode.id,
          targetId: shot.id,
          label: 'reference_image',
        );
      }
      if (tableNode != null || tableCurrent.id != shot.id) {
        await ensureProjectionEdge(
          clipId: clip.id,
          role: 'shot_table',
          order: 0,
          sourceId: tableCurrent.id,
          targetId: shot.id,
          label: 'shot_table',
        );
      }
      final previousShotId = bySceneLastShot[sceneKey];
      if (previousShotId != null && previousShotId != shot.id) {
        await ensureProjectionEdge(
          clipId: clip.id,
          role: 'sequence',
          order: 0,
          sourceId: previousShotId,
          targetId: shot.id,
          type: canvasEdgeTypeTimeline,
          label: 'sequence',
        );
      }
      bySceneLastShot[sceneKey] = shot.id;

      final metadataPatch = <String, dynamic>{
        ...?previousMeta,
        'clip_id': clip.id,
        'scene_id': clip.sceneId,
        'title': clip.title,
        'fingerprint': fingerprint,
        'clip_updated_at_ms': clip.updatedAt.millisecondsSinceEpoch,
        'reference_asset_ids': [for (final item in referenceAssets) item.$1],
        'first_frame_asset_id': firstFrame,
        'stale': false,
      };
      await service.updateNodeMetadata(
        shot.id,
        (metadata) => {...?metadata, storyboardProjectionKey: metadataPatch},
      );

      if (clip.adoptedAssetId != null && clip.adoptedAssetId!.isNotEmpty) {
        bySceneLastAsset[sceneKey] = clip.adoptedAssetId;
      }
    }

    return StoryboardCanvasSyncResult(
      canvasId: canvas.id,
      segmentNodeIds: segmentNodeIds,
      createdNodeIds: created,
      staleClipIds: stale,
    );
  }

  /// 返回分镜已更新而画布投影过期的段 id。
  Future<List<String>> staleClipIds({
    required ProductionCanvasService service,
    required StoryboardService shots,
    required String episodeId,
  }) async {
    final clips = await shots.episodeClips(episodeId);
    final canvas = await shots.ensureCanvas(episodeId);
    final content = await service.content(canvas.id);
    final byClip = <String, CanvasNode>{};
    for (final node in content.nodes) {
      final projection = _projectionOf(node);
      final clipId = projection?['clip_id'] as String?;
      if (clipId != null) byClip[clipId] = node;
    }
    final stale = <String>[];
    for (final clip in clips) {
      final node = byClip[clip.id];
      final projection = node == null ? null : _projectionOf(node);
      if (projection == null) continue;
      if (projection['fingerprint'] != _clipFingerprint(clip)) {
        stale.add(clip.id);
      }
    }
    return stale;
  }

  /// 画布结果“采用到短剧”：写节点版本栈与短剧采用资产（不重复建节点/版本），
  /// 记录可回退历史；可选把后续段首帧改为新尾帧并提示重生成。
  Future<StoryboardAdoptionResult> adoptResultToStoryboard({
    required ProductionCanvasService service,
    required StoryboardService shots,
    required CanvasNode node,
    String? assetId,
    bool regenerateFollowing = false,
  }) async {
    final clipId = node.clipId;
    if (clipId == null) {
      throw const StoryboardException('invalid_config');
    }
    final clip = (await shots.getShot(clipId)) ??
        (throw const StoryboardException('source_missing'));
    var selected = assetId;
    if (selected == null || selected.isEmpty) {
      selected = node.mediaAssetId;
    }
    if (selected == null || selected.isEmpty) {
      selected = clip.adoptedAssetId;
    }
    if (selected == null || selected.isEmpty) {
      throw const StoryboardException('invalid_result');
    }
    final previous = clip.adoptedAssetId;
    final history = <Map<String, dynamic>>[
      for (final item in (node.metadata?[storyboardAdoptionsKey] as List? ?? const []))
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    // 同一资产重复采用不追加版本记录。
    final alreadyCurrent = previous == selected &&
        history.isNotEmpty &&
        history.last['asset_id'] == selected;
    await service.adopt(
      node.id,
      selected,
      source: MediaVersionSource.generate,
    );
    if (!alreadyCurrent) {
      history.add({
        'asset_id': selected,
        'previous_asset_id': previous,
        'applied_at': DateTime.now().toIso8601String(),
      });
    }
    final refreshedClip = (await shots.getShot(clipId))!;
    await service.updateNodeMetadata(node.id, (metadata) {
      final existing = metadata?[storyboardProjectionKey] is Map
          ? Map<String, dynamic>.from(
              metadata![storyboardProjectionKey] as Map,
            )
          : <String, dynamic>{};
      return {
        ...?metadata,
        storyboardAdoptionsKey: history,
        storyboardProjectionKey: {
          ...existing,
          'clip_id': clipId,
          'fingerprint': _clipFingerprint(refreshedClip),
          'clip_updated_at_ms': refreshedClip.updatedAt.millisecondsSinceEpoch,
          'stale': false,
        },
      };
    });
    String? nextClipId;
    if (regenerateFollowing) {
      final next = await shots.nextClip(refreshedClip);
      if (next != null) {
        final inputs = [
          for (final input in next.inputs)
            if (input.role != VideoInputRole.first_frame ||
                !input.roleName.contains('first'))
              input,
          ProductionInput.asset(selected, VideoInputRole.first_frame),
        ];
        await shots.restoreInputs(
          next.id,
          inputs.map((input) => input.toJson()).toList(),
        );
        nextClipId = next.id;
      }
    }
    return StoryboardAdoptionResult(
      clipId: clipId,
      nodeId: node.id,
      assetId: selected,
      previousAssetId: previous,
      historyCount: history.length,
      regeneratedNextClipId: nextClipId,
    );
  }

  /// 回退最近一次“采用到短剧”，恢复上一采用资产（节点/版本不删除）。
  Future<StoryboardAdoptionResult?> revertAdoption({
    required ProductionCanvasService service,
    required StoryboardService shots,
    required String nodeId,
  }) async {
    final node = await service.requireNode(nodeId);
    final clipId = node.clipId;
    if (clipId == null) return null;
    final rawHistory = node.metadata?[storyboardAdoptionsKey];
    final history = [
      for (final item in (rawHistory as List? ?? const []))
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    if (history.isEmpty) return null;
    final last = history.removeLast();
    final previousAssetId = last['previous_asset_id'] as String?;
    final clip = (await shots.getShot(clipId))!;
    if (previousAssetId == null || previousAssetId.isEmpty) {
      await (shots.database.update(shots.database.productionClips)
            ..where((t) => t.id.equals(clipId)))
          .write(
            ProductionClipsCompanion(
              adoptedAssetId: const Value(null),
              updatedAt: Value(DateTime.now()),
            ),
          );
      await service.updateNodeMetadata(
        nodeId,
        (metadata) => {
          ...?metadata,
          storyboardAdoptionsKey: history,
        },
      );
      return StoryboardAdoptionResult(
        clipId: clipId,
        nodeId: nodeId,
        assetId: '',
        previousAssetId: clip.adoptedAssetId,
        historyCount: history.length,
      );
    }
    await service.adopt(
      nodeId,
      previousAssetId,
      source: MediaVersionSource.upload,
    );
    await service.updateNodeMetadata(
      nodeId,
      (metadata) => {
        ...?metadata,
        storyboardAdoptionsKey: history,
      },
    );
    return StoryboardAdoptionResult(
      clipId: clipId,
      nodeId: nodeId,
      assetId: previousAssetId,
      previousAssetId: clip.adoptedAssetId,
      historyCount: history.length,
    );
  }

  /// 画布生成计入短剧统计：返回片段、采用结果、画布生成版本、过期数与采用次数。
  Future<StoryboardCanvasStats> episodeStats({
    required ProductionCanvasService service,
    required StoryboardService shots,
    required String episodeId,
  }) async {
    final clips = await shots.episodeClips(episodeId);
    final canvas = await shots.ensureCanvas(episodeId);
    final content = await service.content(canvas.id);
    final clipIds = clips.map((clip) => clip.id).toSet();
    var generatedNodes = 0;
    var versionCount = 0;
    var adoptionCount = 0;
    for (final node in content.nodes) {
      if (node.clipId == null || !clipIds.contains(node.clipId)) continue;
      // 投影出来的参考图/首帧/镜头表节点不算生成结果，只统计片段节点。
      if (node.metadata?['storyboardRole'] != null) continue;
      final versions = node.metadata?['mediaVersions'];
      if (versions is List && versions.isNotEmpty) {
        versionCount += versions.length;
        final generated = versions.where(
          (item) => item is Map && item['source'] == 'generate',
        );
        if (generated.isNotEmpty) generatedNodes++;
      }
      final adoptions = node.metadata?[storyboardAdoptionsKey];
      if (adoptions is List) adoptionCount += adoptions.length;
    }
    final stale = await staleClipIds(
      service: service,
      shots: shots,
      episodeId: episodeId,
    );
    return StoryboardCanvasStats(
      totalClips: clips.length,
      clipsWithResult: clips
          .where(
            (clip) =>
                clip.adoptedAssetId != null &&
                clip.adoptedAssetId!.isNotEmpty,
          )
          .length,
      canvasGeneratedClips: generatedNodes,
      versionCount: versionCount,
      staleClips: stale.length,
      adoptionCount: adoptionCount,
    );
  }

  /// 脚本节点“交给短剧自动制作”：按行幂等创建分镜片段并投影到画布。
  Future<StoryboardScriptHandoffResult> sendScriptNodeToStoryboard({
    required ProductionCanvasService service,
    required StoryboardService shots,
    required String nodeId,
    String? episodeId,
  }) async {
    final node = await service.requireNode(nodeId);
    if (node.type != canvasNodeTypeText) {
      throw const StoryboardException('invalid_config');
    }
    final targetEpisode =
        episodeId ?? await service.episodeForCanvas(node.canvasId);
    if (targetEpisode.isEmpty) {
      throw const StoryboardException('invalid_config');
    }
    final lines = node.content
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final existingMap = <String, String>{};
    final raw = node.metadata?[storyboardScriptHandoffKey];
    if (raw is Map && raw['episode_id'] == targetEpisode) {
      final mapping = raw['lines'];
      if (mapping is Map) {
        for (final entry in mapping.entries) {
          existingMap['${entry.key}'] = '${entry.value}';
        }
      }
    }
    final clipIds = <String>[];
    final created = <String>[];
    final nextMap = <String, String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final hash = base64Url.encode(utf8.encode(line)).replaceAll('=', '');
      final existingId = existingMap[hash];
      if (existingId != null) {
        final existingClip = await shots.getShot(existingId);
        if (existingClip != null) {
          clipIds.add(existingId);
          nextMap[hash] = existingId;
          continue;
        }
      }
      final clip = await shots.createVideo(
        targetEpisode,
        values: {
          'title': tr(
          LocaleKeys.productionStoryboardDefaultShotTitle,
          namedArgs: {'index': '${i + 1}'},
        ),
          'prompt': line,
          'duration_ms': 4000,
          'ratio': '9:16',
          'resolution': '720p',
        },
      );
      clipIds.add(clip.id);
      created.add(clip.id);
      nextMap[hash] = clip.id;
    }
    await service.updateNodeMetadata(
      nodeId,
      (metadata) => {
        ...?metadata,
        storyboardScriptHandoffKey: {
          'episode_id': targetEpisode,
          'lines': nextMap,
        },
      },
    );
    final sync = await syncEpisode(
      service: service,
      shots: shots,
      episodeId: targetEpisode,
    );
    return StoryboardScriptHandoffResult(
      episodeId: targetEpisode,
      clipIds: clipIds,
      createdClipIds: created,
      syncResult: sync,
    );
  }
}
