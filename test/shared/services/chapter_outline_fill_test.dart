// 职责: 验证章纲批量补齐的纯解析层 — 模型返回的容错解析、文本规整与失败原因描述。
// 关联文件:
//   lib/shared/services/chapter_outline_fill.dart
//   test/shared/services/novel_library_generation_test.dart（同类解析测试）
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/services/chapter_outline_fill.dart';

DateTime _day(int offset) => DateTime(2026, 1, 1).add(Duration(days: offset));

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
      final raw =
          '{"outline":"本章目的：埋下钩子\\n出场人物：沈砚\\n冲突与阻力：证人翻供"}';
      final outline = parseChapterOutlineResponse(raw);
      expect(outline, contains('本章目的：埋下钩子'));
      expect(outline, contains('冲突与阻力：证人翻供'));
    });

    test('接受中文键名 章纲', () {
      const raw = '{"章纲":"本章目的：开场亮相\\n章末钩子：门外有人敲门"}';
      final outline = parseChapterOutlineResponse(raw);
      expect(outline, contains('章末钩子：门外有人敲门'));
    });

    test('章纲值为对象时按「键：值」逐行拼接', () {
      const raw =
          '{"章纲":{"本章目的":"推进调查","出场人物":"沈砚、阿桃","章末钩子":"信使失踪"}}';
      final outline = parseChapterOutlineResponse(raw);
      expect(outline, contains('本章目的：推进调查'));
      expect(outline, contains('出场人物：沈砚、阿桃'));
      expect(outline, contains('章末钩子：信使失踪'));
    });

    test('代码围栏包裹的纯文本章纲回退可用', () {
      const raw = '''```
本章目的：确认死者身份
出场人物：沈砚
冲突与阻力：仵作不肯开棺
关键转折：棺内是空位
章末钩子：石碑上的名字被凿掉
信息不对称：读者已知凶手，沈砚未知
```''';
      final outline = parseChapterOutlineResponse(raw);
      expect(outline.startsWith('本章目的'), isTrue);
      expect(outline, isNot(contains('```')));
    });

    test('无围栏纯文本命中两项以上章纲项名即接受', () {
      const raw = '本章目的：拿到账册\n章末钩子：页码对不上';
      expect(parseChapterOutlineResponse(raw), contains('拿到账册'));
    });

    test('长纯文本即使没命中项名也接受', () {
      final raw = '沈砚连夜查阅旧档，发现失踪名录与漕运账册存在出入。' * 3;
      expect(parseChapterOutlineResponse(raw), isNotEmpty);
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

  group('describeOutlineError', () {
    test('FormatException 取 message', () {
      expect(
        describeOutlineError(const FormatException('模型未返回内容')),
        '模型未返回内容',
      );
    });

    test('TimeoutException 翻译为请求超时', () {
      expect(
        describeOutlineError(TimeoutException('')),
        contains('超时'),
      );
    });

    test('其它异常原样字符串化', () {
      expect(describeOutlineError(StateError('row missing')), contains('row missing'));
    });
  });
}
