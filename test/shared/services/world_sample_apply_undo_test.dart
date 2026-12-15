// 职责: 样本套用的副作用记录与「撤销套用」回滚链路测试。
// 关键约束: 撤销只回滚本次新建的条目，用户套用后自己新增的条目必须留下。
// 关联文件:
//   lib/shared/services/world_manual.dart

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/world_manual.dart';

const WorldSample _sample = WorldSample(
  id: 'builtin.test',
  name: '汴京巿井·宋刑名',
  genre: '古装探案',
  summary: '北宋汴京的市井与刑名',
  manual: WorldManual(
    name: '汴京巿井·宋刑名',
    oneLine: '汴京城里死的每一个人，都带着一张宋刑名的状纸',
    factionsActive: '开封府、皇城司',
    locationsAvailable: '汴河码头',
  ),
  factionSeeds: <String>['开封府', '皇城司'],
  locationSeeds: <String>['汴河码头', '瓦子勾栏'],
);

Future<List<String>> _aliveItems(NovelContentDatabase db) async {
  final rows = await (db.select(db.items)
        ..where((t) => t.deletedAt.equals(notDeletedSentinel)))
      .get();
  return rows.map((row) => row.title).toList();
}

Item _faction(String id, String title, String content, DateTime at) => Item(
  id: id,
  type: 'faction',
  title: title,
  content: content,
  status: 'active',
  category: '',
  sortOrder: 0,
  createdAt: at,
  updatedAt: at,
  deletedAt: notDeletedSentinel,
);

Future<List<String>> _aliveLocations(NovelContentDatabase db) async {
  final rows = await (db.select(db.locations)
        ..where((t) => t.deletedAt.equals(notDeletedSentinel)))
      .get();
  return rows.map((row) => row.name).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('样本套用与撤销', () {
    late NovelContentDatabase db;

    setUp(() {
      db = NovelContentDatabase.forTest(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('空手册套用后撤销，手册消失且新建条目全部撤掉', () async {
      final applied = await applyWorldSample(db, _sample, '我在南宋靠说书探案');
      expect(applied.created, 4, reason: '2 个势力 + 2 个地点');
      expect(applied.hadManual, isFalse);
      expect((await readWorldManual(db))!.factionsActive, '开封府、皇城司');
      expect(await _aliveItems(db), containsAll(<String>['开封府', '皇城司']));
      expect(await _aliveLocations(db), containsAll(<String>['汴河码头', '瓦子勾栏']));

      await revertWorldSampleApply(db, applied, '我在南宋靠说书探案');

      expect(await readWorldManual(db), isNull, reason: '套用前没有手册，撤销就该回到没有');
      expect(await _aliveItems(db), isEmpty);
      expect(await _aliveLocations(db), isEmpty);
    });

    test('有手册套用后撤销，手册字段回到套用前', () async {
      await saveWorldManual(
        db,
        const WorldManual(
          name: '我在南宋靠说书探案',
          oneLine: '临安瓦舍里，说书人一句话能定人生死',
          factionsActive: '临安府',
        ),
        '我在南宋靠说书探案',
      );

      final applied = await applyWorldSample(db, _sample, '我在南宋靠说书探案');
      expect(applied.hadManual, isTrue);
      final afterApply = (await readWorldManual(db))!;
      expect(afterApply.name, '我在南宋靠说书探案', reason: '套用不能把书名换成样本名');
      expect(afterApply.factionsActive, '开封府、皇城司', reason: '内容要换成样本的');

      await revertWorldSampleApply(db, applied, '我在南宋靠说书探案');

      final back = await readWorldManual(db);
      expect(back, isNotNull, reason: '套用前有手册，撤销要留下原来的手册');
      expect(back!.name, '我在南宋靠说书探案');
      expect(back.oneLine, '临安瓦舍里，说书人一句话能定人生死');
      expect(back.factionsActive, '临安府');
      expect(await _aliveItems(db), isEmpty);
      expect(await _aliveLocations(db), isEmpty);
    });

    test('同名条目不会重复建，撤销也不误删既有条目', () async {
      await db.itemDao.upsert(
        _faction('it_existing', '开封府', '原本就有的势力', DateTime(2026)),
      );

      final applied = await applyWorldSample(db, _sample, '测试书');
      expect(applied.created, 3, reason: '开封府已存在，只新建 3 个');
      expect(applied.createdItemIds.length, 1);

      await revertWorldSampleApply(db, applied, '测试书');

      final alive = await _aliveItems(db);
      expect(alive, <String>['开封府'], reason: '原有条目不能被撤销牵连');
      expect(await _aliveLocations(db), isEmpty);
    });

    test('撤销只删本次新建，套用后自己加的条目留下', () async {
      final applied = await applyWorldSample(db, _sample, '测试书');

      await db.itemDao.upsert(
        _faction('it_later', '后来加的镖局', '', DateTime(2026, 12, 15)),
      );

      await revertWorldSampleApply(db, applied, '测试书');

      final alive = await _aliveItems(db);
      expect(alive, <String>['后来加的镖局']);
    });
  });
}
