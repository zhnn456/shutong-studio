// 职责: 创建或复用内置 demo 剧本 — 初始化作品元数据、内容库及其完整示例素材
// 关联文件:
//   lib/shared/services/initialization/demo_screenplay_data.dart
//   lib/shared/database/app_database.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/utils/storage_paths.dart

import 'package:drift/drift.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:flutter/services.dart';

import '../../database/app_database.dart';
import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/content_kind.dart';
import '../../models/novel_type.dart';
import '../../models/screenplay_element.dart';
import '../novel_content.dart';
import '../screenplay_service.dart';
import '../../utils/short_entity_id.dart';
import 'demo_screenplay_data.dart';
import 'demo_short_drama_data.dart';
import '../image_library_service.dart';

final _log = AppLogger.forModule('DemoScreenplay');

Future<void> seedDemoScreenplay(AppDatabase database) async {
  final existing = await database.novelDao.getShelfByTitle(demoScreenplayTitle);
  if (existing != null) {
    _log.info('skip seed: shelf title exists id=${existing.id}');
    return;
  }
  await createDemoScreenplay(database);
}

Future<void> seedShortDramaSampleScreenplay(AppDatabase database) async {
  final existing = await database.novelDao.getShelfByTitle(
    shortDramaSampleTitle,
  );
  if (existing != null) {
    final dbPath = existing.contentDatabasePath;
    if (dbPath != null) {
      final contentDb = NovelContentDatabase(dbPath);
      try {
        final episodes = await (contentDb.select(
          contentDb.screenplayEpisodes,
        )..where((t) => t.deletedAt.equals(DateTime.fromMillisecondsSinceEpoch(0))))
            .get();
        if (episodes.length >= shortDramaSampleEpisodes.length) {
          final currentCover = existing.coverAssetId == null
              ? null
              : await database.assetDao.getAsset(existing.coverAssetId!);
          if (currentCover == null ||
              currentCover.path?.contains('short_drama_cover') != true) {
            final newCoverId = await _prepareDemoScreenplayCover(
              database,
              existing.id,
              assetPath: 'assets/images/demo/short_drama_cover.jpg',
            );
            if (newCoverId != null) {
              await (database.update(database.novels)
                    ..where((t) => t.id.equals(existing.id)))
                  .write(NovelsCompanion(coverAssetId: Value(newCoverId)));
            }
          }
          _log.info('skip short drama sample: shelf title exists id=${existing.id}');
          return;
        }
      } finally {
        await contentDb.close();
      }
    }
    await database.novelDao.softDelete(existing.id);
    _log.info('upgrade short drama sample to 20 episodes old=${existing.id}');
  }
  await createShortDramaSampleScreenplay(database);
}

Future<String> createDemoScreenplay(
  AppDatabase database, {
  ShortEntityIdBuilder idBuilder = buildShortEntityId,
}) {
  return _createSeededScreenplay(
    database,
    idBuilder: idBuilder,
    title: demoScreenplayTitle,
    seasonTitle: demoScreenplaySeasonTitle,
    description: demoScreenplayDescription,
    tags: demoScreenplayTags,
    category: demoScreenplayCategory,
    episodes: demoScreenplayEpisodes,
    characters: demoScreenplayCharacters,
    locations: demoScreenplayLocations,
    documents: demoScreenplayDocuments,
    beats: demoScreenplayBeats,
    scenes: demoScreenplayScenes,
  );
}

Future<String> createShortDramaSampleScreenplay(
  AppDatabase database, {
  ShortEntityIdBuilder idBuilder = buildShortEntityId,
}) {
  return _createSeededScreenplay(
    database,
    idBuilder: idBuilder,
    title: shortDramaSampleTitle,
    seasonTitle: shortDramaSampleSeasonTitle,
    description: shortDramaSampleDescription,
    tags: shortDramaSampleTags,
    category: shortDramaSampleCategory,
    coverAssetPath: 'assets/images/demo/short_drama_cover.jpg',
    episodes: shortDramaSampleEpisodes,
    characters: shortDramaSampleCharacters,
    locations: shortDramaSampleLocations,
    documents: shortDramaSampleDocuments,
    beats: shortDramaSampleBeats,
    scenes: shortDramaSampleScenes,
  );
}

/// 基于内置 20 集都市逆袭短剧范本骨架创建一份独立可编辑的新短剧项目（不改动范本本身）。
Future<String> createShortDramaFromTemplate(
  AppDatabase database, {
  required String title,
  String? description,
  String? category,
  List<String>? tags,
  ShortEntityIdBuilder idBuilder = buildShortEntityId,
}) {
  final trimmed = title.trim();
  return _createSeededScreenplay(
    database,
    idBuilder: idBuilder,
    title: trimmed.isEmpty ? '新短剧项目（基于范本）' : trimmed,
    seasonTitle: shortDramaSampleSeasonTitle,
    description: description ?? shortDramaSampleDescription,
    tags: tags ?? const <String>['短剧', '都市逆袭', '模板新建'],
    category: category ?? shortDramaSampleCategory,
    coverAssetPath: 'assets/images/demo/short_drama_cover.jpg',
    episodes: shortDramaSampleEpisodes,
    characters: shortDramaSampleCharacters,
    locations: shortDramaSampleLocations,
    documents: shortDramaSampleDocuments,
    beats: shortDramaSampleBeats,
    scenes: shortDramaSampleScenes,
  );
}

Future<String> _createSeededScreenplay(
  AppDatabase database, {
  required ShortEntityIdBuilder idBuilder,
  required String title,
  required String seasonTitle,
  required String description,
  required List<String> tags,
  required String category,
  String coverAssetPath = 'assets/images/demo/screenplay_cover.webp',
  required List<DemoScreenplayEpisodeSeed> episodes,
  required List<DemoScreenplayCharacterSeed> characters,
  required List<DemoScreenplayLocationSeed> locations,
  required List<DemoScreenplayDocumentSeed> documents,
  required List<DemoScreenplayBeatSeed> beats,
  required List<DemoScreenplaySceneSeed> scenes,
}) async {
  final screenplayId = idBuilder(ShortEntityIdType.screenplay);
  // 先建内容库再登记作品：失败只需删掉刚建的库文件，不会留下残缺作品。
  final contentDatabasePath = await buildNovelContentDatabasePath(screenplayId);
  try {
    final contentDatabase = NovelContentDatabase(contentDatabasePath);
    try {
      await _seedDemoContent(
        contentDatabase,
        idBuilder: idBuilder,
        seasonTitle: seasonTitle,
        episodes: episodes,
        characters: characters,
        locations: locations,
        documents: documents,
        beats: beats,
        scenes: scenes,
      );
    } finally {
      await contentDatabase.close();
    }
    final coverAssetId = await _prepareDemoScreenplayCover(
      database,
      screenplayId,
      assetPath: coverAssetPath,
    );
    await database.novelDao.create(
      id: screenplayId,
      title: title,
      description: description,
      coverAssetId: coverAssetId,
      contentDatabasePath: contentDatabasePath,
      tags: tags,
      category: category,
      contentKind: contentKindScreenplay,
      type: novelTypeOriginal,
    );
  } catch (error, stackTrace) {
    await NovelContentDatabase.deleteFiles(contentDatabasePath);
    Error.throwWithStackTrace(error, stackTrace);
  }
  return screenplayId;
}

Future<String?> _prepareDemoScreenplayCover(
  AppDatabase database,
  String screenplayId, {
  String assetPath = 'assets/images/demo/screenplay_cover.webp',
}) async {
  try {
    final data = await rootBundle.load(assetPath);
    final fileName = assetPath.split('/').last;
    return (await buildImageLibraryService(database).importBytes(
      data.buffer.asUint8List(),
      name: fileName,
      novelId: screenplayId,
      purpose: AssetPurpose.cover,
    )).id;
  } catch (error, stackTrace) {
    _log.error(
      '[FILE][demo_screenplay][COVER] failed to prepare demo cover',
      error: error,
      stackTrace: stackTrace,
    );
    return null;
  }
}

Future<void> _seedDemoContent(
  NovelContentDatabase database, {
  required ShortEntityIdBuilder idBuilder,
  required String seasonTitle,
  required List<DemoScreenplayEpisodeSeed> episodes,
  required List<DemoScreenplayCharacterSeed> characters,
  required List<DemoScreenplayLocationSeed> locations,
  required List<DemoScreenplayDocumentSeed> documents,
  required List<DemoScreenplayBeatSeed> beats,
  required List<DemoScreenplaySceneSeed> scenes,
}) async {
  final contentService = NovelContentService(database, idBuilder: idBuilder);
  final screenplayService = ScreenplayService(database, idBuilder: idBuilder);
  final structure = await screenplayService.createInitialStructure(
    plannedEpisodeCount: episodes.length,
  );
  await screenplayService.updateSeason(
    seasonId: structure.seasonId,
    title: seasonTitle,
    plannedEpisodeCount: Value<int?>(episodes.length),
  );

  final episodeIds = <int, String>{1: structure.episodeId};
  for (final episode in episodes) {
    final episodeId = episode.number == 1
        ? structure.episodeId
        : await screenplayService.createEpisode(
            seasonId: structure.seasonId,
            title: episode.title,
          );
    episodeIds[episode.number] = episodeId;
    await screenplayService.updateEpisode(
      episodeId: episodeId,
      title: episode.title,
    );
    await screenplayService.updateEpisodeOutline(
      episodeId: episodeId,
      outline: episode.outline,
    );
  }

  final characterIds = <String, String>{};
  for (final character in characters) {
    final id = await contentService.createCharacterProfile(
      name: character.name,
      role: character.role,
      gender: character.gender,
      aliases: character.aliases,
      tags: character.tags,
      biography: character.summary,
      appearance: character.appearance,
      description: character.description,
      currentState: character.currentState,
      identity: character.identity,
      age: character.age,
      motivation: character.motivation,
      arc: character.arc,
      personality: character.personality,
      behaviorTags: [
        for (final tag in character.behaviorTags)
          CharacterBehaviorTag(tag: tag.tag, context: tag.context),
      ],
    );
    characterIds[character.key] = id;
  }

  final locationIds = <String, String>{};
  for (final location in locations) {
    final parentId = location.parentKey == null
        ? null
        : locationIds[location.parentKey];
    final id = await contentService.locationsService.createLocation(
      name: location.name,
      description: location.description,
      type: location.type,
      parentId: parentId,
      tags: location.tags.isEmpty
          ? const []
          : location.tags.split(',').map((tag) => tag.trim()).toList(),
    );
    locationIds[location.key] = id;
  }

  for (final document in documents) {
    await contentService.documentsService.createDocument(
      type: document.type,
      title: document.title,
      content: document.content,
      tags: document.tags,
      category: document.category,
      status: document.status,
    );
  }

  final root = await database.screenplayDao.getRoot();
  if (root == null) {
    throw StateError('Demo screenplay root was not created.');
  }
  final beatIds = <String, String>{};
  for (final beat in beats) {
    final episodeId = episodeIds[beat.episodeNumber];
    if (episodeId == null) {
      throw StateError(
        'Demo screenplay beat has no episode: ${beat.episodeNumber}',
      );
    }
    beatIds[beat.key] = await screenplayService.createBeat(
      screenplayId: root.id,
      episodeId: episodeId,
      actNumber: beat.actNumber,
      title: beat.title,
      description: beat.description,
    );
  }

  for (final scene in scenes) {
    final episodeId = episodeIds[scene.episodeNumber];
    if (episodeId == null) {
      throw StateError(
        'Demo screenplay scene has no episode: ${scene.episodeNumber}',
      );
    }
    final heading = scene.elements.firstWhere(
      (element) => element.type == ScreenplayElementType.scene_heading.name,
    );
    final sceneId = await screenplayService.createScene(
      screenplayId: root.id,
      episodeId: episodeId,
      beatId: scene.beatKey == null ? null : beatIds[scene.beatKey],
      interiorExterior: heading.interiorExterior,
      locationId: heading.locationKey == null
          ? null
          : locationIds[heading.locationKey],
      timeLabel: heading.timeLabel ?? '',
      synopsis: scene.synopsis,
      title: scene.title,
      emotion: scene.emotion,
      events: [
        for (final event in scene.events) Map<String, dynamic>.from(event),
      ],
      stage: scene.stage,
    );
    await screenplayService.writeElements(
      sceneId: sceneId,
      elements: [
        for (final element in scene.elements)
          if (element.type != ScreenplayElementType.scene_heading.name)
            ScreenplayElement(
              type: screenplayElementTypeFromName(element.type),
              text: element.text,
              characterId: element.characterKey == null
                  ? null
                  : characterIds[element.characterKey],
              extension: element.extension,
              interiorExterior: element.interiorExterior,
              locationId: element.locationKey == null
                  ? null
                  : locationIds[element.locationKey],
              timeLabel: element.timeLabel,
            ),
      ],
    );
  }
}
