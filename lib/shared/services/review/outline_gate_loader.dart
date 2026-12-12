// 职责: 从本项目数据库装载大纲质量门的输入快照。
//
// 说明: 门规则本身在 outline_gates.dart（纯函数、不碰数据库）；本文件只负责
//       把剧集 / 场次 / 出场角色 / 爽点 / 地点读出来，拼成引擎认识的形状。
//       本项目尚未建立的字段（钩子、悬念、爽点权重、同框拆解方案、叙事道具）
//       一律传 null，让对应的门自己判定「跳过」。
//
// 关联文件:
//   lib/shared/services/review/outline_gates.dart
//   lib/shared/database/novel_content_database.dart
//   THIRD_PARTY_NOTICES.md
import 'package:drift/drift.dart';

import '../../database/novel_content_database.dart';
import 'outline_gates.dart';

class OutlineGateSource {
  const OutlineGateSource(this._database);

  final NovelContentDatabase _database;

  Future<OutlineGateInput> load(String screenplayId) async {
    final episodes = await (_database.select(_database.screenplayEpisodes)
          ..where(
            (t) =>
                t.screenplayId.equals(screenplayId) &
                t.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.episodeNumber)]))
        .get();
    if (episodes.isEmpty) {
      return const OutlineGateInput(episodeList: []);
    }

    final episodeNumberById = {
      for (final episode in episodes) episode.id: episode.episodeNumber,
    };

    final scenes = await (_database.select(_database.screenplayScenes)
          ..where(
            (t) =>
                t.screenplayId.equals(screenplayId) &
                t.deletedAt.equals(notDeletedSentinel),
          ))
        .get();
    final sceneIds = scenes.map((scene) => scene.id).toList();

    // 场次的地点在标题元素上：scene_heading 的 locationId / timeLabel。
    final headings = sceneIds.isEmpty
        ? const <ScreenplaySceneElementRow>[]
        : await (_database.select(_database.screenplaySceneElements)..where(
                (t) =>
                    t.type.equals('scene_heading') &
                    t.sceneId.isIn(sceneIds) &
                    t.deletedAt.equals(notDeletedSentinel),
              ))
            .get();
    final locationIdByScene = {
      for (final heading in headings)
        if (heading.locationId != null) heading.sceneId: heading.locationId!,
    };

    final sceneCharacters = sceneIds.isEmpty
        ? const <ScreenplaySceneCharacterRow>[]
        : await (_database.select(_database.screenplaySceneCharacters)..where(
                (t) =>
                    t.sceneId.isIn(sceneIds) &
                    t.deletedAt.equals(notDeletedSentinel),
              ))
            .get();
    final characterIdsByScene = <String, Set<String>>{};
    for (final row in sceneCharacters) {
      characterIdsByScene.putIfAbsent(row.sceneId, () => <String>{}).add(
        row.characterId,
      );
    }

    final beats = await (_database.select(_database.screenplayBeats)..where(
          (t) =>
              t.screenplayId.equals(screenplayId) &
              t.deletedAt.equals(notDeletedSentinel),
        ))
        .get();

    final locations = await (_database.select(_database.locations)
          ..where((t) => t.deletedAt.equals(notDeletedSentinel)))
        .get();
    final locationNameById = {
      for (final location in locations) location.id: location.name,
    };

    // 只把「在本剧本里真的出场过」的角色算进角色表：全库角色里没上台的，
    // 不能拿来判失业，否则一份剧本永远红。
    final castIds = {
      for (final ids in characterIdsByScene.values) ...ids,
    };
    final profiles = castIds.isEmpty
        ? const <CharacterProfile>[]
        : await (_database.select(_database.characterProfiles)..where(
              (t) =>
                  t.id.isIn(castIds.toList()) &
                  t.deletedAt.equals(notDeletedSentinel),
            ))
            .get();
    final profileById = {for (final profile in profiles) profile.id: profile};

    final gateCharacters = castIds
        .map(
          (id) => OutlineGateCharacter(
            id: id,
            name: profileById[id]?.name ?? id,
            tier: _tierOf(profileById[id]?.role),
          ),
        )
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    final scenesByEpisode = <String, List<ScreenplaySceneRow>>{};
    for (final scene in scenes) {
      scenesByEpisode.putIfAbsent(scene.episodeId, () => []).add(scene);
    }

    final gateScenes = scenes
        .map(
          (scene) => OutlineGateScene(
            id: scene.id,
            name: scene.title.isEmpty
                ? _sceneLabel(locationNameById[locationIdByScene[scene.id]])
                : scene.title,
            locationId: locationIdByScene[scene.id],
            // 规避方案字段尚未建立，传 null 让门自己跳过而不是判失败。
            episodeNumbers: [
              if (episodeNumberById[scene.episodeId] != null)
                episodeNumberById[scene.episodeId]!,
            ],
          ),
        )
        .toList();

    final gateBeats = beats
        .map(
          (beat) => OutlineGateBeat(
            id: beat.id,
            episode: episodeNumberById[beat.episodeId],
            // 爽点表暂无 major/minor 权重。
          ),
        )
        .toList();

    final gateEpisodes = episodes.map((episode) {
      final episodeScenes = scenesByEpisode[episode.id] ?? const [];
      final cast = <String>{};
      for (final scene in episodeScenes) {
        cast.addAll(characterIdsByScene[scene.id] ?? const <String>{});
      }
      final outline = episode.outline.trim();
      return OutlineGateEpisode(
        number: episode.episodeNumber,
        sceneIds: episodeScenes.map((scene) => scene.id).toList(),
        characterIds: cast.toList(),
        synopsis: outline.isEmpty ? null : outline,
        // 钩子/悬念已建字段：空串就是「建了但没写」，由门判失败。
        hook: episode.hook,
        suspense: episode.cliff,
        scanText: outline.isEmpty ? null : outline,
      );
    }).toList();

    return OutlineGateInput(
      episodes: episodes.length,
      characters: gateCharacters,
      scenes: gateScenes,
      // 叙事道具表尚未建立：null 表示该门跳过。
      props: null,
      beats: gateBeats,
      episodeList: gateEpisodes,
    );
  }

  static OutlineCharacterTier _tierOf(String? role) => switch (role) {
        'protagonist' || 'antagonist' => OutlineCharacterTier.lead,
        'minor' => OutlineCharacterTier.functional,
        _ => OutlineCharacterTier.support,
      };

  static String _sceneLabel(String? locationName) =>
      (locationName == null || locationName.isEmpty) ? '未命名场次' : locationName;
}