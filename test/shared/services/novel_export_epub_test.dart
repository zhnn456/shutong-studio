// 职责: 验证 EPUB 3 导出容器合法性（mimetype 首位且不压缩）、OPF/nav/章节文档
//        与正文转义，以及正文导出范围能落成书名命名的单个 .epub 文件。
// 关联文件:
//   lib/shared/services/novel_export.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/database/novel_content_database.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/content_status.dart';
import 'package:reveric/shared/models/novel.dart';
import 'package:reveric/shared/models/novel_type.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/novel_export.dart';

/// EPUB 分支只用到正文标题与未命名回退，其余标签保持最小可用。
const _labels = NovelExportLabels(
  sections: <NovelExportScope, String>{
    NovelExportScope.outlines: '大纲',
    NovelExportScope.chapter_outlines: '章节大纲',
    NovelExportScope.settings: '设定资料',
    NovelExportScope.materials: '创作素材',
    NovelExportScope.body: '正文',
  },
  settingSections: <NovelExportSettingSection, String>{},
  fields: <NovelExportField, String>{},
  storyOutline: '故事大纲',
  chapterOutline: '章节提纲',
  untitled: '未命名',
  untitledBeat: '未命名节奏点',
  fieldSeparator: '：',
);

const _epubOptions = NovelExportOptions(
  labels: _labels,
  scopes: <NovelExportScope>{NovelExportScope.body},
  format: NovelExportFormat.epub,
  chapterNumberFormat: NovelExportChapterNumberFormat.chinese,
  chapterTitleAlignment: NovelExportChapterTitleAlignment.center,
);

Novel _novel({
  String id = '550e8400-e29b-41d4-a716-446655440000',
  String title = '汴京诡卷',
  String authorName = '山岚',
}) {
  final now = DateTime.utc(2026, 3, 5, 8, 30);
  return Novel(
    id: id,
    title: title,
    authorName: authorName,
    description: '一桩发生在雨夜的密室失踪案。',
    status: contentStatusInProgress,
    type: novelTypeOriginal,
    contentKind: contentKindNovel,
    wordCount: 0,
    draft: false,
    category: '悬疑',
    tags: const ['推理'],
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

Chapter _volume({
  required String id,
  required int volumeNum,
  required String title,
  required int siblingOrder,
}) {
  final now = DateTime.utc(2026, 3, 5, 8, 30);
  return Chapter(
    id: id,
    type: nodeTypeVolume,
    siblingOrder: siblingOrder,
    title: title,
    volumeNum: volumeNum,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

Chapter _chapter({
  required String id,
  required String parentId,
  required int chapterNum,
  required String title,
  required String content,
  required int siblingOrder,
}) {
  final now = DateTime.utc(2026, 3, 5, 8, 30);
  return Chapter(
    id: id,
    type: nodeTypeChapter,
    parentId: parentId,
    siblingOrder: siblingOrder,
    title: title,
    content: content,
    chapterNum: chapterNum,
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

/// 从 zip 本地文件头读出压缩方法与通用标志位（偏移 8 / 6）。
({int method, int flags}) _localHeader(ByteData bytes) => (
  method: bytes.getUint16(8, Endian.little),
  flags: bytes.getUint16(6, Endian.little),
);

void main() {
  test('formatEpub 生成合法 EPUB3：mimetype 首位 store、OPF/nav/章节文档齐全', () async {
    final chapters = <Chapter>[
      _volume(id: 'v1', volumeNum: 1, title: '雨夜', siblingOrder: 0),
      _chapter(
        id: 'c1',
        parentId: 'v1',
        chapterNum: 1,
        title: '更漏',
        content: '雨声落在瓦上。<木门>在风里吱呀作响。\n\nA & B "谁？"\n',
        siblingOrder: 0,
      ),
      _chapter(
        id: 'c2',
        parentId: 'v1',
        chapterNum: 2,
        title: '残局',
        content: '棋盘上只剩三枚白子。',
        siblingOrder: 1,
      ),
      _volume(id: 'v2', volumeNum: 2, title: '残卷', siblingOrder: 1),
      _chapter(
        id: 'c3',
        parentId: 'v2',
        chapterNum: 3,
        title: '归途',
        content: '他沿着城墙走了半宿。',
        siblingOrder: 0,
      ),
    ];

    final bytes = NovelExportService.formatEpub(
      novel: _novel(),
      chapters: chapters,
      options: _epubOptions,
    );

    // 写盘再读回，确认字节流是完整可解析的单个文件。
    final tempDirectory = await Directory.systemTemp.createTemp(
      'reveric_epub_export_test_',
    );
    addTearDown(() async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });
    final epubFile = File(p.join(tempDirectory.path, '汴京诡卷.epub'));
    await epubFile.writeAsBytes(bytes, flush: true);
    final roundTrip = await epubFile.readAsBytes();

    final archive = ZipDecoder().decodeBytes(roundTrip);
    final entries = archive.files;

    // 1. mimetype 必须是第一个条目，且以 store（method 0）写入。
    expect(entries.first.name, 'mimetype');
    expect(entries.first.compression, CompressionType.none);
    expect(utf8.decode(entries.first.content), 'application/epub+zip');
    final header = _localHeader(ByteData.sublistView(roundTrip));
    expect(header.method, 0);
    // 通用标志位第 3 位为 0：没有数据描述符，头部长度/校验值先行写出。
    expect(header.flags & 0x08, 0);
    expect(latin1.decode(roundTrip), contains('application/epub+zip'));

    final names = entries.map((entry) => entry.name).toList();
    expect(
      names,
      containsAll(<String>[
        'META-INF/container.xml',
        'OEBPS/content.opf',
        'OEBPS/nav.xhtml',
        'OEBPS/style.css',
        'OEBPS/chapter-1.xhtml',
        'OEBPS/chapter-2.xhtml',
        'OEBPS/chapter-3.xhtml',
      ]),
    );

    // 2. container.xml 指向的 OPF 必须真实存在。
    final container = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'META-INF/container.xml')
          .content,
    );
    final fullPath = RegExp(r'full-path="([^"]+)"').firstMatch(container)!.group(1);
    expect(fullPath, 'OEBPS/content.opf');
    expect(names, contains(fullPath));

    // 3. OPF 元数据、manifest（含 nav）与 spine 章节数一致。
    final opf = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/content.opf').content,
    );
    expect(opf, contains('version="3.0"'));
    expect(opf, contains('xml:lang="zh"'));
    expect(opf, contains('<dc:title>汴京诡卷</dc:title>'));
    expect(opf, contains('<dc:creator>山岚</dc:creator>'));
    expect(opf, contains('<dc:language>zh</dc:language>'));
    expect(opf, contains('urn:uuid:550e8400-e29b-41d4-a716-446655440000'));
    expect(opf, contains('<meta property="dcterms:modified">2026-03-05T08:30:00Z'));
    expect(
      opf,
      contains(
        '<item id="nav" href="nav.xhtml" '
        'media-type="application/xhtml+xml" properties="nav"/>',
      ),
    );
    final spineIds = RegExp(r'<itemref idref="(chapter-\d+)"')
        .allMatches(opf)
        .map((match) => match.group(1))
        .toList();
    expect(spineIds, <String>['chapter-1', 'chapter-2', 'chapter-3']);
    for (final id in spineIds) {
      expect(names, contains('OEBPS/$id.xhtml'));
      expect(opf, contains('<item id="$id" href="$id.xhtml"'));
    }

    // 4. 章节文档：中文标题 + 分段 <p> + XML 转义。
    final firstChapter = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/chapter-1.xhtml')
          .content,
    );
    expect(firstChapter, contains('lang="zh"'));
    expect(firstChapter, contains('<title>第一章 更漏</title>'));
    expect(firstChapter, contains('<h1>第一章 更漏</h1>'));
    expect(firstChapter, contains('<p>雨声落在瓦上。&lt;木门&gt;在风里吱呀作响。</p>'));
    expect(firstChapter, contains('<p>A &amp; B "谁？"</p>'));
    expect(firstChapter, isNot(contains('<p>&lt;木门&gt;\n')));

    // 5. nav.xhtml：卷作分组标题，章指向自己的 xhtml。
    final nav = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/nav.xhtml').content,
    );
    expect(nav, contains('<nav epub:type="toc" id="toc">'));
    expect(nav, contains('<span class="volume">雨夜</span>'));
    expect(nav, contains('<span class="volume">残卷</span>'));
    expect(nav, contains('<a href="chapter-1.xhtml">第一章 更漏</a>'));
    expect(nav, contains('<a href="chapter-3.xhtml">第三章 归途</a>'));

    // 6. 样式文件存在且带上标题对齐。
    final style = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/style.css').content,
    );
    expect(style, contains('h1 { text-align: center;'));
  });

  test('正文导出选 EPUB 时落成书名命名的单个 .epub，非法字符沿用 TXT 清理', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'reveric_epub_export_dir_test_',
    );
    addTearDown(() async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });

    final database = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(database.close);
    final now = DateTime.utc(2026, 3, 5, 8, 30);
    Future<void> upsert(ChapterData data) => database.chapterDao.upsert(data);
    await upsert(
      ChapterData(
        id: 'volume_1',
        type: nodeTypeVolume,
        siblingOrder: 0,
        title: '雨夜',
        outline: '',
        synopsis: '',
        brief: '',
        content: '',
        wordCount: 0,
        stat: chapterStatDraft,
        embeddingSyncStatus: chapterEmbeddingSyncStatusPending,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      ),
    );
    await upsert(
      ChapterData(
        id: 'chapter_1',
        type: nodeTypeChapter,
        parentId: 'volume_1',
        siblingOrder: 0,
        title: '更漏',
        outline: '',
        synopsis: '',
        brief: '',
        content: '第一卷第一章正文。',
        wordCount: 9,
        stat: chapterStatDraft,
        embeddingSyncStatus: chapterEmbeddingSyncStatusPending,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      ),
    );
    await upsert(
      ChapterData(
        id: 'chapter_2',
        type: nodeTypeChapter,
        parentId: 'volume_1',
        siblingOrder: 1,
        title: '残局',
        outline: '',
        synopsis: '',
        brief: '',
        content: '第一卷第二章正文。',
        wordCount: 9,
        stat: chapterStatDraft,
        embeddingSyncStatus: chapterEmbeddingSyncStatusPending,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      ),
    );
    await upsert(
      ChapterData(
        id: 'volume_2',
        type: nodeTypeVolume,
        siblingOrder: 1,
        title: '残卷',
        outline: '',
        synopsis: '',
        brief: '',
        content: '',
        wordCount: 0,
        stat: chapterStatDraft,
        embeddingSyncStatus: chapterEmbeddingSyncStatusPending,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      ),
    );
    await upsert(
      ChapterData(
        // sibling_order 比卷大，保证 VIEW 排序里章节一定跟在所属卷之后。
        id: 'chapter_3',
        type: nodeTypeChapter,
        parentId: 'volume_2',
        siblingOrder: 2,
        title: '归途',
        outline: '',
        synopsis: '',
        brief: '',
        content: '第二卷唯一一章正文。',
        wordCount: 9,
        stat: chapterStatDraft,
        embeddingSyncStatus: chapterEmbeddingSyncStatusPending,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      ),
    );

    // 书名里的「/」是非法路径字符，导出文件名要与 TXT 用同一套清理规则。
    final novel = _novel(id: 'novel_epub', title: '汴京诡卷：雨夜/重逢');
    final service = NovelExportService(NovelContentService(database));
    final exportDirectory = await service.exportToDirectory(
      novel: novel,
      options: _epubOptions,
      outputDirectory: tempDirectory.path,
    );

    final written =
        (await exportDirectory
                .list(recursive: true)
                .where((entity) => entity is File)
                .cast<File>()
                .toList())
            .map((file) => p.basename(file.path))
            .toList();
    expect(written, <String>['汴京诡卷：雨夜_重逢.epub']);
    expect(written, isNot(contains('正文.txt')));

    final epub = File(p.join(exportDirectory.path, '汴京诡卷：雨夜_重逢.epub'));
    final bytes = await epub.readAsBytes();
    final entries = ZipDecoder().decodeBytes(bytes).files;
    expect(entries.first.name, 'mimetype');
    expect(entries.first.compression, CompressionType.none);
    expect(_localHeader(ByteData.sublistView(bytes)).method, 0);

    final opf = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/content.opf').content,
    );
    final spineIds = RegExp(r'<itemref idref="(chapter-\d+)"')
        .allMatches(opf)
        .map((match) => match.group(1))
        .toList();
    expect(spineIds, <String>['chapter-1', 'chapter-2', 'chapter-3']);
    expect(opf, contains('<dc:title>汴京诡卷：雨夜/重逢</dc:title>'));
    // 非 UUID 的作品 id 退化成 urn:reveric:，仍能保证重复导出稳定。
    expect(opf, contains('urn:reveric:novel_epub'));

    final nav = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/nav.xhtml').content,
    );
    expect(nav, contains('<a href="chapter-3.xhtml">第三章 归途</a>'));
    final third = utf8.decode(
      entries.singleWhere((entry) => entry.name == 'OEBPS/chapter-3.xhtml')
          .content,
    );
    expect(third, contains('<p>第二卷唯一一章正文。</p>'));
  });
}
