// 职责: 验证内容库 v5 → v6 迁移：补画布/片段新列、建操作日志表、重建 chapters 视图且保留旧数据。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/storyboard/service.dart
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  test('v5 真实 schema 升级到 v6 保留数据并补齐新列/新表/视图', () async {
    final directory = await Directory.systemTemp.createTemp('novel-v6-');
    final file = File('${directory.path}/content.sqlite');
    addTearDown(() => directory.delete(recursive: true));

    // 先生成完整的当前 schema，再回退成 v0.6.37 的 v5 形态作为真实 fixture。
    final seed = NovelContentDatabase.forTest(NativeDatabase(file));
    await seed.select(seed.canvases).get();
    await seed.close();

    final raw = sqlite.sqlite3.open(file.path);
    try {
      raw.execute('ALTER TABLE canvas_nodes DROP COLUMN metadata');
      raw.execute('ALTER TABLE canvases DROP COLUMN settings');
      raw.execute('ALTER TABLE production_clips DROP COLUMN continuity_out');
      raw.execute('ALTER TABLE production_clips DROP COLUMN continuity_stale');
      raw.execute('ALTER TABLE production_clips DROP COLUMN clip_in_ms');
      raw.execute('ALTER TABLE production_clips DROP COLUMN clip_out_ms');
      raw.execute('DROP TABLE canvas_operation_journals');
      raw.execute(
        "INSERT INTO canvases (id, name, created_at, updated_at, deleted_at) "
        "VALUES ('canvas-legacy', 'Legacy', 1700000000, 1700000000, 0)",
      );
      raw.execute(
        "INSERT INTO canvas_nodes (id, canvas_id, title, created_at, updated_at, deleted_at) "
        "VALUES ('node-legacy', 'canvas-legacy', 'Legacy node', 1700000000, 1700000000, 0)",
      );
      raw.execute(
        "INSERT INTO production_clips "
        "(id, episode_id, kind, title, created_at, updated_at, deleted_at) "
        "VALUES ('clip-legacy', 'ep-legacy', 'video', 'Legacy clip', 1700000000, 1700000000, 0)",
      );
      raw.execute(
        "INSERT INTO chapter_nodes "
        "(id, type, parent_id, sibling_order, title, beat_id, outline, brief, content, "
        "word_count, stat, embedding_sync_status, created_at, updated_at, deleted_at) "
        "VALUES ('chapter-legacy', 'chapter', NULL, 0, 'Legacy chapter', NULL, '', '', '', "
        "0, 'draft', 'pending', 1700000000, 1700000000, 0)",
      );
      raw.execute('PRAGMA user_version = 5');
    } finally {
      raw.dispose();
    }

    final database = NovelContentDatabase.forTest(NativeDatabase(file));
    addTearDown(database.close);

    final version = await database.customSelect('PRAGMA user_version').getSingle();
    // v5 老库一路升到当前版本；v6 的列与 v7 的 arc_points 都要补齐。
    expect(version.read<int>('user_version'), NovelContentDatabase.currentSchemaVersion);

    // 新表存在且可写入读取。
    final journalTables = await database.customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name = 'canvas_operation_journals'",
    ).get();
    expect(journalTables, hasLength(1));
    await database.into(database.canvasOperationJournals).insert(
      CanvasOperationJournalsCompanion.insert(
        id: 'journal-1',
        canvasId: 'canvas-legacy',
        mutationId: 'mutation-1',
      ),
    );
    expect(await database.select(database.canvasOperationJournals).get(), hasLength(1));

    // 旧数据保留，新列以默认值/空值可经 DAO 与表读取。
    final canvas = await (database.select(
      database.canvases,
    )..where((t) => t.id.equals('canvas-legacy'))).getSingle();
    expect(canvas.name, 'Legacy');
    expect(canvas.settings, isNull);

    final node = await database.canvasDao.getNodeById('node-legacy');
    expect(node, isNotNull);
    expect(node!.title, 'Legacy node');
    expect(node.metadata, isNull);

    final clip = await StoryboardService(database).getShot('clip-legacy');
    expect(clip, isNotNull);
    expect(clip!.title, 'Legacy clip');
    expect(clip.continuityOut, isNull);
    expect(clip.continuityStale, isFalse);
    expect(clip.clipInMs, isNull);
    expect(clip.clipOutMs, isNull);

    // chapters VIEW 已重建且可查询旧章节。
    final view = await database.customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'view' AND name = 'chapters'",
    ).get();
    expect(view, hasLength(1));
    final chapterRows = await database.customSelect('SELECT id, title FROM chapters').get();
    expect(chapterRows.single.read<String>('id'), 'chapter-legacy');
    expect(chapterRows.single.read<String>('title'), 'Legacy chapter');
  });
}
