// 职责: 大纲节拍并进章节树 — beat_id 列、VIEW 暴露、按节拍建章与归组
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/database/novel_content_daos/chapter_dao.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/models/chapter.dart

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_daos/chapter_dao.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/novel_content.dart';

void main() {
  late NovelContentDatabase db;
  late ChapterDao dao;
  late NovelContentService service;

  setUp(() {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    dao = db.chapterDao;
    service = NovelContentService(db, novelId: 'novel-1');
  });

  tearDown(() async {
    await db.close();
  });

  group('beat_id 数据层', () {
    test('章节可以写入 beat_id，并能通过 VIEW 读回', () async {
      await dao.insert(
        ChaptersCompanion.insert(
          id: 'c1',
          type: nodeTypeChapter,
          siblingOrder: 1,
          beatId: const Value('beat-1'),
        ),
      );

      final chapter = await dao.getById('c1');
      expect(chapter, isNotNull);
      expect(chapter!.beatId, 'beat-1');
    });

    test('未归组的章节 beat_id 为 null', () async {
      await dao.insert(
        ChaptersCompanion.insert(
          id: 'c2',
          type: nodeTypeChapter,
          siblingOrder: 1,
        ),
      );

      expect((await dao.getById('c2'))!.beatId, isNull);
    });

    test('setBeatId 能挂组也能取消归组，章节本身不动', () async {
      await dao.insert(
        ChaptersCompanion.insert(
          id: 'c3',
          type: nodeTypeChapter,
          siblingOrder: 1,
          title: const Value('城门夜审'),
          content: const Value('正文不动'),
        ),
      );

      await dao.setBeatId('c3', 'beat-9');
      var chapter = await dao.getById('c3');
      expect(chapter!.beatId, 'beat-9');
      expect(chapter.title, '城门夜审');
      expect(chapter.content, '正文不动');

      await dao.setBeatId('c3', null);
      chapter = await dao.getById('c3');
      expect(chapter!.beatId, isNull);
      expect(chapter.content, '正文不动');
    });

    test('chaptersOfBeat 只返回该节拍的章节，并按章号排序', () async {
      for (final (id, order, beat) in [
        ('b1', 1, 'beat-a'),
        ('b2', 2, 'beat-b'),
        ('b3', 3, 'beat-a'),
      ]) {
        await dao.insert(
          ChaptersCompanion.insert(
            id: id,
            type: nodeTypeChapter,
            siblingOrder: order,
            beatId: Value(beat),
          ),
        );
      }

      final chapters = await dao.chaptersOfBeat('beat-a');
      expect(chapters.map((c) => c.id), ['b1', 'b3']);
    });

    test('lastVolumeId 返回最后一卷；没有卷时返回 null', () async {
      expect(await dao.lastVolumeId(), isNull);

      for (final (id, order) in [('v1', 1), ('v2', 2)]) {
        await dao.insert(
          ChaptersCompanion.insert(
            id: id,
            type: nodeTypeVolume,
            siblingOrder: order,
            title: Value(id),
          ),
        );
      }

      expect(await dao.lastVolumeId(), 'v2');
    });
  });

  group('ensureChaptersForBeat', () {
    test('按节拍建出指定章数，全部带上 beatId', () async {
      final created = await service.ensureChaptersForBeat(
        beatId: 'beat-1',
        beatTitle: '城门夜审',
        chapterCount: 3,
        beatContent: '主角带旧印入城被扣下夜审。',
      );

      expect(created.length, 3);
      final chapters = await dao.chaptersOfBeat('beat-1');
      expect(chapters.length, 3);
      expect(chapters.every((c) => c.beatId == 'beat-1'), isTrue);
    });

    test('第一章用节拍名当标题并预填章纲，后续章留空标题', () async {
      await service.ensureChaptersForBeat(
        beatId: 'beat-2',
        beatTitle: '城门夜审',
        chapterCount: 3,
        beatContent: '节拍描述',
      );

      final chapters = await dao.chaptersOfBeat('beat-2');
      expect(chapters.first.title, '城门夜审');
      expect(chapters.first.outline, '节拍描述');
      expect(chapters[1].title, isNull);
      expect(chapters[1].outline, '');
      expect(chapters[2].title, isNull);
    });

    test('重复执行只补差额，不重复建章', () async {
      await service.ensureChaptersForBeat(
        beatId: 'beat-3',
        beatTitle: '第一节拍',
        chapterCount: 2,
      );
      expect((await dao.chaptersOfBeat('beat-3')).length, 2);

      final again = await service.ensureChaptersForBeat(
        beatId: 'beat-3',
        beatTitle: '第一节拍',
        chapterCount: 2,
      );
      expect(again, isEmpty);
      expect((await dao.chaptersOfBeat('beat-3')).length, 2);

      final grow = await service.ensureChaptersForBeat(
        beatId: 'beat-3',
        beatTitle: '第一节拍',
        chapterCount: 4,
      );
      expect(grow.length, 2);
      expect((await dao.chaptersOfBeat('beat-3')).length, 4);
    });

    test('已有正文的章节不被覆盖', () async {
      await service.ensureChaptersForBeat(
        beatId: 'beat-4',
        beatTitle: '第二节拍',
        chapterCount: 1,
      );
      final first = (await dao.chaptersOfBeat('beat-4')).first;
      await (db.update(db.chapters)..where((t) => t.id.equals(first.id))).write(
        const ChaptersCompanion(content: Value('已经写了两千字')),
      );

      await service.ensureChaptersForBeat(
        beatId: 'beat-4',
        beatTitle: '第二节拍',
        chapterCount: 3,
        beatContent: '不该覆盖',
      );

      final chapters = await dao.chaptersOfBeat('beat-4');
      expect(chapters.length, 3);
      expect(chapters.first.content, '已经写了两千字');
      expect(chapters.first.outline, '');
    });

    test('有卷时新建的章落在最后一卷下', () async {
      await dao.insert(
        ChaptersCompanion.insert(
          id: 'vol-1',
          type: nodeTypeVolume,
          siblingOrder: 1,
          title: const Value('第一卷'),
        ),
      );

      await service.ensureChaptersForBeat(
        beatId: 'beat-5',
        beatTitle: '节拍',
        chapterCount: 2,
      );

      final chapters = await dao.chaptersOfBeat('beat-5');
      expect(chapters.every((c) => c.parentId == 'vol-1'), isTrue);
    });

    test('章数小于 1 时按 1 章处理', () async {
      final created = await service.ensureChaptersForBeat(
        beatId: 'beat-6',
        beatTitle: '节拍',
        chapterCount: 0,
      );
      expect(created.length, 1);
    });
  });
}
