// 职责: 把生产库里的镜头行装配成分镜门的输入。
//
// 关联文件:
//   lib/shared/services/review/storyboard_gates.dart
//   lib/shared/database/novel_content_database.dart (production_clips)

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
      (shotsByEpisode[clip.episodeId] ??= []).add(
        StoryboardGateShot(
          id: clip.id,
          episodeNumber: episodeNumber,
          seconds: clip.durationMs == null ? null : clip.durationMs! / 1000,
          prompt: clip.prompt,
          hasScene: clip.sceneId != null,
          sortOrder: clip.sortOrder,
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
            shots: shotsByEpisode[episode.id] ?? const [],
          ),
      ],
    );
  }
}