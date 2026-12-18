// 职责: 验证内容库 v7 → v8 迁移：新增 chapter_nodes.synopsis，把拆章留下的
//       一句话章纲搬到 synopsis 并清空 outline，重建 chapters 视图且可读 synopsis。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/chapter_outline_quality.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  test('v7 老库升到 v8：一句话章纲搬进 synopsis，outline 清空，长章纲原样保留', () async {
    final directory = await Directory.systemTemp.createTemp('novel-v8-');
    final file = File('${directory.path}/content.sqlite');
    addTearDown(() => directory.delete(recursive: true));

    // 先生成当前 schema，再回退成 v7 形态（无 synopsis 列、chapters 视图旧）。
    final seed = NovelContentDatabase.forTest(NativeDatabase(file));
    await seed.select(seed.canvases).get();
    await seed.close();

    final longOutline = '本章目的：${'让宋慈看清印案的来路。' * 14}';
    final raw = sqlite.sqlite3.open(file.path);
    try {
      raw.execute('DROP VIEW chapters');
      raw.execute('ALTER TABLE chapter_nodes DROP COLUMN synopsis');
      raw.execute(
        "INSERT INTO chapter_nodes "
        "(id, type, parent_id, sibling_order, title, outline, brief, content, "
        "word_count, stat, embedding_sync_status, created_at, updated_at, deleted_at) "
        "VALUES ('ch-short', 'chapter', NULL, 0, '入城', '宋慈在升平书坊街被扣下夜审。', '', '', "
        "0, 'draft', 'pending', 1700000000, 1700000000, 0)",
      );
      raw.execute(
        "INSERT INTO chapter_nodes "
        "(id, type, parent_id, sibling_order, title, outline, brief, content, "
        "word_count, stat, embedding_sync_status, created_at, updated_at, deleted_at) "
        "VALUES ('ch-long', 'chapter', NULL, 1, '验印', ?, '', '', "
        "0, 'draft', 'pending', 1700000000, 1700000000, 0)",
        [longOutline],
      );
      raw.execute('PRAGMA user_version = 7');
    } finally {
      raw.dispose();
    }

    final database = NovelContentDatabase.forTest(NativeDatabase(file));
    addTearDown(database.close);

    final version = await database
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(
      version.read<int>('user_version'),
      NovelContentDatabase.currentSchemaVersion,
    );

    final columns = await database
        .customSelect("SELECT name FROM pragma_table_info('chapter_nodes')")
        .get();
    expect(columns.map((row) => row.read<String>('name')), contains('synopsis'));

    final view = await database
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'view' AND name = 'chapters'",
        )
        .get();
    expect(view, hasLength(1));

    final short = await database.chapterDao.getById('ch-short');
    expect(short!.synopsis, '宋慈在升平书坊街被扣下夜审。', reason: '一句话搬到 synopsis 作预览');
    expect(short.outline, '', reason: '一句话不是章纲，必须清空等成形');
    expect(needsOutlineFormation(short), isTrue);

    final long = await database.chapterDao.getById('ch-long');
    expect(long!.outline, longOutline, reason: '作者写过的长章纲不能被搬走');
    expect(long.synopsis, '');

    // 树查询也要能读到 synopsis（骨架板/概览靠它显示一句话摘要）。
    final tree = await database.chapterDao.getTree();
    expect(
      tree.firstWhere((c) => c.id == 'ch-short').synopsis,
      '宋慈在升平书坊街被扣下夜审。',
    );
  });
}
