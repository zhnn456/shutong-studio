// 职责: 验证剧本质量门的 10 条规则与上游 shuohao-skills 的 script gateReport 口径一致。
// 关联文件:
//   lib/shared/services/review/script_gates.dart
//   lib/shared/services/review/script_gate_loader.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/review/outline_gates.dart'
    show OutlineGateResult, OutlineGateStatus;
import 'package:reveric/shared/services/review/script_gates.dart';

OutlineGateResult gateOf(List<OutlineGateResult> gates, String id) =>
    gates.firstWhere((gate) => gate.id == id);

ScriptGateScene scene({
  int episode = 1,
  int number = 1,
  String? locationId = 'L1',
  List<String> actions = const ['推开木门。'],
  List<ScriptGateLine> lines = const [],
  List<String> cast = const ['C1'],
}) =>
    ScriptGateScene(
      id: 'S$number',
      episodeNumber: episode,
      sceneNumber: number,
      locationId: locationId,
      actionTexts: actions,
      lines: lines,
      castIds: cast,
    );

void main() {
  test('固定 10 门，id 与上游一致', () {
    final gates = evaluateScriptGates(const ScriptGateInput());
    expect(gates, hasLength(10));
    expect(
      gates.map((gate) => gate.id).toList(),
      [
        'duration',
        'line-length',
        'speaker',
        'hook-cliff',
        'hook-open',
        'has-action',
        'action-prose',
        'beats-claimed',
        'refs-characters',
        'refs-scenes',
      ],
    );
  });

  test('时长：台词按字数除语速，动作按拍乘每拍秒数', () {
    final scenes = [
      scene(
        actions: const ['推门。', '落座。'],
        lines: [
          ScriptGateLine(text: '一二三四五六七八九十' * 4 + '一二三四五', speakerId: 'C1'),
        ],
      ),
    ];
    // 45 个非空白字符 / 4.5 = 10 秒，2 拍 * 2.5 = 5 秒
    expect(estimateEpisodeSeconds(scenes), 15);

    final gates = evaluateScriptGates(
      ScriptGateInput(
        episodes: const [ScriptGateEpisode(number: 1, targetSeconds: 180)],
        scenes: scenes,
        knownCharacterIds: const {'C1'},
      ),
    );
    final duration = gateOf(gates, 'duration');
    expect(duration.failed, isTrue);
    expect(duration.label, '每集时长在目标 ±15% 内');
    expect(duration.detail, '第 1 集 15 秒 / 目标 180 秒（-92%）');
  });

  test('时长：没有目标时跳过而不是判红', () {
    final gates = evaluateScriptGates(
      const ScriptGateInput(
        episodes: [ScriptGateEpisode(number: 1)],
        scenes: [
          ScriptGateScene(id: 'S1', episodeNumber: 1, sceneNumber: 1),
        ],
      ),
    );
    expect(gateOf(gates, 'duration').status, OutlineGateStatus.skipped);
  });

  test('单句台词上限：超 35 字即失败并给出位置', () {
    final gates = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(
            lines: [
              ScriptGateLine(text: '你不' * 20, speakerId: 'C1'),
            ],
          ),
        ],
        knownCharacterIds: const {'C1'},
      ),
    );
    final gate = gateOf(gates, 'line-length');
    expect(gate.failed, isTrue);
    expect(gate.detail, contains('第 1 集第 1 场'));
    expect(gate.detail, contains('40 字'));
  });

  test('说话人：没挂角色行要报，画外音放行，不在本场也要报', () {
    final missing = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(lines: const [ScriptGateLine(text: '来了。')]),
        ],
      ),
    );
    expect(gateOf(missing, 'speaker').failed, isTrue);
    expect(gateOf(missing, 'speaker').detail, contains('没有挂角色行'));

    final voiceOver = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(
            lines: const [
              ScriptGateLine(text: '任务开始。', speakerId: 'VO', isVoiceOver: true),
            ],
          ),
        ],
      ),
    );
    expect(gateOf(voiceOver, 'speaker').status, OutlineGateStatus.pass);

    final offCast = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(lines: const [ScriptGateLine(text: '来了。', speakerId: 'C9')]),
        ],
      ),
    );
    expect(gateOf(offCast, 'speaker').detail, contains('说话人 C9 不在本场人物里'));
  });

  test('钩子与悬念：缺一个就失败', () {
    final gates = evaluateScriptGates(
      const ScriptGateInput(
        episodes: [
          ScriptGateEpisode(number: 1, hook: '皮箱砸地', cliff: ''),
          ScriptGateEpisode(number: 2, hook: '警笛', cliff: '她没上车'),
        ],
      ),
    );
    final gate = gateOf(gates, 'hook-cliff');
    expect(gate.failed, isTrue);
    expect(gate.detail, '缺：第 1 集');
  });

  test('冷开场：钩子未认领或超出前 3 拍都失败', () {
    final unclaimed = evaluateScriptGates(
      const ScriptGateInput(
        episodes: [
          ScriptGateEpisode(number: 1, hook: '皮箱砸地', cliff: '她没上车'),
        ],
      ),
    );
    expect(gateOf(unclaimed, 'hook-open').detail, '第 1 集钩子尚未认领位置');

    final late = evaluateScriptGates(
      const ScriptGateInput(
        episodes: [
          ScriptGateEpisode(
            number: 1,
            hook: '皮箱砸地',
            cliff: '她没上车',
            hookBeatScene: 1,
            hookBeatBeat: 5,
          ),
        ],
      ),
    );
    expect(gateOf(late, 'hook-open').detail, contains('超出前 3 拍'));

    final ok = evaluateScriptGates(
      const ScriptGateInput(
        episodes: [
          ScriptGateEpisode(
            number: 1,
            hook: '皮箱砸地',
            cliff: '她没上车',
            hookBeatScene: 1,
            hookBeatBeat: 2,
          ),
        ],
      ),
    );
    expect(gateOf(ok, 'hook-open').status, OutlineGateStatus.pass);
  });

  test('每场至少一个动作节拍', () {
    final gates = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(number: 1, actions: const []),
          scene(number: 2, actions: const ['她转身。']),
        ],
      ),
    );
    final gate = gateOf(gates, 'has-action');
    expect(gate.failed, isTrue);
    expect(gate.detail, '缺：第 1 集第 1 场');
  });

  test('动作里出现引号台词即失败', () {
    final gates = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(actions: const ['他低声说“快走”。']),
        ],
      ),
    );
    final gate = gateOf(gates, 'action-prose');
    expect(gate.failed, isTrue);
    expect(gate.detail, contains('第 1 集第 1 场'));
  });

  test('爽点逐集认领', () {
    final gates = evaluateScriptGates(
      const ScriptGateInput(
        episodes: [
          ScriptGateEpisode(number: 1, beatIds: ['B1']),
          ScriptGateEpisode(number: 2),
        ],
      ),
    );
    final gate = gateOf(gates, 'beats-claimed');
    expect(gate.failed, isTrue);
    expect(gate.detail, '没有认领爽点：第 2 集');
  });

  test('角色对账与地点对账', () {
    final unknown = evaluateScriptGates(
      ScriptGateInput(
        scenes: [
          scene(lines: const [ScriptGateLine(text: '来了。', speakerId: 'C9')]),
        ],
        knownCharacterIds: const {'C1'},
      ),
    );
    expect(gateOf(unknown, 'refs-characters').failed, isTrue);
    expect(gateOf(unknown, 'refs-characters').detail, contains('C9'));

    final noLocationField = evaluateScriptGates(
      ScriptGateInput(
        scenes: [scene(locationId: null)],
        knownLocationIds: null,
      ),
    );
    expect(
      gateOf(noLocationField, 'refs-scenes').status,
      OutlineGateStatus.skipped,
    );

    final missingLocation = evaluateScriptGates(
      ScriptGateInput(
        scenes: [scene(locationId: null)],
        knownLocationIds: const {'L1'},
      ),
    );
    expect(gateOf(missingLocation, 'refs-scenes').failed, isTrue);
    expect(gateOf(missingLocation, 'refs-scenes').detail, '第 1 集第 1 场没有地点');
  });

  test('秒数格式化给界面用', () {
    expect(formatSeconds(167), '2:47');
    expect(formatSeconds(0), '0:00');
    expect(episodeDeviationPercent(167, 180), -7);
  });
}