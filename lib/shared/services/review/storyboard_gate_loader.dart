// 职责: 把生产库里的镜头行装配成分镜门的输入。
//
// 关联文件:
//   lib/shared/services/review/storyboard_gates.dart
//   lib/shared/database/novel_content_database.dart (production_clips / screenplay_beats)

import 'dart:convert';

import 'package:drift/drift.dart';

import '../../database/novel_content_database.dart';
import 'storyboard_gates.dart';

class StoryboardGateSource {
  const StoryboardGateSource(
    this.database, {
    this.thresholds = const StoryboardGateThresholds(),
  });

  final NovelContentDatabase database;
  final StoryboardGateThresholds thresholds;

  /// [screenplayId] 是剧本根 id。
  Future<StoryboardGateInput> load(String screenplayId) async {
    final episodes = await (database.select(database.screenplayEpisodes)
          ..where(
            (table) =>
                table.screenplayId.equals(screenplayId) &
                table.deletedAt.equals(notDeletedSentinel),
          )
          ..orderBy([(table) => OrderingTerm.asc(table.episodeNumber)]))
        .get();
    if (episodes.isEmpty) {
      return StoryboardGateInput(episodes: const [], thresholds: thresholds);
    }
    final episodeNumbers = {
      for (final episode in episodes) episode.id: episode.episodeNumber,
    };

    // 该集剧本里有多少拍：节拍认领门要用它当上限。
    final beats = await (database.select(database.screenplayBeats)
          ..where(
            (table) =>
                table.screenplayId.equals(screenplayId) &
                table.deletedAt.equals(notDeletedSentinel),
          ))
        .get();
    final beatCountByEpisode = <String, int>{};
    for (final beat in beats) {
      beatCountByEpisode[beat.episodeId] =
          (beatCountByEpisode[beat.episodeId] ?? 0) + 1;
    }

    final clips = await (database.select(database.productionClips)
          ..where(
            (table) =>
                table.deletedAt.equals(notDeletedSentinel) &
                table.kind.equals('video') &
                table.episodeId.isIn(episodeNumbers.keys),
          )
          ..orderBy([
            (table) => OrderingTerm.asc(table.sortOrder),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .get();

    final shotsByEpisode = <String, List<StoryboardGateShot>>{};
    for (final clip in clips) {
      final episodeNumber = episodeNumbers[clip.episodeId];
      if (episodeNumber == null) {
        continue;
      }
      final onScreen = _parseOnScreen(clip.onScreenCharacters);
      (shotsByEpisode[clip.episodeId] ??= []).add(
        StoryboardGateShot(
          id: clip.id,
          episodeNumber: episodeNumber,
          seconds: clip.durationMs == null ? null : clip.durationMs! / 1000,
          prompt: clip.prompt,
          hasScene: clip.sceneId != null,
          sortOrder: clip.sortOrder,
          size: clip.shotSize,
          camera: clip.cameraMove,
          onScreenCount: onScreen,
          hasOnScreenData: onScreen > 0,
          crowdNote: clip.crowdNote ?? '',
          beatFrom: clip.beatFrom,
          beatTo: clip.beatTo,
        ),
      );
    }

    return StoryboardGateInput(
      thresholds: thresholds,
      episodes: [
        for (final episode in episodes)
          StoryboardGateEpisode(
            number: episode.episodeNumber,
            targetSeconds: episode.targetSeconds,
            beatCount: beatCountByEpisode[episode.id] ?? 0,
            shots: shotsByEpisode[episode.id] ?? const [],
          ),
      ],
    );
  }

  /// 同框信息存的是 JSON：可以直接是角色 id 数组，也可以是 {"count": N}。
  /// 坏数据当作没记录，不让体检崩。
  int _parseOnScreen(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return 0;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().where((id) => id.trim().isNotEmpty).length;
      }
      if (decoded is Map) {
        final count = decoded['count'];
        if (count is int) {
          return count < 0 ? 0 : count;
        }
        final ids = decoded['ids'];
        if (ids is List) {
          return ids.whereType<String>().where((id) => id.trim().isNotEmpty).length;
        }
      }
      return 0;
    } on FormatException {
      return 0;
    }
  }
}