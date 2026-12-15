// 职责: 写完一章后节拍状态自动对账 — 只按"章有没有正文"推进，只前进不后退。
// 关联文件:
//   lib/shared/services/novel_content.dart（syncBeatStatus）
//   lib/shared/database/novel_content_daos/chapter_dao.dart
//   lib/shared/models/outline_draft.dart（pending / in_progress / finished）

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/outline_draft.dart';
import 'package:reveric/shared/services/novel_content.dart';

void main() {
  late NovelContentDatabase db;
  late NovelContentService service;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    service = NovelContentService(db, novelId: 'novel-1');
    await db.into(db.outlines).insert(
      OutlinesCompanion.insert(documentId: 'doc-1'),
    );
    await db.into(db.outlineBeats).insert(
      OutlineBeatsCompanion.insert(id: 'beat-1', outlineDocumentId: 'doc-1'),
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<String> beatStatus() async {
    final row = await (db.select(
      db.outlineBeats,
    )..where((table) => table.id.equals('beat-1'))).getSingle();
    return row.status;
  }

  Future<void> addChapter(String id, {String content = ''}) async {
    await db.chapterDao.insert(
      ChaptersCompanion.insert(
        id: id,
        type: nodeTypeChapter,
        siblingOrder: id.hashCode.abs() % 100,
        content: Value(content),
        beatId: const Value('beat-1'),
      ),
    );
  }

  test('节拍下所有章都还没正文时不改状态', () async {
    await addChapter('c1');
    await addChapter('c2');

    await service.syncBeatStatus('beat-1');

    expect(await beatStatus(), outlineStatusPending);
  });

  test('写了一部分 → 进行中', () async {
    await addChapter('c1', content: '城门夜审这一章写完了。');
    await addChapter('c2');

    await service.syncBeatStatus('beat-1');

    expect(await beatStatus(), outlineStatusInProgress);
  });

  test('全部写完 → 已完成', () async {
    await addChapter('c1', content: '第一段写完了。');
    await addChapter('c2', content: '第二段也写完了。');

    await service.syncBeatStatus('beat-1');

    expect(await beatStatus(), outlineStatusFinished);
  });

  test('已完成的节拍不会因为某章被清空而退回进行中', () async {
    await addChapter('c1', content: '第一段写完了。');
    await addChapter('c2', content: '第二段也写完了。');
    await service.syncBeatStatus('beat-1');
    expect(await beatStatus(), outlineStatusFinished);

    // 作者清空了一章正文，节拍已被手动确认完成，不替作者改判断。
    await (db.update(db.chapters)
          ..where((table) => table.id.equals('c2')))
        .write(const ChaptersCompanion(content: Value('')));

    await service.syncBeatStatus('beat-1');

    expect(await beatStatus(), outlineStatusFinished);
  });

  test('节拍下没有章节时不动状态，也不抛错', () async {
    await service.syncBeatStatus('beat-1');

    expect(await beatStatus(), outlineStatusPending);
  });

  test('节拍不存在时静默跳过，不影响正文保存链路', () async {
    await addChapter('c1', content: '有正文。');

    await expectLater(service.syncBeatStatus('beat-missing'), completes);
  });
}
