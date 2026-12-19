// 职责: 验证章纲批量补齐的纯解析层 — 模型返回的容错解析、文本规整与失败原因描述。
// 关联文件:
//   lib/shared/services/chapter_outline_fill.dart
//   test/shared/services/novel_library_generation_test.dart（同类解析测试）
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/services/chapter_outline_fill.dart';

DateTime _day(int offset) => DateTime(2026, 1, 1).add(Duration(days: offset));

/// 一份达标的正文章纲：六项齐全、不空白字数超过 150。
const String _readyOutline =
    '本章目的：让沈砚查清建阳书坊街那具无名尸的来历，并第一次触到漕运账册的缺口。\n'
    '出场人物：沈砚在书坊街验尸，情绪压着不发作；阿桃在旁递工具，心里害怕；仵作老陈知道死者身份却不肯说。\n'
    '冲突与阻力：书坊掌柜称死者是过路客商，户籍却说查无此人；仵作以开棺不合规矩为由推脱。\n'
    '关键转折：沈砚在死者袖中摸到半张漕运码头的提货单，日期比报案时间早两天。\n'
    '章末钩子：当夜书坊街起火，唯一见过死者的伙计失踪。\n'
    '信息不对称：读者已看到伙计被黑衣人带走，沈砚只当是失火逃散；阿桃知道伙计怕火，却没敢说。';

/// 一份达标的番外简版章纲：三项齐全、60 字起。
const String _readyExtraOutline =
    '本章目的：交代仵作老陈年轻时在闽北为谁验过一具无名尸，以及他为什么从此不再接火工。\n'
    '冲突：旧主的人找上门，要他把当年那张验尸单交出去；沈砚同时在查同一桩事。\n'
    '钩子：老陈烧掉的验尸单，落款与沈砚手里那张提货单上的名字一模一样。';

Chapter _chapter({
  required String id,
  String? title,
  String outline = '',
  String? parentId,
  int? chapterNum,
}) => Chapter(
  id: id,
  type: nodeTypeChapter,
  siblingOrder: 1,
  parentId: parentId,
  title: title,
  outline: outline,
  content: '',
  chapterNum: chapterNum,
  createdAt: _day(0),
  updatedAt: _day(0),
  deletedAt: _day(0),
);

void main() {
  group('parseChapterOutlineResponse', () {
    test('接受 JSON 对象的 outline 键', () {
      final raw = jsonEncode({'outline': _readyOutline});
      final outline = parseChapterOutlineResponse(raw);
      expect(outline, contains('本章目的：让沈砚查清'));
      expect(outline, contains('章末钩子：当夜书坊街起火'));
    });

    test('接受中文键名 章纲', () {
      final raw = jsonEncode({'章纲': _readyOutline});
      final outline = parseChapterOutlineResponse(raw);
      expect(outline, contains('信息不对称：'));
    });

    test('章纲值为对象时按「键：值」逐行拼接', () {
      final raw = jsonEncode({
        '章纲': {
          '本章目的': '让沈砚查清建阳书坊街那具无名尸的来历，并第一次触到漕运账册的缺口。',
          '出场人物': '沈砚在书坊街验尸，情绪压着不发作；阿桃在旁递工具，心里害怕。',
          '冲突与阻力': '书坊掌柜称死者是过路客商，户籍却说查无此人；仵作以开棺不合规矩为由推脱。',
          '关键转折': '沈砚在死者袖中摸到半张漕运码头的提货单，日期比报案时间早两天。',
          '章末钩子': '当夜书坊街起火，唯一见过死者的伙计失踪，尸首也没了。',
          '信息不对称': '读者已看到伙计被黑衣人带走，沈砚只当是失火逃散；阿桃知道实情却没敢说。',
        },
      });
      final outline = parseChapterOutlineResponse(raw);
      expect(outline, contains('本章目的：让沈砚查清'));
      expect(outline, contains('信息不对称：读者已看到'));
    });

    test('代码围栏包裹的纯文本章纲回退可用', () {
      final raw = '```\n$_readyOutline\n```';
      final outline = parseChapterOutlineResponse(raw);
      expect(outline.startsWith('本章目的'), isTrue);
      expect(outline, isNot(contains('```')));
    });

    test('无围栏纯文本达标即接受', () {
      expect(parseChapterOutlineResponse(_readyOutline), contains('关键转折'));
    });

    test('项名齐但字数不够的纯文本被拒（半成品不写库）', () {
      const raw = '本章目的：拿到账册\n章末钩子：页码对不上';
      expect(
        () => parseChapterOutlineResponse(raw),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('未达标'),
          ),
        ),
      );
    });

    test('够长但项名不齐的纯文本被拒', () {
      final raw = '沈砚连夜查阅旧档，发现失踪名录与漕运账册存在出入。' * 6;
      expect(() => parseChapterOutlineResponse(raw), throwsFormatException);
    });

    test('番外三项简版达标即可', () {
      final outline = parseChapterOutlineResponse(
        _readyExtraOutline,
        isExtra: true,
      );
      expect(outline, contains('钩子：'));
    });

    test('番外按三项口径判：只命中一项仍被拒', () {
      const raw = '本章目的：交代老陈的旧事。沈砚在书坊街把这桩旧案翻了出来，老陈听了沉默很久。';
      expect(
        () => parseChapterOutlineResponse(raw, isExtra: true),
        throwsFormatException,
      );
    });

    test('空返回抛 FormatException', () {
      expect(() => parseChapterOutlineResponse('   '), throwsFormatException);
    });

    test('短且无法解析的返回抛 FormatException', () {
      expect(
        () => parseChapterOutlineResponse('好的。'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('无法解析'),
          ),
        ),
      );
    });
  });

  group('normalizeOutlineText', () {
    test('去掉首尾空行与行尾空白', () {
      const raw = '\n\n本章目的：开场   \n出场人物：沈砚\t\n\n';
      expect(normalizeOutlineText(raw), '本章目的：开场\n出场人物：沈砚');
    });

    test('剥掉代码围栏语言标注', () {
      const raw = '```markdown\n章末钩子：钟声停了\n```';
      expect(normalizeOutlineText(raw), '章末钩子：钟声停了');
    });
  });

  group('buildChapterOutlinePrompt', () {
    test('带出章节 id、所属卷与全书序号', () {
      final volume = Chapter(
        id: 'v1',
        type: nodeTypeVolume,
        siblingOrder: 1,
        title: '第一卷',
        volumeNum: 1,
        outline: '',
        content: '',
        createdAt: _day(0),
        updatedAt: _day(0),
        deletedAt: _day(0),
      );
      final target = _chapter(
        id: 'c3',
        title: '第三节',
        parentId: 'v1',
        chapterNum: 3,
      );
      final prompt = buildChapterOutlinePrompt(
        chapter: target,
        chapters: [volume, target],
        briefing: '简报内容',
      );
      expect(prompt, contains('章节 id：c3'));
      expect(prompt, contains('所属分卷：第 1 卷 · 第一卷'));
      expect(prompt, contains('全书序号：第 3 章'));
      expect(prompt, contains('简报内容'));
    });
  });

  group('selectOutlineTargets', () {
    test('跳过卷、跳过章纲已达标章', () {
      final volume = Chapter(
        id: 'v1',
        type: nodeTypeVolume,
        siblingOrder: 1,
        outline: '',
        createdAt: _day(0),
        updatedAt: _day(0),
        deletedAt: _day(0),
      );
      final empty = _chapter(id: 'c1');
      final ready = _chapter(id: 'c2', outline: _readyOutline);
      final targets = selectOutlineTargets(chapters: [volume, empty, ready]);
      expect(targets.map((c) => c.id), ['c1']);
    });

    test('限定 chapterIds 时只补本次新建的章', () {
      final fresh = _chapter(id: 'new1');
      final legacy = _chapter(id: 'old1');
      final targets = selectOutlineTargets(
        chapters: [fresh, legacy],
        chapterIds: {'new1'},
      );
      // 拆章后自动写纲只能覆盖新建章：遗留的缺纲章必须留给手动批量补。
      expect(targets.map((c) => c.id), ['new1']);
    });

    test('chapterIds 为空集时不选任何章', () {
      expect(
        selectOutlineTargets(
          chapters: [_chapter(id: 'c1')],
          chapterIds: const <String>{},
        ),
        isEmpty,
      );
    });
  });

  group('describeOutlineError', () {
    test('FormatException 取 message', () {
      expect(describeOutlineError(const FormatException('模型未返回内容')), '模型未返回内容');
    });

    test('TimeoutException 翻译为请求超时', () {
      expect(describeOutlineError(TimeoutException('')), contains('超时'));
    });

    test('其它异常原样字符串化', () {
      expect(
        describeOutlineError(StateError('row missing')),
        contains('row missing'),
      );
    });
  });
}
