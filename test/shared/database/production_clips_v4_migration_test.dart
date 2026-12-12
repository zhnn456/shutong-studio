// 职责: 验证内容库 v3 → v4 迁移会给老镜头表补上分镜标注的六个空列。
//
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/review/storyboard_gate_loader.dart

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  test('v3 的老库升级后，镜头表多出分镜标注的六个可空列', () async {
    final directory = await Directory.systemTemp.createTemp('clip-v4-');
    final file = File('${directory.path}/content.sqlite');
    addTearDown(() => directory.delete(recursive: true));

    // 手工造一个 v3 的镜头表：只有 v3 时代存在的列。
    final raw = sqlite.sqlite3.open(file.path);
    raw.execute('''
      CREATE TABLE production_clips (
        id TEXT NOT NULL PRIMARY KEY,
        episode_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        scene_id TEXT,
        sort_order INTEGER,
        title TEXT NOT NULL DEFAULT '',
        prompt TEXT NOT NULL DEFAULT '',
        provider_id TEXT,
        model_id TEXT,
        reference_mode TEXT NOT NULL DEFAULT 'reference',
        duration_ms INTEGER,
        ratio TEXT NOT NULL DEFAULT '9:16',
        resolution TEXT NOT NULL DEFAULT '720p',
        adopted_asset_id TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        deleted_at INTEGER NOT NULL
      )
    ''');
    raw.execute('PRAGMA user_version = 3');
    raw.dispose();

    final database = NovelContentDatabase.forTest(NativeDatabase(file));
    addTearDown(database.close);

    final columns = await database
        .customSelect('PRAGMA table_info(production_clips)')
        .get();
    final names = columns.map((row) => row.read<String>('name')).toList();
    expect(
      names,
      containsAll([
        'shot_size',
        'camera_move',
        'on_screen_characters',
        'beat_from',
        'beat_to',
        'crowd_note',
      ]),
    );
    // 迁移只补空列，不猜数据。
    final rows = await database.customSelect('SELECT count(*) AS n FROM production_clips').get();
    expect(rows.single.read<int>('n'), 0);
  });
}