// 职责: 编排剧集与 Fountain / FDX / Markdown / 纯文本文件之间的导入与导出。
// 关联文件:
//   lib/shared/services/screenplay_format_codec.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/services/novel_content_service.dart
//   lib/shared/services/maps_service.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import '../database/novel_content_database.dart';
import '../models/screenplay.dart';
import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';
import '../utils/text_file_decoder.dart';
import 'maps_service.dart';
import 'novel_content.dart';
import 'screenplay_format_codec.dart';
import 'screenplay_service.dart';

class ScreenplayFountainImportResult {
  const ScreenplayFountainImportResult({
    required this.sceneCount,
    required this.createdCharacters,
    required this.createdLocations,
  });

  final int sceneCount;
  final int createdCharacters;
  final int createdLocations;
}

class ScreenplayExportImportService {
  ScreenplayExportImportService({
    required this.database,
    required this.screenplayService,
    required this.contentService,
    required this.locationsService,
  });

  final NovelContentDatabase database;
  final ScreenplayService screenplayService;
  final NovelContentService contentService;
  final LocationsService locationsService;

  Future<Map<String, String>> loadCharacterNames() async {
    final rows = await database.characterProfileDao.getAll();
    return {for (final row in rows) row.id: row.name};
  }

  Future<Map<String, String>> loadLocationNames() async {
    final rows = await database.locationDao.getAll();
    return {for (final row in rows) row.id: row.name};
  }

  Future<String?> exportDocumentToFile({
    required ScreenplayDocument document,
    required ScreenplayExportFormat format,
    required String suggestedBaseName,
    String? title,
    String? episodeTitle,
  }) async {
    final safeBase = _sanitizeFileName(suggestedBaseName);
    final location = await getSaveLocation(
      suggestedName: '$safeBase.${format.extension}',
      acceptedTypeGroups: [
        XTypeGroup(
          label: format.label,
          extensions: [format.extension],
        ),
      ],
    );
    if (location == null) {
      return null;
    }

    final characterNames = await loadCharacterNames();
    final locationNames = await loadLocationNames();
    final file = File(location.path);
    if (format == ScreenplayExportFormat.docx) {
      final bytes = ScreenplayFormatCodec.exportToDocxBytes(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      );
      await file.writeAsBytes(bytes, flush: true);
    } else {
      final content = ScreenplayFormatCodec.export(
        document,
        format: format,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      );
      await file.writeAsString(content, flush: true);
    }
    return location.path;
  }

  Future<String?> pickFountainText() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Fountain / Script',
          extensions: ['fountain', 'txt', 'md'],
        ),
      ],
    );
    if (file == null) {
      return null;
    }
    return decodeImportedTextBytes(await file.readAsBytes());
  }

  Future<ScreenplayFountainImportResult> importFountainIntoEpisode({
    required String screenplayId,
    required String episodeId,
    required String source,
  }) async {
    final parsedScenes = ScreenplayFormatCodec.parseFountainToScenes(source);
    if (parsedScenes.isEmpty) {
      return const ScreenplayFountainImportResult(
        sceneCount: 0,
        createdCharacters: 0,
        createdLocations: 0,
      );
    }

    final existingCharacters = await database.characterProfileDao.getAll();
    final charByName = <String, String>{
      for (final row in existingCharacters)
        row.name.trim().toLowerCase(): row.id,
    };

    final existingLocations = await database.locationDao.getAll();
    final locByName = <String, String>{
      for (final row in existingLocations)
        row.name.trim().toLowerCase(): row.id,
    };

    var createdChars = 0;
    var createdLocs = 0;

    Future<String?> resolveLocationId(String name) async {
      final trimmed = name.trim();
      if (trimmed.isEmpty) {
        return null;
      }
      final key = trimmed.toLowerCase();
      final existing = locByName[key];
      if (existing != null) {
        return existing;
      }
      final id = await locationsService.createLocation(name: trimmed);
      locByName[key] = id;
      createdLocs += 1;
      return id;
    }

    Future<String> resolveCharacterId(String name) async {
      final trimmed = name.trim();
      final key = trimmed.toLowerCase();
      final existing = charByName[key];
      if (existing != null) {
        return existing;
      }
      final id = await contentService.createCharacterProfile(name: trimmed);
      charByName[key] = id;
      createdChars += 1;
      return id;
    }

    for (final parsed in parsedScenes) {
      final locationId = await resolveLocationId(parsed.locationName);
      final sceneId = await screenplayService.createScene(
        screenplayId: screenplayId,
        episodeId: episodeId,
        interiorExterior: parsed.interiorExterior,
        locationId: locationId,
        timeLabel: parsed.timeLabel,
        title: parsed.title,
        stage: screenplayStageDraft,
      );

      if (parsed.elements.isNotEmpty) {
        final elements = <ScreenplayElement>[];
        for (final item in parsed.elements) {
          if (item.type == ScreenplayElementType.character) {
            final charId = await resolveCharacterId(
              item.characterName ?? '角色',
            );
            elements.add(
              ScreenplayElement(
                type: ScreenplayElementType.character,
                characterId: charId,
                extension: item.extension,
              ),
            );
          } else {
            elements.add(
              ScreenplayElement(
                type: item.type,
                text: item.text,
              ),
            );
          }
        }
        await screenplayService.writeElements(
          sceneId: sceneId,
          elements: elements,
        );
      }
    }

    return ScreenplayFountainImportResult(
      sceneCount: parsedScenes.length,
      createdCharacters: createdChars,
      createdLocations: createdLocs,
    );
  }

  static String _sanitizeFileName(String name) {
    final base = p.basenameWithoutExtension(name).trim();
    final cleaned = base.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    return cleaned.isEmpty ? 'screenplay' : cleaned;
  }
}
