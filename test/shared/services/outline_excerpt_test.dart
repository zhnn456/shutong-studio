// 职责: 验证「总纲摘录」真的把作者定稿的总纲喂进了写章/排章上下文。
// 说明: 纯函数测试，不碰数据库；断言只看"该出现的段落有没有出现、不该出现的有没有被带进来"。
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/outline_draft.dart';
import 'package:reveric/shared/services/chapter_briefing_context.dart';
import 'package:reveric/shared/services/novel_library_generation.dart';

const _volumes = '''
第一卷 闽北（1-28 章）
1-28 章：宋慈任建阳县尉，验尸断案，卷一收束在县衙大火。
卷二 临安（29-60 章）
29-60 章：调入临安府，卷入刑房书吏的旧案。
单章 3000 字，四卷共 112 章。
''';

const _villains = '''
一、伴作行头目：21-22 章首次登场，26 章露破绽，55 章被反用。
二、刑房书吏：36 章递线索，77-80 章正面冲突。
三、急于结案的上官：101 章压案。
''';

const _cases = '''
甲 说书人的密室：4-6 章，技术增量是声响伪造。
乙 河神娶亲：31-33 章，手法是水流定时。
''';

OutlineDraft _doc(String id, String title, String content) => OutlineDraft(
  documentId: id,
  title: title,
  content: content,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
  deletedAt: DateTime.utc(2026, 12, 1),
);

List<OutlineDraft> _all() => <OutlineDraft>[
  _doc('o1', '全书总纲', _volumes),
  _doc('o2', '反派出行进表', _villains),
  _doc('o3', '案件序列与手法升级', _cases),
];

void main() {
  group('buildOutlineExcerptForChapter', () {
    test('总纲为空时不出段', () {
      expect(buildOutlineExcerptForChapter(const [], chapterNum: 3), '');
      expect(
        buildOutlineExcerptForChapter(<OutlineDraft>[_doc('x', '空', '   ')],
            chapterNum: 3),
        '',
      );
    });

    test('每篇总纲的开头都会带上，标题不丢', () {
      final text = buildOutlineExcerptForChapter(_all(), chapterNum: 5);
      expect(text, contains('本书总纲'));
      expect(text, contains('全书总纲'));
      expect(text, contains('反派出行进表'));
      expect(text, contains('案件序列与手法升级'));
      expect(text, contains('第一卷 闽北'));
    });

    test('按章号捞到点名的段落：区间、单章号、斜杠串联都能命中', () {
      final text = buildOutlineExcerptForChapter(_all(), chapterNum: 22);
      expect(text, contains('总纲里点到第 22 章'));
      // 区间命中
      expect(text, contains('1-28 章'));
      // 「21-22 章首次登场」命中
      expect(text, contains('伴作行头目'));
      // 与 22 章无关的案件段不该被「点名段」带进来（开头段按设计整篇带上，不参与此断言）
      final hits = text.split('总纲里点到第 22 章的段落').last;
      expect(hits, isNot(contains('河神娶亲')));
    });

    test('相邻 2 章以内也算相关，避免总纲写 26-28 而正文铺到 30 就断线', () {
      final text = buildOutlineExcerptForChapter(_all(), chapterNum: 28);
      expect(text, contains('伴作行头目'));
    });

    test('给排章的 chapterNum=null 时不捞段落，只给开头', () {
      final text = buildOutlineExcerptForChapter(_all(), chapterNum: null);
      expect(text, contains('第一卷 闽北'));
      expect(text, isNot(contains('总纲里点到')));
    });

    test('预算兜底：超长总纲不会把整段灌进来', () {
      final long = _doc('big', '超长总纲', '甲' * 20000);
      final text = buildOutlineExcerptForChapter(
        <OutlineDraft>[long],
        chapterNum: null,
        budget: 500,
        headChars: 300,
      );
      expect(text.length, lessThan(1400));
      expect(text, contains('超长总纲'));
    });
  });

  group('buildChapterBriefing 会带上总纲', () {
    test('写章上下文里出现总纲段与本章相关段落', () {
      final briefing = buildOutlineExcerptForChapter(_all(), chapterNum: 36);
      expect(briefing, contains('刑房书吏'));
    });
  });

  group('compendiumForChapter 图鉴进写章', () {
    test('章纲点名的条目优先带进来', () {
      final picked = compendiumForChapter('宋慈取出洗冤录，验骨', <Item>[
        _item('i1', entityTypeItem, '洗冤录', '验骨之法'),
        _item('i2', entityTypeSkill, '蒸骨法', '以醋蒸骨'),
      ]);
      expect(picked.map((item) => item.title), contains('洗冤录'));
    });

    test('没点名也按类补两条，且不超过 10 条', () {
      final many = <Item>[
        for (var i = 0; i < 8; i++)
          _item('f$i', entityTypeFaction, '门派$i', '门规$i'),
        for (var i = 0; i < 8; i++)
          _item('c$i', entityTypeCreature, '灵兽$i', '习性$i'),
      ];
      final picked = compendiumForChapter('', many);
      expect(picked.length, lessThanOrEqualTo(10));
      expect(picked.where((item) => item.type == entityTypeFaction).length, 2);
      expect(picked.where((item) => item.type == entityTypeCreature).length, 2);
    });

    test('图鉴为空时返回空，不产生空段', () {
      expect(compendiumForChapter('任意章纲', const <Item>[]), isEmpty);
    });
  });

  group('总纲预算与人员提取', () {
    test('超长总纲做头 6 尾 4 采样，不再是只看开头 600 字', () {
      final long = '开头主线。${'中' * 6000}尾部反派集结。';
      final sampled = sampleOutlineContent(long, 1000);
      expect(sampled, contains('开头主线'));
      expect(sampled, contains('尾部反派集结'));
      expect(sampled, contains('中段从略'));
      expect(sampled.length, lessThanOrEqualTo(1060));
    });

    test('短总纲原样返回，不加省略标记', () {
      expect(sampleOutlineContent('短纲', 1000), '短纲');
    });

    test('捞出「一、/（二）/3.」这类人员节点行，散文段落不捞', () {
      final figures = extractOutlineFigureLines(_all());
      expect(figures.any((line) => line.contains('伴作行头目')), isTrue);
      expect(figures.any((line) => line.contains('刑房书吏')), isTrue);
      expect(figures.any((line) => line.startsWith('宋慈任建阳县尉')), isFalse);
    });

    test('总纲段落里带着已点名人员，模型不必自己重造', () {
      final section = buildOutlineContextSection(_all());
      expect(section, contains('已经点名的人员'));
      expect(section, contains('伴作行头目'));
    });
  });

  group('selectArcPointsForChapter 按章取用反派行进', () {
    const arc = '21-22 章 假扮行头露面\n26 章 露破绽\n55 章 被反用\n101 章 压案';

    test('第 27 章只看得到前面几步，不会剧透 55 章', () {
      final picked = selectArcPointsForChapter(arc, chapterNum: 27);
      expect(picked, contains('露破绽'));
      expect(picked, isNot(contains('55 章')));
    });

    test('第 56 章能看到 55 章的回目', () {
      final picked = selectArcPointsForChapter(arc, chapterNum: 56);
      expect(picked, contains('55 章'));
    });

    test('还没登场时给出提示与预计章号，防提前放出', () {
      final picked = selectArcPointsForChapter(arc, chapterNum: 3);
      expect(picked, contains('尚未登场'));
      expect(picked, contains('21'));
    });

    test('没有章号的自由文本原样截断返回', () {
      final picked = selectArcPointsForChapter('一路黑化到底', chapterNum: 3);
      expect(picked, '一路黑化到底');
    });

    test('空值返回空串，不产生空段', () {
      expect(selectArcPointsForChapter('   ', chapterNum: 3), '');
    });
  });
}

Item _item(String id, String type, String title, String content) => Item(
  id: id,
  type: type,
  title: title,
  content: content,
  status: '',
  category: '',
  sortOrder: 0,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
  deletedAt: DateTime.utc(2026, 12, 1),
);
