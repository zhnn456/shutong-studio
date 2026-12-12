// 职责: 从本项目数据库装载剧本质量门的输入快照。
//
// 说明: 门规则在 script_gates.dart（纯函数、不碰数据库）；本文件只负责把
//       集 / 场 / 元素（动作与对白）/ 出场角色 / 爽点 / 地点读出来。
//       场号按场头（scene_heading）的 sort_order 在集内排队得出，与界面一致。
//
// 关联文件:
//   lib/shared/services/review/script_gates.dart
//   lib/shared/database/novel_content_daos/screenplay_dao.dart
//   THIRD_PARTY_NOTICES.md
import 'package:drift/drift.dart';

import '../../database/novel_content_database.dart';
import 'script_gates.dart';

class ScriptGateSource {
  const ScriptGateSource(
    this._database, {
    this.defaultTargetSeconds = 180,
    this.params = const ScriptGateParams(),
  });

  final NovelContentDatabase _database;

  /// 集上没有单独设目标时长时使用的默认值。短剧一格默认 3 分钟。
  final int? defaultTargetSeconds;

  final ScriptGateParams params;

  Future<ScriptGateInput> load(String screenplayId) async {
    final episodes = await (_database.select(_database.screenplayEpisodes)
          ..where(
            (t) =>
                t.screenplayId.equals(screenplayId) &
                t.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.episodeNumber)]))
        .get();

    final scenes = await (_database.select(_database.screenplayScenes)
          ..where(
            (t) =>
                t.screenplayId.equals(screenplayId) &
                t.deletedAt.equals(notDeletedSentinel),
          ))
        .get();
    final sceneIds = scenes.map((scene) => scene.id).toList();
    final episodesById = {
      for (final episode in episodes) episode.id: episode.episodeNumber,
    };

    final headings = sceneIds.isEmpty
        ? const <ScreenplaySceneElementRow>[]
        : await (_database.select(_database.screenplaySceneElements)..where(
                (t) =>
                    t.type.equals('scene_heading') &
                    t.sceneId.isIn(sceneIds) &
                    t.deletedAt.equals(notDeletedSentinel),
              ))
            .get();
    final headingByScene = {
      for (final heading in headings) heading.sceneId: heading,
    };

    // 场号：同一集内按场头 sort_order 排队，与 dao.getSceneNumber 的口径一致。
    final ordered = [...scenes]
      ..sort((a, b) {
        final orderA = headingByScene[a.id]?.sortOrder ?? 0;
        final orderB = headingByScene[b.id]?.sortOrder ?? 0;
        final byScene = orderA.compareTo(orderB);
        return byScene != 0
            ? byScene
            : a.id.compareTo(b.id);
      });
    final sceneNumberById = <String, int>{};
    final counter = <String, int>{};
    for (final scene in ordered) {
      final next = (counter[scene.episodeId] ?? 0) + 1;
      counter[scene.episodeId] = next;
      sceneNumberById[scene.id] = next;
    }

    final elements = sceneIds.isEmpty
        ? const <ScreenplaySceneElementRow>[]
        : await (_database.select(_database.screenplaySceneElements)..where(
                (t) =>
                    t.sceneId.isIn(sceneIds) &
                    t.type.isNotValue('scene_heading') &
                    t.deletedAt.equals(notDeletedSentinel),
              )
        ..orderBy([
          (t) => OrderingTerm.asc(t.sceneId),
          (t) => OrderingTerm.asc(t.sortOrder),
        ]))
            .get();

    final sceneCharacters = sceneIds.isEmpty
        ? const <ScreenplaySceneCharacterRow>[]
        : await (_database.select(_database.screenplaySceneCharacters)..where(
                (t) =>
                    t.sceneId.isIn(sceneIds) &
                    t.deletedAt.equals(notDeletedSentinel),
              ))
            .get();
    final castByScene = <String, List<String>>{};
    for (final row in sceneCharacters) {
      castByScene.putIfAbsent(row.sceneId, () => []).add(row.characterId);
    }

    final beats = await (_database.select(_database.screenplayBeats)..where(
          (t) =>
              t.screenplayId.equals(screenplayId) &
              t.deletedAt.equals(notDeletedSentinel),
        ))
        .get();
    final beatIdsByEpisode = <String, List<String>>{};
    for (final beat in beats) {
      beatIdsByEpisode.putIfAbsent(beat.episodeId, () => []).add(beat.id);
    }

    final elementsByScene = <String, List<ScreenplaySceneElementRow>>{};
    for (final element in elements) {
      elementsByScene.putIfAbsent(element.sceneId, () => []).add(element);
    }

    final gateScenes = <ScriptGateScene>[];
    for (final scene in ordered) {
      final episodeNumber = episodesById[scene.episodeId];
      if (episodeNumber == null) continue; // 悬挂场次由大纲门去报
      final actions = <String>[];
      final lines = <ScriptGateLine>[];
      String? speaker;
      var voiceOver = false;
      for (final element in elementsByScene[scene.id] ?? const []) {
        switch (element.type) {
          case 'character':
            speaker = element.characterId;
            voiceOver = _isVoiceOver(element.extension);
          case 'action':
          case 'subtitle':
            actions.add(element.textContent);
            speaker = null;
          case 'dialogue':
            lines.add(
              ScriptGateLine(
                text: element.textContent,
                speakerId: speaker,
                isVoiceOver: voiceOver,
              ),
            );
          default:
            break;
        }
      }
      gateScenes.add(
        ScriptGateScene(
          id: scene.id,
          episodeNumber: episodeNumber,
          sceneNumber: sceneNumberById[scene.id] ?? 0,
          locationId: headingByScene[scene.id]?.locationId,
          actionTexts: actions,
          lines: lines,
          castIds: castByScene[scene.id] ?? const [],
        ),
      );
    }

    final profiles = await (_database.select(_database.characterProfiles)
          ..where((t) => t.deletedAt.equals(notDeletedSentinel)))
        .get();
    final locations = await (_database.select(_database.locations)
          ..where((t) => t.deletedAt.equals(notDeletedSentinel)))
        .get();

    return ScriptGateInput(
      params: params,
      episodes: [
        for (final episode in episodes)
          ScriptGateEpisode(
            number: episode.episodeNumber,
            targetSeconds: episode.targetSeconds,
            hook: episode.hook,
            cliff: episode.cliff,
            hookBeatScene: episode.hookBeatScene,
            hookBeatBeat: episode.hookBeatBeat,
            beatIds: beatIdsByEpisode[episode.id] ?? const [],
          ),
      ],
      scenes: gateScenes,
      knownCharacterIds: {for (final profile in profiles) profile.id},
      knownLocationIds: {for (final location in locations) location.id},
      defaultTargetSeconds: defaultTargetSeconds,
    );
  }

  /// 画外音标记：(V.O.) / (O.S.) / （画外）都算。
  static bool _isVoiceOver(String extension) {
    final text = extension.toUpperCase().replaceAll(' ', '');
    return text.contains('V.O') ||
        text.contains('O.S') ||
        text.contains('VO') ||
        text.contains('OS') ||
        extension.contains('画外');
  }
}