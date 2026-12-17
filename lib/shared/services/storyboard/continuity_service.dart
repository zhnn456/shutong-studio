// 职责: 编排段连续性出口、对白审稿与导演试跑预设，保持纯计算不污染数据库。
// 关联文件:
//   lib/shared/models/production/continuity.dart
//   lib/shared/services/storyboard/service.dart
//   lib/desktop/features/storyboard/edit_form.dart
import 'package:drift/drift.dart';

import '../../database/novel_content_database.dart' show notDeletedSentinel;
import '../../models/production/continuity.dart';
import '../../models/production/input.dart';
import '../../models/video/request.dart';
import 'service.dart';

class ContinuityService {
  const ContinuityService(this.service);

  final StoryboardService service;

  /// 读取片段连续性出口。
  Future<ContinuityOut?> readOut(String clipId) async {
    final clip = await service.getShot(clipId);
    return ContinuityOut.tryParse(clip?.continuityOut);
  }

  /// 保存某段结尾连续状态；变化时自动把下一段标记为过期。
  Future<void> saveOut(String clipId, ContinuityOut? value) =>
      service.setContinuityOut(clipId, value);

  /// 计算某段生成时实际使用的提示词（追加承接上段连续性描述）。
  Future<String> effectivePrompt(String clipId) async {
    final clip = await service.getShot(clipId);
    if (clip == null) {
      throw const StoryboardException('source_missing');
    }
    final suffix = await service.continuitySuffixFor(clip);
    return suffix.isEmpty ? clip.prompt : '${clip.prompt}\n\n$suffix';
  }

  /// 段被删除或重排后调用，标记下游段连续性过期并返回受影响段数。
  Future<int> invalidateScene({
    required String? sceneId,
    required String episodeId,
    String? exceptClipId,
  }) async {
    await service.markSceneContinuityStale(
      sceneId,
      episodeId,
      exceptClipId: exceptClipId,
    );
    final rows = sceneId != null
        ? await service.sceneShots(sceneId)
        : (await service.episodeClips(episodeId))
              .where((row) => row.sceneId == null)
              .toList();
    return rows.where((row) => row.continuityStale).length;
  }

  /// 从剧本正文元素拼出「角色：台词」原文，供对白审稿使用。
  Future<String> scriptSourceForEpisode(String episodeId) async {
    final db = service.database;
    final scenes = await (db.select(db.screenplayScenes)..where(
          (t) =>
              t.episodeId.equals(episodeId) &
              t.deletedAt.equals(notDeletedSentinel),
        ))
        .get();
    if (scenes.isEmpty) return '';
    final ids = scenes.map((scene) => scene.id).toList();
    // 场号按场头元素的 sort_order 排队，与 dao.getSceneNumber 口径一致。
    final headings = await (db.select(db.screenplaySceneElements)..where(
          (t) =>
              t.sceneId.isIn(ids) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.type.equals('scene_heading'),
        ))
        .get();
    final headingOrder = {
      for (final heading in headings) heading.sceneId: heading.sortOrder,
    };
    scenes.sort((a, b) {
      final byOrder = (headingOrder[a.id] ?? 0).compareTo(
        headingOrder[b.id] ?? 0,
      );
      return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
    });
    final order = {for (var i = 0; i < scenes.length; i++) scenes[i].id: i};
    final elements = await (db.select(db.screenplaySceneElements)..where(
          (t) =>
              t.sceneId.isIn(ids) &
              t.deletedAt.equals(notDeletedSentinel) &
              t.type.isIn(const ['character', 'dialogue']),
        ))
        .get();
    final profiles = await (db.select(db.characterProfiles)..where(
          (t) => t.deletedAt.equals(notDeletedSentinel),
        ))
        .get();
    final names = {for (final profile in profiles) profile.id: profile.name};
    elements.sort((a, b) {
      final byScene = (order[a.sceneId] ?? 0).compareTo(order[b.sceneId] ?? 0);
      return byScene != 0 ? byScene : a.sortOrder.compareTo(b.sortOrder);
    });
    final buffer = StringBuffer();
    String? speaker;
    for (final element in elements) {
      if (element.type == 'character') {
        speaker = names[element.characterId] ?? element.characterId ?? '';
        continue;
      }
      if (element.type == 'dialogue' && (speaker ?? '').isNotEmpty) {
        buffer.writeln('$speaker：${element.textContent}');
      }
    }
    return buffer.toString();
  }

  /// 对白审稿：读取集内片段的对白（取标题/同框角色 + 提示词中的对白行）对比原文。
  Future<DialogueReviewResult> reviewEpisode(
    String episodeId,
    String sourceScript,
  ) async {
    final clips = await service.episodeClips(episodeId);
    final segments = <SegmentDialogueLine>[];
    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      final lines = clip.prompt
          .split(RegExp(r'\r?\n'))
          .where((line) => line.trim().isNotEmpty)
          .toList();
      for (final line in lines) {
        final match = RegExp(
          r'^\s*([^\s：:，。！？!?]{1,16})\s*[：:]\s*(.+)$',
        ).firstMatch(line);
        if (match == null) continue;
        segments.add(
          SegmentDialogueLine(
            segmentId: clip.id,
            character: match.group(1)!.trim(),
            text: match.group(2)!.trim(),
            segmentIndex: i,
          ),
        );
      }
    }
    return reviewDialogue(source: sourceScript, segments: segments);
  }

  /// 导演预设试跑计划：不写库、不发起生成，仅返回建议提示词与输入。
  Future<DirectorRehearsalPlan> rehearsalPlan(
    String clipId,
    DirectorPreset preset,
  ) async {
    final clip = await service.getShot(clipId);
    if (clip == null) {
      throw const StoryboardException('source_missing');
    }
    final previous = preset.injectsContinuity
        ? await service.previousClip(clip)
        : null;
    final continuity = ContinuityOut.tryParse(previous?.continuityOut);
    final suffix = continuity?.formatForPrompt() ?? '';
    final prompt = suffix.isEmpty ? clip.prompt : '${clip.prompt}\n\n$suffix';
    final inputs = [...clip.inputs];
    String? firstFrame;
    final tailAssetId = previous?.adoptedAssetId;
    if (preset == DirectorPreset.tailFrameMatch &&
        tailAssetId != null &&
        tailAssetId.isNotEmpty &&
        !inputs.any(
          (input) =>
              !input.isPrompt &&
              (input.role == VideoInputRole.first_frame ||
                  input.role == VideoInputRole.last_frame),
        )) {
      firstFrame = tailAssetId;
      inputs.add(
        ProductionInput.asset(tailAssetId, VideoInputRole.first_frame),
      );
    }
    return DirectorRehearsalPlan(
      clipId: clipId,
      preset: preset,
      prompt: prompt,
      continuityFromClipId: previous?.id,
      firstFrameAssetId: firstFrame,
      inputs: inputs,
      preexistingInputIds: {for (final input in clip.inputs) input.id},
      clipInMs: clip.clipInMs,
      clipOutMs: clip.clipOutMs,
    );
  }
}
