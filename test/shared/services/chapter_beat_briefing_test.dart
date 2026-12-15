import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/chapter_briefing_context.dart';

void main() {
  group('beatContextSection', () {
    test('带标题与内容时给出节拍名、位置与该段目标', () {
      final section = beatContextSection(
        beatTitle: '第三幕·孤臣灭国',
        beatChapterCount: 3,
        indexInBeat: 2,
        beatContent: '主角失去最后一座城，转向南方借兵。',
      );

      expect(section, isNotNull);
      expect(section, contains('## 本章所属大纲节拍'));
      expect(section, contains('节拍：第三幕·孤臣灭国'));
      expect(section, contains('这一段共 3 章，本章是第 2 章'));
      expect(section, contains('主角失去最后一座城'));
    });

    test('单章节拍不写「共 N 章」', () {
      final section = beatContextSection(
        beatTitle: '开场',
        beatChapterCount: 1,
        indexInBeat: 1,
      );

      expect(section, isNotNull);
      expect(section, isNot(contains('这一段共')));
      expect(section, contains('节拍：开场'));
    });

    test('标题与内容都空时返回 null，避免塞一段空壳给模型', () {
      expect(
        beatContextSection(
          beatTitle: '  ',
          beatChapterCount: 2,
          indexInBeat: 1,
          beatContent: '   ',
        ),
        isNull,
      );
    });

    test('只有内容没有标题也保留该段，标题位置标未命名', () {
      final section = beatContextSection(
        beatTitle: '',
        beatChapterCount: 2,
        indexInBeat: 2,
        beatContent: '这一段收掉伏笔。',
      );

      expect(section, contains('（未命名）'));
      expect(section, contains('这一段收掉伏笔。'));
    });
  });
}
