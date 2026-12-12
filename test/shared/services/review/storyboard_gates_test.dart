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
    expect(_find(gates, 'refs').status, OutlineGateStatus.pass);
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
    expect(_find(gates, 'refs').failed, isTrue);
    expect(_find(gates, 'refs').detail, contains('b'));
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