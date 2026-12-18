// 职责: 验证资料库整批 AI 生成的纯解析层 — 角色/伏笔/素材 JSON 的中英文键容错、
//        枚举归一化、非法条目丢弃与顶层数组回退。
// 关联文件:
//   lib/shared/services/novel_library_generation.dart
//   test/shared/services/chapter_outline_fill_test.dart（同类解析测试）
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/outline_draft.dart';
import 'package:reveric/shared/services/novel_library_generation.dart';

void main() {
  OutlineDraft outlineDraft({String title = '', String content = ''}) {
    final now = DateTime(2026);
    return OutlineDraft(
      documentId: title.isEmpty ? 'doc' : title,
      title: title,
      content: content,
      createdAt: now,
      updatedAt: now,
      deletedAt: now,
    );
  }

  group('parseCharacterRosterResponse', () {
    test('英文键完整解析', () {
      const raw =
          '{"characters":[{"name":"沈砚","role":"protagonist","gender":"male",'
          '"identity":"汴京推官","motivation":"查清旧案","behaviorTags":["摸袖口"],"aliases":"小沈"}]}';
      final drafts = parseCharacterRosterResponse(raw);
      expect(drafts, hasLength(1));
      final draft = drafts.first;
      expect(draft.name, '沈砚');
      expect(draft.role, 'protagonist');
      expect(draft.gender, 'male');
      expect(draft.identity, '汴京推官');
      expect(draft.behaviorTags, <String>['摸袖口']);
      expect(draft.aliases, isNotEmpty);
    });

    test('中文键名同样可用', () {
      const raw = '{"characters":[{"姓名":"阿桃","定位":"antagonist","性别":"female","性格":"嘴硬"}]}';
      final draft = parseCharacterRosterResponse(raw).single;
      expect(draft.name, '阿桃');
      expect(draft.role, 'antagonist');
      expect(draft.gender, 'female');
      expect(draft.personality, '嘴硬');
    });

    test('非法 role/gender 归一化到兜底值', () {
      const raw = '{"characters":[{"name":"路人甲","role":"男二","gender":"robot"}]}';
      final draft = parseCharacterRosterResponse(raw).single;
      expect(draft.role, 'supporting');
      expect(draft.gender, 'unknown');
    });

    test('空姓名的条目被丢弃', () {
      const raw = '{"characters":[{"name":"  "},{"name":"有效"}]}';
      final drafts = parseCharacterRosterResponse(raw);
      expect(drafts, hasLength(1));
      expect(drafts.single.name, '有效');
    });

    test('顶层就是数组时直接回退解析', () {
      const raw = '[{"name":"赵九","role":"minor"}]';
      expect(parseCharacterRosterResponse(raw).single.name, '赵九');
    });

    test('behaviorTags 为顿号分隔字符串时拆成列表', () {
      const raw = '{"characters":[{"name":"钱八","behaviorTags":"捻纸角、说话慢、怕黑"}]}';
      expect(parseCharacterRosterResponse(raw).single.behaviorTags,
          <String>['捻纸角', '说话慢', '怕黑']);
    });

    test('空文本或不可解析返回空列表而不是抛错', () {
      expect(parseCharacterRosterResponse(''), isEmpty);
      expect(parseCharacterRosterResponse('抱歉，我无法完成。'), isEmpty);
    });
  });

  group('parseForeshadowingPlanResponse', () {
    test('英文键与位置引用解析', () {
      const raw =
          '{"foreshadowings":[{"title":"半枚铜印","setup":"当铺赎票夹带","payoff":"第 9 章比对印钮",'
          '"status":"planted","setupChapter":"第 2 章","payoffChapter":"第 9 章"}]}';
      final draft = parseForeshadowingPlanResponse(raw).single;
      expect(draft.title, '半枚铜印');
      expect(draft.status, 'planted');
      expect(draft.setupChapterRef, '第 2 章');
      expect(draft.payoffChapterRef, '第 9 章');
    });

    test('status 缺失或非法兜底为 pending', () {
      const raw = '{"foreshadowings":[{"title":"A"},{"title":"B","status":"埋了"}]}';
      final drafts = parseForeshadowingPlanResponse(raw);
      expect(drafts, hasLength(2));
      expect(drafts[0].status, 'pending');
      expect(drafts[1].status, 'pending');
    });

    test('中文键名解析且空标题丢弃', () {
      const raw = '{"foreshadowings":[{"标题":"旧刀","埋设":"墙角","回收":"决战","status":"pending"},{"title":""}]}';
      final drafts = parseForeshadowingPlanResponse(raw);
      expect(drafts, hasLength(1));
      expect(drafts.single.setup, '墙角');
      expect(drafts.single.payoff, '决战');
    });
  });

  group('parseMaterialCardsResponse', () {
    test('完整卡片解析', () {
      const raw = '{"materials":[{"title":"夜市梆子声","category":"风物","content":"亥时梆响三声……"}]}';
      final draft = parseMaterialCardsResponse(raw).single;
      expect(draft.title, '夜市梆子声');
      expect(draft.category, '风物');
      expect(draft.content, contains('亥时'));
    });

    test('缺 title 或 content 的卡片被丢弃', () {
      const raw =
          '{"materials":[{"title":"缺正文"},{"content":"缺标题","category":"器物"},'
          '{"标题":"够用","正文":"有标题也有正文。"}]}';
      final drafts = parseMaterialCardsResponse(raw);
      expect(drafts, hasLength(1));
      expect(drafts.single.title, '够用');
    });
  });

  group('buildOutlineContextSection', () {
    test('没有总纲正文时返回空串，不占上下文', () {
      expect(buildOutlineContextSection(const <OutlineDraft>[]), isEmpty);
      expect(
        buildOutlineContextSection(<OutlineDraft>[
          outlineDraft(title: '空总纲', content: '   '),
        ]),
        isEmpty,
      );
    });

    test('有总纲正文时带标题与正文，并声明必须一致', () {
      final section = buildOutlineContextSection(<OutlineDraft>[
        outlineDraft(
          title: '反派出行进表',
          content: '第 21 章作梗，第 55 章合法胜利一，第 109 章原身之死定案。',
        ),
      ]);
      expect(section, contains('## 总纲'));
      expect(section, contains('反派出行进表'));
      expect(section, contains('第 21 章作梗'));
      expect(section, contains('不得另立一套'));
    });

    test('超预算的总纲被裁剪，且只取前 maxOutlines 篇', () {
      final section = buildOutlineContextSection(
        <OutlineDraft>[
          for (var index = 0; index < 8; index++)
            outlineDraft(
              title: '总纲$index',
              content: '章' * 2000,
            ),
        ],
        budget: 100,
        maxOutlines: 3,
      );
      expect(section, contains('总纲0'));
      expect(section, contains('总纲2'));
      expect(section, isNot(contains('总纲3')));
      expect(section.length, lessThan(1000));
    });

    test('未命名总纲有兜底标题', () {
      final section = buildOutlineContextSection(<OutlineDraft>[
        outlineDraft(title: '  ', content: '四卷一百一十二章。'),
      ]);
      expect(section, contains('未命名总纲'));
    });
  });

  group('describeGenerationError', () {
    test('类型化异常取 message', () {
      const error = AiLibraryGenerationException('模型没有给出可用的角色，请重试');
      expect(describeGenerationError(error), contains('角色'));
    });

    test('其它异常字符串化', () {
      expect(describeGenerationError(StateError('boom')), contains('boom'));
    });
  });
}
