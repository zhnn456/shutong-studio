// 职责: 验证章纲唯一口径（空/太短/不齐/达标）与「需要成形」判定，闸门与批量都靠它。
// 关联文件:
//   lib/shared/services/chapter_outline_quality.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/chapter.dart';
import 'package:reveric/shared/services/chapter_outline_quality.dart';

Chapter _chapter(
  String outline, {
  String type = nodeTypeChapter,
  String id = 'c1',
}) {
  return Chapter(
    id: id,
    type: type,
    siblingOrder: 0,
    outline: outline,
    createdAt: notDeletedSentinel,
    updatedAt: notDeletedSentinel,
    deletedAt: notDeletedSentinel,
  );
}

/// 六项齐全、字数达标的章纲。
const String _readyOutline = '''
本章目的：让宋慈确认夜审不是巧合，而是有人借印设局。
出场人物：宋慈、衙役老张开、狱卒、暗中递话的小吏。
冲突与阻力：狱中规矩不允许翻案卷，老张怕丢差事不敢作证。
关键转折：宋慈从卷宗墨色新旧差看出第一份供词是后补的。
章末钩子：牢门外递进来一枚与案卷印鉴同款的旧印。
信息不对称：读者知道递印之人身在衙内，宋慈只当是外人帮手。
''';

void main() {
  group('chapterOutlineCharCount', () {
    test('空字符串与纯空白都是 0', () {
      expect(chapterOutlineCharCount(''), 0);
      expect(chapterOutlineCharCount('  \n\t\r  '), 0);
    });

    test('中文按字计数，换行不算', () {
      expect(chapterOutlineCharCount('被扣夜审'), 4);
      expect(chapterOutlineCharCount('被扣\n夜审'), 4);
    });
  });

  group('chapterOutlineSectionHits', () {
    test('六项全中的章纲命中 6', () {
      expect(chapterOutlineSectionHits(_readyOutline), 6);
    });

    test('一句话摘要一项都不命中', () {
      expect(chapterOutlineSectionHits('宋慈在升平书坊街被扣下夜审。'), 0);
    });

    test('番外只认三项口径', () {
      const text = '本章目的：让读者看清配角动机。冲突：与主角立场相反。钩子：留下一句反问。';
      expect(chapterOutlineSectionHits(text, isExtra: true), 3);
    });
  });

  group('chapterOutlineStateOf', () {
    test('没写是 empty', () {
      expect(chapterOutlineStateOf(_chapter('')), ChapterOutlineState.empty);
      expect(
        chapterOutlineStateOf(_chapter('   \n ')),
        ChapterOutlineState.empty,
      );
    });

    test('不足 80 字的一句话是 tooShort', () {
      expect(
        chapterOutlineStateOf(_chapter('宋慈在升平书坊街被扣下夜审，印案由此展开。')),
        ChapterOutlineState.tooShort,
      );
    });

    test('够长但六项不齐是 incomplete', () {
      final long = '宋慈在升平书坊街被扣下夜审。' * 12;
      expect(chapterOutlineCharCount(long) >= chapterOutlineMinChars, isTrue);
      expect(
        chapterOutlineStateOf(_chapter(long)),
        ChapterOutlineState.incomplete,
      );
    });

    test('字数与六项都过才是 ready', () {
      expect(
        chapterOutlineCharCount(_readyOutline) >= chapterOutlineReadyChars,
        isTrue,
      );
      expect(
        chapterOutlineStateOf(_chapter(_readyOutline)),
        ChapterOutlineState.ready,
      );
    });

    test('六项齐全但不足 150 字仍然是 incomplete', () {
      const short =
          '本章目的：设局让宋慈自己走进牢房。出场人物：宋慈、老张、狱卒。'
          '冲突与阻力：狱规不许翻旧卷，老张怕丢差事。关键转折：他看出墨色新旧不一。'
          '章末钩子：牢门外递进一枚旧印。信息不对称：读者知道递印的人在衙内。';
      expect(chapterOutlineCharCount(short) >= chapterOutlineMinChars, isTrue);
      expect(chapterOutlineCharCount(short) < chapterOutlineReadyChars, isTrue);
      expect(chapterOutlineSectionHits(short), 6);
      expect(
        chapterOutlineStateOf(_chapter(short)),
        ChapterOutlineState.incomplete,
      );
    });

    test('番外按简版口径：60 字三项即可', () {
      const extra =
          '本章目的：交代老张当年为何沉默，让读者明白他不是贪生怕死。'
          '冲突：衙门里没人敢为死囚作证，他自己也被人拿住了把柄。'
          '钩子：他在卷宗背面留下一个姓氏，等宋慈自己找上来。';
      expect(
        chapterOutlineCharCount(extra) >= chapterOutlineExtraReadyChars,
        isTrue,
      );
      expect(
        chapterOutlineStateOf(_chapter(extra, type: nodeTypeExtra)),
        ChapterOutlineState.ready,
      );
    });
  });

  group('outlineTextIsReady（还没入库的文本先判一次）', () {
    test('字数与六项都过的文本算 ready', () {
      expect(outlineTextIsReady(_readyOutline), isTrue);
    });

    test('六项齐但不足 150 字不算 ready', () {
      const short =
          '本章目的：设局让宋慈自己走进牢房。出场人物：宋慈、老张、狱卒。'
          '冲突与阻力：狱规不许翻旧卷，老张怕丢差事。关键转折：他看出墨色新旧不一。'
          '章末钩子：牢门外递进一枚旧印。信息不对称：读者知道递印的人在衙内。';
      expect(outlineTextIsReady(short), isFalse);
    });

    test('够长但项不齐不算 ready', () {
      expect(outlineTextIsReady('宋慈在升平书坊街被扣下夜审。' * 12), isFalse);
    });

    test('番外按三项 60 字口径判', () {
      const extra =
          '本章目的：交代老张当年为何沉默，让读者明白他不是贪生怕死。'
          '冲突：衙门里没人敢为死囚作证，他自己也被人拿住了把柄。'
          '钩子：他在卷宗背面留下一个姓氏，等宋慈自己找上来。';
      expect(outlineTextIsReady(extra, isExtra: true), isTrue);
      expect(outlineTextIsReady(extra), isFalse);
    });

    test('空文本不算 ready', () {
      expect(outlineTextIsReady(''), isFalse);
      expect(outlineTextIsReady('  \n '), isFalse);
    });
  });

  group('isOutlineReady / needsOutlineFormation', () {
    test('成形的章不需要再补', () {
      final c = _chapter(_readyOutline);
      expect(isOutlineReady(c), isTrue);
      expect(needsOutlineFormation(c), isFalse);
    });

    test('一句话章纲需要成形', () {
      final c = _chapter('宋慈在升平书坊街被扣下夜审。');
      expect(isOutlineReady(c), isFalse);
      expect(needsOutlineFormation(c), isTrue);
    });

    test('卷节点不参与章纲成形', () {
      final volume = _chapter('', type: nodeTypeVolume);
      expect(needsOutlineFormation(volume), isFalse);
    });
  });

  test('常量口径与提示词一致：下限 80 / 达标 150 / 上限 260', () {
    expect(chapterOutlineMinChars, 80);
    expect(chapterOutlineReadyChars, 150);
    expect(chapterOutlineMaxChars, 260);
    expect(chapterOutlineSectionNames, hasLength(6));
  });
}
