import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/review/outline_gates.dart';
import 'package:reveric/shared/services/review/storyboard_gates.dart';

StoryboardGateShot _shot({
  String id = 'c1',
  int episode = 1,
  double? seconds = 3,
  String prompt = '中景，茶馆内，热茶升烟',
  bool hasScene = true,
  int? order = 1,
}) => StoryboardGateShot(
  id: id,
  episodeNumber: episode,
  seconds: seconds,
  prompt: prompt,
  hasScene: hasScene,
  sortOrder: order,
);

StoryboardGateResult _find(List<OutlineGateResult> gates, String id) =>
    gates.firstWhere((gate) => gate.id == id);

typedef StoryboardGateResult = OutlineGateResult;

void main() {
  test('没有任何视频分镜时，可判门全部跳过', () {
    final gates = evaluateStoryboardGates(
      const StoryboardGateInput(episodes: []),
    );
    expect(gates, hasLength(18));
    expect(gates.where((gate) => gate.failed), isEmpty);
    expect(_find(gates, 'cut-length').skipped, isTrue);
  });

  test('分镜秒数超出 2–5 秒直接失败', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            shots: [_shot(seconds: 8), _shot(id: 'c2', seconds: 1)],
          ),
        ],
      ),
    );
    final gate = _find(gates, 'cut-length');
    expect(gate.failed, isTrue);
    expect(gate.detail, contains('8 秒'));
    expect(gate.detail, contains('1 秒'));
  });

  test('没填时长的镜头算失败', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(number: 1, shots: [_shot(seconds: null)]),
        ],
      ),
    );
    expect(_find(gates, 'cut-length').detail, contains('未填时长'));
  });

  test('每集总时长按 ±15% 对齐剧本目标', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            targetSeconds: 180,
            shots: [
              for (var i = 0; i < 10; i++)
                _shot(id: 'c$i', seconds: 3, order: i + 1),
            ],
          ),
        ],
      ),
    );
    final gate = _find(gates, 'ep-duration');
    expect(gate.failed, isTrue);
    expect(gate.detail, contains('欠 123'));
  });

  test('时长落在容差内、顺序连号时，可判门全过', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            targetSeconds: 180,
            shots: [
              for (var i = 0; i < 60; i++)
                _shot(id: 'c$i', seconds: 3, order: i + 1),
            ],
          ),
        ],
      ),
    );
    expect(_find(gates, 'ep-duration').status, OutlineGateStatus.pass);
    expect(_find(gates, 'cut-length').status, OutlineGateStatus.pass);
    expect(_find(gates, 'segment-id').status, OutlineGateStatus.pass);
    expect(_find(gates, 'shot-refs').status, OutlineGateStatus.pass);
    expect(_find(gates, 'frame-prompt').status, OutlineGateStatus.pass);
  });

  test('镜头顺序断号即失败', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            shots: [_shot(order: 1), _shot(id: 'c2', order: 3)],
          ),
        ],
      ),
    );
    final gate = _find(gates, 'segment-id');
    expect(gate.failed, isTrue);
    expect(gate.detail, contains('第 2 镜'));
  });

  test('提示词为空或没挂场次都要点名', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 2,
            shots: [
              _shot(id: 'a', prompt: '  '),
              _shot(id: 'b', hasScene: false, order: 2),
            ],
          ),
        ],
      ),
    );
    expect(_find(gates, 'frame-prompt').failed, isTrue);
    expect(_find(gates, 'frame-prompt').detail, contains('a'));
    expect(_find(gates, 'shot-refs').failed, isTrue);
    expect(_find(gates, 'shot-refs').detail, contains('b'));
  });

  test('提示词缺景别或缺运镜都要点名', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            shots: [
              _shot(id: 'a', prompt: '茶馆内，热茶升烟'),
              _shot(id: 'b', prompt: '中景，茶馆内，镜头推近茶碗', order: 2),
            ],
          ),
        ],
      ),
    );
    expect(_find(gates, 'size-phrase').failed, isTrue);
    expect(_find(gates, 'size-phrase').detail, contains('a'));
    expect(_find(gates, 'camera-phrase').failed, isTrue);
    expect(_find(gates, 'camera-phrase').detail, contains('a'));
    expect(_find(gates, 'camera-phrase').detail, isNot(contains('b')));
  });

  test('景别与运镜都写全时这两门通过', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            shots: [_shot(prompt: '中景，茶馆内，镜头缓慢推近茶碗')],
          ),
        ],
      ),
    );
    expect(_find(gates, 'size-phrase').status, OutlineGateStatus.pass);
    expect(_find(gates, 'camera-phrase').status, OutlineGateStatus.pass);
  });

  test('提示词写了时间码、镜头编号或协议符号即失败', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            shots: [
              _shot(id: 'a', prompt: '中景，0:03 茶碗轻晃，镜头固定'),
              _shot(id: 'b', prompt: '中景，[Shot 1] 茶碗轻晃，镜头固定', order: 2),
              _shot(id: 'c', prompt: '中景，<d>茶凉了</d>，镜头固定', order: 3),
            ],
          ),
        ],
      ),
    );
    final gate = _find(gates, 'seedance-shot');
    expect(gate.failed, isTrue);
    expect(gate.detail, contains('时间码'));
    expect(gate.detail, contains('镜头编号'));
    expect(gate.detail, contains('协议符号'));
  });

  test('填了景别却没写进提示词，点名说清是哪个词', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(
            number: 1,
            shots: [
              StoryboardGateShot(
                id: 'c1',
                episodeNumber: 1,
                seconds: 3,
                prompt: '茶馆内，镜头固定，热茶升烟',
                hasScene: true,
                sortOrder: 1,
                size: 'close',
                camera: 'static',
              ),
            ],
          ),
        ],
      ),
    );
    final size = _find(gates, 'size-phrase');
    expect(size.failed, isTrue);
    expect(size.detail, contains('特写'));
    expect(_find(gates, 'camera-phrase').status, OutlineGateStatus.pass);
  });

  test('同框超限且没有拆解说明即失败，写了说明就通过', () {
    StoryboardGateInput input(String note) => StoryboardGateInput(
      episodes: [
        StoryboardGateEpisode(
          number: 1,
          shots: [
            StoryboardGateShot(
              id: 'c1',
              episodeNumber: 1,
              seconds: 3,
              prompt: '中景，镜头固定',
              hasScene: true,
              sortOrder: 1,
              onScreenCount: 5,
              hasOnScreenData: true,
              crowdNote: note,
            ),
          ],
        ),
      ],
    );

    final bad = _find(evaluateStoryboardGates(input('')), 'crowd');
    expect(bad.failed, isTrue);
    expect(bad.detail, contains('同框 5 人'));

    final ok = _find(evaluateStoryboardGates(input('分两组反打')), 'crowd');
    expect(ok.status, OutlineGateStatus.pass);
  });

  test('节拍认领：连续通过，断档与重复都要点名', () {
    StoryboardGateShot claim(String id, int from, int to, int order) =>
        StoryboardGateShot(
          id: id,
          episodeNumber: 1,
          seconds: 3,
          prompt: '中景，镜头固定',
          hasScene: true,
          sortOrder: order,
          beatFrom: from,
          beatTo: to,
        );

    StoryboardGateInput input(List<StoryboardGateShot> shots) =>
        StoryboardGateInput(
          episodes: [
            StoryboardGateEpisode(number: 1, beatCount: 4, shots: shots),
          ],
        );

    final ok = _find(
      evaluateStoryboardGates(
        input([claim('a', 1, 2, 1), claim('b', 3, 4, 2)]),
      ),
      'coverage',
    );
    expect(ok.status, OutlineGateStatus.pass);

    final gap = _find(
      evaluateStoryboardGates(
        input([claim('a', 1, 1, 1), claim('b', 3, 4, 2)]),
      ),
      'coverage',
    );
    expect(gap.failed, isTrue);
    expect(gap.detail, contains('第 2 拍没人认领'));

    final dup = _find(
      evaluateStoryboardGates(
        input([claim('a', 1, 2, 1), claim('b', 2, 4, 2)]),
      ),
      'coverage',
    );
    expect(dup.failed, isTrue);
    expect(dup.detail, contains('重复认领'));
  });
  test('依赖上游结构的门保持跳过，不伪造通过', () {
    final gates = evaluateStoryboardGates(
      StoryboardGateInput(
        episodes: [
          StoryboardGateEpisode(number: 1, shots: [_shot()]),
        ],
      ),
    );
    for (final id in ['h3-structure', 'shot-recipe', 'coverage', 'crowd']) {
      final gate = _find(gates, id);
      expect(gate.status, OutlineGateStatus.skipped, reason: id);
      expect(gate.detail, isNotEmpty);
    }
  });
}