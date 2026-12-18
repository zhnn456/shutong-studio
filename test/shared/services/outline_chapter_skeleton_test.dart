// 职责: 总纲 → 章节骨架 — 解析、差异清单与按章号幂等落库
// 关联文件:
//   lib/shared/services/outline_chapter_skeleton.dart
//   lib/shared/services/novel_content.dart（ensureChaptersFromSkeleton）
//   lib/shared/database/novel_content_daos/chapter_dao.dart
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_daos/chapter_dao.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/outline_chapter_skeleton.dart';

void main() {
  group('解析骨架', () {
    test('读得懂标准 JSON，章按号排序并带出卷顺序', () {
      final plan = parseOutlineSkeletonResponse('''
{"volumes":["卷一 闽北","卷二 州府"],
 "chapters":[
   {"num":2,"title":"旧印","volume":"卷一 闽北","summary":"夜审"},
   {"num":1,"title":"入城","volume":"卷一 闽北","summary":"被扣"},
   {"num":"第 3 章","title":"","volume":"卷二 州府","summary":"转押"}
 ]}''');

      expect(plan.chapterCount, 3);
      expect(plan.chapters.map((c) => c.num), [1, 2, 3]);
      expect(plan.chapters.first.title, '入城');
      expect(plan.chapters.last.displayTitle, '第 3 章');
      expect(plan.volumeOrder, ['卷一 闽北', '卷二 州府']);
    });

    test('带代码围栏与中文键也能解析', () {
      final plan = parseOutlineSkeletonResponse('''
```json
{"章节":[{"章号":1,"标题":"开篇","卷":"正文","内容":"主角出场"}]}
```''');
      expect(plan.chapters.single.title, '开篇');
      expect(plan.chapters.single.summary, '主角出场');
    });

    test('没有章号的条目被丢弃，全空时报格式错误', () {
      final plan = parseOutlineSkeletonResponse(
        '{"chapters":[{"num":1,"title":"甲"},{"title":"没有章号"}]}',
      );
      expect(plan.chapters.length, 1);
      expect(
        () => parseOutlineSkeletonResponse('{"chapters":[{"title":"甲"}]}'),
        throwsFormatException,
      );
      expect(() => parseOutlineSkeletonResponse(''), throwsFormatException);
      expect(
        () => parseOutlineSkeletonResponse('不是 JSON'),
        throwsFormatException,
      );
    });

    test('同名章号只保留最后一条，不重复建章', () {
      final plan = parseOutlineSkeletonResponse(
        '{"chapters":[{"num":1,"title":"旧"},{"num":1,"title":"新"}]}',
      );
      expect(plan.chapters.single.title, '新');
    });
  });

  group('差异清单', () {
    test('已有章号跳过，缺的进待建，新卷单独列出', () {
      final plan = OutlineSkeletonPlan(
        chapters: const [
          OutlineSkeletonChapter(num: 1, title: '甲', volume: '卷一'),
          OutlineSkeletonChapter(num: 2, title: '乙', volume: '卷一'),
          OutlineSkeletonChapter(num: 3, title: '丙', volume: '卷二'),
        ],
        volumeOrder: const ['卷一', '卷二'],
      );

      final diff = diffOutlineSkeleton(
        plan: plan,
        chapters: [
          Chapter(
            id: 'c1',
            type: nodeTypeChapter,
            parentId: 'v1',
            siblingOrder: 1,
            title: '甲',
            outline: '',
            content: '',
            wordCount: 0,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            deletedAt: DateTime.now(),
            chapterNum: 1,
          ),
          Chapter(
            id: 'v1',
            type: nodeTypeVolume,
            siblingOrder: 1,
            title: '卷一',
            outline: '',
            content: '',
            wordCount: 0,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            deletedAt: DateTime.now(),
          ),
        ],
      );

      expect(diff.alreadyExists, 1);
      expect(diff.toCreate.map((c) => c.num), [2, 3]);
      expect(diff.newVolumes, ['卷二']);
      expect(diff.isNoop, isFalse);
      expect(diff.totalAfterApply, 3);
    });

    test('骨架与现有完全一致时是空操作', () {
      final plan = const OutlineSkeletonPlan(
        chapters: [OutlineSkeletonChapter(num: 1, volume: '卷一')],
        volumeOrder: ['卷一'],
      );
      final diff = diffOutlineSkeleton(
        plan: plan,
        chapters: [
          Chapter(
            id: 'c1',
            type: nodeTypeChapter,
            siblingOrder: 1,
            title: '甲',
            outline: '',
            content: '',
            wordCount: 0,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            deletedAt: DateTime.now(),
            chapterNum: 1,
          ),
          Chapter(
            id: 'v1',
            type: nodeTypeVolume,
            siblingOrder: 1,
            title: '卷一',
            outline: '',
            content: '',
            wordCount: 0,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            deletedAt: DateTime.now(),
          ),
        ],
      );
      expect(diff.isNoop, isTrue);
      expect(diff.alreadyExists, 1);
    });
  });

  group('ensureChaptersFromSkeleton', () {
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

    test('空库按骨架建卷建章，卷名对、一句话摘要进 synopsis 而不是章纲', () async {
      final created = await service.ensureChaptersFromSkeleton(const [
        OutlineSkeletonChapter(num: 1, title: '入城', volume: '卷一 闽北', summary: '被扣夜审'),
        OutlineSkeletonChapter(num: 2, volume: '卷一 闽北', summary: '旧印现世'),
        OutlineSkeletonChapter(num: 3, title: '转押', volume: '卷二 州府', summary: '解往州府'),
      ]);

      expect(created.length, 3);
      final tree = await dao.getTree();
      final volumes = tree.where((node) => node.isVolume).toList();
      expect(volumes.map((v) => v.title), ['卷一 闽北', '卷二 州府']);

      final bodies = tree.where((node) => node.isChapter).toList()
        ..sort((a, b) => (a.chapterNum ?? 0).compareTo(b.chapterNum ?? 0));
      expect(bodies.length, 3);
      // getTree 是轻量树（不带章纲正文），章纲要单章查。
      final first = await dao.getById(bodies[0].id);
      expect(first!.title, '入城');
      expect(
        first.synopsis,
        '被扣夜审',
        reason: '拆章只给一句话，应落 synopsis 供预览',
      );
      expect(first.outline, '', reason: '一句话不是章纲，outline 必须留空等成形');
      expect(bodies[0].title, '入城');
      expect(bodies[1].title, isNull, reason: '没给标题的章显示「第 N 章」');
      expect(bodies[2].parentId, volumes[1].id);
    });

    test('重复执行不重复建章', () async {
      const skeleton = [
        OutlineSkeletonChapter(num: 1, volume: '卷一', summary: '甲'),
        OutlineSkeletonChapter(num: 2, volume: '卷一', summary: '乙'),
      ];
      expect((await service.ensureChaptersFromSkeleton(skeleton)).length, 2);

      final again = await service.ensureChaptersFromSkeleton(skeleton);
      expect(again, isEmpty);
      expect((await dao.getTree()).where((n) => n.isChapter).length, 2);
    });

    test('已有正文的章不动，只补缺口', () async {
      await dao.insert(
        ChaptersCompanion.insert(
          id: 'c1',
          type: nodeTypeChapter,
          siblingOrder: 1,
          outline: const Value('原章纲'),
          content: const Value('已经写了三千字'),
        ),
      );

      final created = await service.ensureChaptersFromSkeleton(const [
        OutlineSkeletonChapter(num: 1, title: '新标题', volume: '卷一', summary: '新章纲'),
        OutlineSkeletonChapter(num: 2, title: '第二章', volume: '卷一', summary: '乙'),
      ]);

      expect(created.length, 1);
      final first = await dao.getById('c1');
      expect(first!.content, '已经写了三千字');
      expect(first.outline, '原章纲', reason: '已存在的章号一律不覆盖');
    });

    test('同名卷复用，不重复建卷', () async {
      await dao.insert(
        ChaptersCompanion.insert(
          id: 'v1',
          type: nodeTypeVolume,
          siblingOrder: 1,
          title: const Value('卷一'),
        ),
      );

      await service.ensureChaptersFromSkeleton(const [
        OutlineSkeletonChapter(num: 1, volume: '卷一', summary: '甲'),
      ]);

      final volumes = (await dao.getTree()).where((n) => n.isVolume).toList();
      expect(volumes.length, 1);
      final chapter = (await dao.getTree()).firstWhere((n) => n.isChapter);
      expect(chapter.parentId, 'v1');
    });

    test('传空骨架不报错也不建任何东西', () async {
      expect(await service.ensureChaptersFromSkeleton(const []), isEmpty);
      expect((await dao.getTree()), isEmpty);
    });
  });
}
