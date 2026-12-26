import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/review/continuity_gates.dart';
import 'package:reveric/shared/services/review/outline_gates.dart';

void main() {
  test('flags voice length drift and missing cast', () {
    final results = evaluateContinuityGates(
      const ContinuityGateInput(
        episodeNumbers: [1, 2, 3, 4],
        characterNames: {'c1': '林默', 'c2': '反派'},
        scenes: [
          ContinuitySceneInfo(
            episodeNumber: 1,
            sceneNumber: 1,
            castIds: {'c1'},
            speakerIds: {'c1', 'c2'},
            actionText: '',
            synopsis: '',
          ),
          ContinuitySceneInfo(
            episodeNumber: 2,
            sceneNumber: 1,
            castIds: {'c1'},
            speakerIds: {'c1'},
            actionText: '',
            synopsis: '',
          ),
          ContinuitySceneInfo(
            episodeNumber: 3,
            sceneNumber: 1,
            castIds: {'c1'},
            speakerIds: {'c1'},
            actionText: '',
            synopsis: '',
          ),
          ContinuitySceneInfo(
            episodeNumber: 4,
            sceneNumber: 1,
            castIds: {'c1'},
            speakerIds: {'c1'},
            actionText: '',
            synopsis: '',
          ),
        ],
        dialogues: [
          ContinuityDialogueSample(
            episodeNumber: 1,
            sceneNumber: 1,
            characterId: 'c1',
            characterName: '林默',
            text: '拿来。',
          ),
          ContinuityDialogueSample(
            episodeNumber: 2,
            sceneNumber: 1,
            characterId: 'c1',
            characterName: '林默',
            text: '走吧。',
          ),
          ContinuityDialogueSample(
            episodeNumber: 3,
            sceneNumber: 1,
            characterId: 'c1',
            characterName: '林默',
            text: '闭嘴。',
          ),
          ContinuityDialogueSample(
            episodeNumber: 4,
            sceneNumber: 1,
            characterId: 'c1',
            characterName: '林默',
            text: '我其实一直都忍着你，从三年前进公司第一天开始我就在记这笔账，今天当着所有人的面我要全部算清。',
          ),
        ],
      ),
    );

    final voice = results.firstWhere((r) => r.id == 'continuity_voice_drift');
    final cast = results.firstWhere(
      (r) => r.id == 'continuity_cast_consistency',
    );
    final gap = results.firstWhere((r) => r.id == 'continuity_lead_gap');

    expect(voice.status, OutlineGateStatus.fail);
    expect(cast.status, OutlineGateStatus.fail);
    expect(gap.status, OutlineGateStatus.pass);
  });
}
