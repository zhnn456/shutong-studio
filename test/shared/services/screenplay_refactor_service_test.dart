import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/screenplay.dart';
import 'package:reveric/shared/models/screenplay_element.dart';
import 'package:reveric/shared/services/screenplay_refactor_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';

void main() {
  test('renameCharacterGlobally updates profile and action/dialogue text', () async {
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);

    final now = DateTime.now();
    await db
        .into(db.characterProfiles)
        .insert(
          CharacterProfilesCompanion.insert(
            id: 'char_1',
            name: '林默',
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );

    final service = ScreenplayService(db);
    final created = await service.createInitialStructure();
    final root = (await db.screenplayDao.getRoot())!;
    final sceneId = await service.createScene(
      screenplayId: root.id,
      episodeId: created.episodeId,
      stage: screenplayStageDraft,
    );
    await service.writeElements(
      sceneId: sceneId,
      elements: const [
        ScreenplayElement(
          type: ScreenplayElementType.action,
          text: '林默推门而入，目光冷峻。',
        ),
        ScreenplayElement(
          type: ScreenplayElementType.character,
          characterId: 'char_1',
        ),
        ScreenplayElement(
          type: ScreenplayElementType.dialogue,
          text: '我林默从不欠人情。',
        ),
      ],
    );

    final refactor = ScreenplayRefactorService(db);
    final result = await refactor.renameCharacterGlobally(
      characterId: 'char_1',
      newName: '陆沉',
    );

    expect(result.updatedProfile, isTrue);
    expect(result.updatedElements, 2);

    final profile = await (db.select(
      db.characterProfiles,
    )..where((t) => t.id.equals('char_1'))).getSingle();
    expect(profile.name, '陆沉');

    final elements = await db.screenplayDao.getDocumentElements(
      created.episodeId,
    );
    expect(
      elements.where((e) => e.type == ScreenplayElementType.action).single.text,
      '陆沉推门而入，目光冷峻。',
    );
    expect(
      elements
          .where((e) => e.type == ScreenplayElementType.dialogue)
          .single
          .text,
      '我陆沉从不欠人情。',
    );
  });
}
