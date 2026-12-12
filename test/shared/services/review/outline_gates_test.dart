// 职责: 验证大纲质量门的 14 条规则与上游 shuohao-skills 的 gateReport 口径一致。
// 关联文件:
//   lib/shared/services/review/outline_gates.dart
//   lib/shared/services/review/outline_gate_loader.dart
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/review/outline_gate_loader.dart';
import 'package:reveric/shared/services/review/outline_gates.dart';
import 'package:reveric/shared/services/screenplay_service.dart';

OutlineGateResult gateOf(List<OutlineGateResult> gates, String id) =>
    gates.firstWhere((gate) => gate.id == id);

void main() {
  group('大纲质量门', () {
    test('固定 14 门，id 与上游一致', () {
      final gates = evaluateOutlineGates(const OutlineGateInput());
      expect(gates, hasLength(14));
      expect(
        gates.map((gate) => gate.id).toList(),
        [
          'lead-cap',
          'support-cap',
          'functional-cap',
          'scene-cap',
          'prop-cap',
          'once-scene',
          'beat-gap',
          'ep1-hook',
          'major-early',
          'ep-fields',
          'crowd-plan',
          'risk-flag',
          'refs',
          'no-dialogue',
        ],
      );
    });

    test('角色分档上限：主角组 1–5 人，超员即失败', () {
      final gates = evaluateOutlineGates(
        OutlineGateInput(
          characters: [
            for (var i = 0; i < 6; i++)
              OutlineGateCharacter(
                id: 'C$i',
                name: '角色$i',
                tier: OutlineCharacterTier.lead,
              ),
          ],
        ),
      );
      final lead = gateOf(gates, 'lead-cap');
      expect(lead.label, '主角组 1–5 人');
      expect(lead.failed, isTrue);
      expect(lead.detail, '6 位');

      final empty = gateOf(
        evaluateOutlineGates(const OutlineGateInput()),
        'lead-cap',
      );
      expect(empty.failed, isTrue, reason: '一个主角都没有的剧不成立');
    });

    test('主场景上限随集数走：clamp(4 + ⌈集数/10⌉, 5, 15)', () {
      expect(OutlineGateThresholds.primarySceneCap(null), 8);
      expect(OutlineGateThresholds.primarySceneCap(6), 5);
      expect(OutlineGateThresholds.primarySceneCap(60), 10);
      expect(OutlineGateThresholds.primarySceneCap(110), 15);

      final gates = evaluateOutlineGates(
        OutlineGateInput(
          episodes: 6,
          scenes: [
            for (var i = 0; i < 6; i++)
              OutlineGateScene(id: 'S$i', name: '地点$i', locationId: 'L$i'),
          ],
        ),
      );
      final sceneCap = gateOf(gates, 'scene-cap');
      expect(sceneCap.label, '主场景 ≤ 5');
      expect(sceneCap.failed, isTrue);
      expect(sceneCap.detail, '6 个');
    });

    test('叙事道具：未建表时跳过并说明，不判失败', () {
      final skipped = gateOf(
        evaluateOutlineGates(const OutlineGateInput()),
        'prop-cap',
      );
      expect(skipped.status, OutlineGateStatus.skipped);
      expect(skipped.detail, contains('未建叙事道具表'));

      final over = gateOf(
        evaluateOutlineGates(
          OutlineGateInput(
            props: [
              for (var i = 0; i < 9; i++)
                OutlineGateProp(id: 'P$i', name: '道具$i'),
            ],
          ),
        ),
        'prop-cap',
      );
      expect(over.failed, isTrue);
      expect(over.detail, '9 件');
    });

    test('一次性场景：只出现在一集且无规避方案时报事实', () {
      final gates = evaluateOutlineGates(
        OutlineGateInput(
          episodes: 4,
          episodeList: const [OutlineGateEpisode(number: 1)],
          scenes: const [
            OutlineGateScene(
              id: 'S1',
              name: '渡口',
              locationId: 'L1',
              episodeNumbers: [1],
            ),
          ],
        ),
      );
      final once = gateOf(gates, 'once-scene');
      expect(once.status, OutlineGateStatus.skipped);
      expect(once.detail, contains('渡口'));
    });

    test('爽点间隔：开头真空、断档、结尾真空都能定位', () {
      OutlineGateResult gap(List<OutlineGateBeat> beats, int episodes) =>
          gateOf(
            evaluateOutlineGates(
              OutlineGateInput(
                episodes: episodes,
                beats: beats,
                episodeList: [
                  for (var i = 1; i <= episodes; i++)
                    OutlineGateEpisode(number: i),
                ],
              ),
            ),
            'beat-gap',
          );

      final head = gap(const [OutlineGateBeat(id: 'B1', episode: 5)], 10);
      expect(head.failed, isTrue);
      expect(head.detail, '开头 4 集真空');

      final middle = gap(const [
        OutlineGateBeat(id: 'B1', episode: 1),
        OutlineGateBeat(id: 'B2', episode: 6),
      ], 6);
      expect(middle.detail, '第 1–6 集之间断档');

      final tail = gap(const [OutlineGateBeat(id: 'B1', episode: 1)], 6);
      expect(tail.detail, '结尾 5 集真空');

      final healthy = gap(const [
        OutlineGateBeat(id: 'B1', episode: 1),
        OutlineGateBeat(id: 'B2', episode: 4),
      ], 6);
      expect(healthy.status, OutlineGateStatus.pass);
    });

    test('钩子与三栏：字段未建时跳过，建了没写就判失败', () {
      final skipped = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [OutlineGateEpisode(number: 1, synopsis: '开局')],
        ),
      );
      expect(
        gateOf(skipped, 'ep1-hook').status,
        OutlineGateStatus.skipped,
        reason: '钩子字段未建',
      );
      expect(
        gateOf(skipped, 'ep-fields').status,
        OutlineGateStatus.skipped,
      );

      final emptyHook = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [
            OutlineGateEpisode(number: 1, hook: '', suspense: ''),
          ],
        ),
      );
      expect(gateOf(emptyHook, 'ep1-hook').failed, isTrue);
      expect(gateOf(emptyHook, 'ep-fields').failed, isTrue);
      expect(gateOf(emptyHook, 'ep-fields').detail, '缺栏：第 1 集');
    });

    test('大爆点：没有权重跳过，只在最后一集出现则失败', () {
      final noWeight = evaluateOutlineGates(
        OutlineGateInput(
          episodes: 6,
          beats: const [OutlineGateBeat(id: 'B1', episode: 1)],
        ),
      );
      expect(
        gateOf(noWeight, 'major-early').status,
        OutlineGateStatus.skipped,
      );

      final late = evaluateOutlineGates(
        OutlineGateInput(
          episodes: 6,
          beats: const [
            OutlineGateBeat(id: 'B1', episode: 6, weight: 'major'),
          ],
        ),
      );
      expect(gateOf(late, 'major-early').failed, isTrue);
      expect(gateOf(late, 'major-early').detail, '最早在第 6 集');
    });

    test('三人同框：方案字段未建时只报事实', () {
      final skipped = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [
            OutlineGateEpisode(number: 3, characterIds: ['C1', 'C2', 'C3']),
          ],
        ),
      );
      final crowd = gateOf(skipped, 'crowd-plan');
      expect(crowd.status, OutlineGateStatus.skipped);
      expect(crowd.detail, contains('第 3 集'));

      final failed = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [
            OutlineGateEpisode(
              number: 3,
              characterIds: ['C1', 'C2', 'C3'],
              crowdPlan: '',
            ),
          ],
        ),
      );
      expect(gateOf(failed, 'crowd-plan').failed, isTrue);
    });

    test('风险预警：人物接触与雨戏扫到就要登记', () {
      final gates = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [
            OutlineGateEpisode(number: 1, scanText: '雨夜渡口，两人相拥。'),
          ],
        ),
      );
      final risk = gateOf(gates, 'risk-flag');
      expect(risk.failed, isTrue);
      expect(risk.detail, contains('第 1 集缺「雨戏」'));
      expect(risk.detail, contains('第 1 集缺「肢体接触」'));

      final registered = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [
            OutlineGateEpisode(
              number: 1,
              scanText: '雨夜渡口，两人相拥。',
              warnings: ['雨戏', '肢体接触'],
            ),
          ],
        ),
      );
      expect(gateOf(registered, 'risk-flag').status, OutlineGateStatus.pass);
    });

    test('引用完整：悬空场次、失业角色、越界爽点都能定位', () {
      final gates = evaluateOutlineGates(
        OutlineGateInput(
          episodes: 2,
          characters: const [
            OutlineGateCharacter(
              id: 'C1',
              name: '沈知微',
              tier: OutlineCharacterTier.lead,
            ),
            OutlineGateCharacter(
              id: 'C2',
              name: '阿禾',
              tier: OutlineCharacterTier.support,
            ),
          ],
          scenes: const [OutlineGateScene(id: 'S1', name: '渡口')],
          beats: const [OutlineGateBeat(id: 'B1', episode: 9)],
          episodeList: const [
            OutlineGateEpisode(
              number: 1,
              sceneIds: ['S1', 'S9'],
              characterIds: ['C1'],
            ),
            OutlineGateEpisode(number: 2, characterIds: ['C1']),
          ],
        ),
      );
      final refs = gateOf(gates, 'refs');
      expect(refs.failed, isTrue);
      expect(refs.detail, contains('第 1 集引用了不存在的场景 S9'));
      expect(refs.detail, contains('角色 C2 从未在任何一集出现'));
      expect(refs.detail, contains('爽点 B1 落在不存在的第 9 集'));
    });

    test('梗概出现引号对白即越界', () {
      final gates = evaluateOutlineGates(
        OutlineGateInput(
          episodeList: const [
            OutlineGateEpisode(number: 2, scanText: '她说「不劳烦」。'),
          ],
        ),
      );
      final quote = gateOf(gates, 'no-dialogue');
      expect(quote.failed, isTrue);
      expect(quote.detail, '第 2 集出现引号');
    });
  });

  group('大纲质量门装载', () {
    late NovelContentDatabase database;

    setUp(() async {
      database = NovelContentDatabase.forTest(NativeDatabase.memory());
    });

    tearDown(() async {
      await database.close();
    });

    test('空剧本也能跑完 14 门，未建字段的门不报红', () async {
      await ScreenplayService(database).createInitialStructure();
      final root = await database.screenplayDao.getRoot();
      final input = await OutlineGateSource(database).load(root!.id);
      final gates = evaluateOutlineGates(input);

      expect(gates, hasLength(14));
      expect(gateOf(gates, 'prop-cap').status, OutlineGateStatus.skipped);
      expect(gateOf(gates, 'major-early').status, OutlineGateStatus.skipped);
      expect(
        gateOf(gates, 'lead-cap').failed,
        isTrue,
        reason: '还没有出场角色，主角组为空应报红',
      );
    });
  });
}
