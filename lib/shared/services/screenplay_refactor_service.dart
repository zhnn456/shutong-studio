// 职责: 提供全剧人物与景地的全局名称重构，同步更新档案名与全剧场次正文文本引用。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/models/screenplay_element.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/db-transactions.md

import 'package:drift/drift.dart';

import '../database/novel_content_database.dart';
import '../models/screenplay_element.dart';

class ScreenplayRefactorResult {
  const ScreenplayRefactorResult({
    required this.updatedProfile,
    required this.updatedElements,
  });

  final bool updatedProfile;
  final int updatedElements;
}

class ScreenplayRefactorService {
  const ScreenplayRefactorService(this.database);

  final NovelContentDatabase database;

  static final _notDeleted = DateTime.fromMillisecondsSinceEpoch(0);

  Future<ScreenplayRefactorResult> renameCharacterGlobally({
    required String characterId,
    required String newName,
  }) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return const ScreenplayRefactorResult(
        updatedProfile: false,
        updatedElements: 0,
      );
    }

    return database.transaction(() async {
      final profile = await (database.select(
        database.characterProfiles,
      )..where((t) => t.id.equals(characterId) & t.deletedAt.equals(_notDeleted))).getSingleOrNull();
      if (profile == null) {
        return const ScreenplayRefactorResult(
          updatedProfile: false,
          updatedElements: 0,
        );
      }
      final oldName = profile.name.trim();
      final now = DateTime.now();
      await (database.update(database.characterProfiles)
            ..where((t) => t.id.equals(characterId)))
          .write(
            CharacterProfilesCompanion(
              name: Value(trimmed),
              updatedAt: Value(now),
            ),
          );

      final updatedCount = oldName.isEmpty || oldName == trimmed
          ? 0
          : await _replaceInScreenplayElements(
              oldName: oldName,
              newName: trimmed,
              now: now,
            );

      return ScreenplayRefactorResult(
        updatedProfile: true,
        updatedElements: updatedCount,
      );
    });
  }

  Future<ScreenplayRefactorResult> renameLocationGlobally({
    required String locationId,
    required String newName,
  }) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return const ScreenplayRefactorResult(
        updatedProfile: false,
        updatedElements: 0,
      );
    }

    return database.transaction(() async {
      final location = await (database.select(
        database.locations,
      )..where((t) => t.id.equals(locationId) & t.deletedAt.equals(_notDeleted))).getSingleOrNull();
      if (location == null) {
        return const ScreenplayRefactorResult(
          updatedProfile: false,
          updatedElements: 0,
        );
      }
      final oldName = location.name.trim();
      final now = DateTime.now();
      await (database.update(database.locations)
            ..where((t) => t.id.equals(locationId)))
          .write(
            LocationsCompanion(
              name: Value(trimmed),
              updatedAt: Value(now),
            ),
          );

      final updatedCount = oldName.isEmpty || oldName == trimmed
          ? 0
          : await _replaceInScreenplayElements(
              oldName: oldName,
              newName: trimmed,
              now: now,
            );

      return ScreenplayRefactorResult(
        updatedProfile: true,
        updatedElements: updatedCount,
      );
    });
  }

  Future<int> _replaceInScreenplayElements({
    required String oldName,
    required String newName,
    required DateTime now,
  }) async {
    final rows = await (database.select(
      database.screenplaySceneElements,
    )..where((t) => t.deletedAt.equals(_notDeleted))).get();

    var count = 0;
    for (final row in rows) {
      if (row.type == ScreenplayElementType.scene_heading.name ||
          row.type == ScreenplayElementType.character.name) {
        continue;
      }
      if (!row.textContent.contains(oldName)) {
        continue;
      }
      final replaced = row.textContent.replaceAll(oldName, newName);
      await (database.update(database.screenplaySceneElements)
            ..where((t) => t.id.equals(row.id)))
          .write(
            ScreenplaySceneElementsCompanion(
              textContent: Value(replaced),
              updatedAt: Value(now),
            ),
          );
      count += 1;
    }
    return count;
  }
}
