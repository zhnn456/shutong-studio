// 职责: 跨集连续性与人物口吻自动巡检门 —— 基于结构化场次、对白与出场名单做纯函数检查。
// 关联文件:
//   lib/shared/services/review/outline_gates.dart
//   lib/shared/services/review/script_gates.dart
//   lib/desktop/features/screenplay/review_dialog.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md

import 'dart:math' as math;

import '../../database/novel_content_database.dart';
import '../../models/screenplay_element.dart';
import 'outline_gates.dart';

class ContinuityDialogueSample {
  const ContinuityDialogueSample({
    required this.episodeNumber,
    required this.sceneNumber,
    required this.characterId,
    required this.characterName,
    required this.text,
  });

  final int episodeNumber;
  final int sceneNumber;
  final String characterId;
  final String characterName;
  final String text;
}

class ContinuitySceneInfo {
  const ContinuitySceneInfo({
    required this.episodeNumber,
    required this.sceneNumber,
    required this.castIds,
    required this.speakerIds,
    required this.actionText,
    required this.synopsis,
  });

  final int episodeNumber;
  final int sceneNumber;
  final Set<String> castIds;
  final Set<String> speakerIds;
  final String actionText;
  final String synopsis;
}

class ContinuityGateInput {
  const ContinuityGateInput({
    required this.episodeNumbers,
    required this.scenes,
    required this.dialogues,
    required this.characterNames,
  });

  final List<int> episodeNumbers;
  final List<ContinuitySceneInfo> scenes;
  final List<ContinuityDialogueSample> dialogues;
  final Map<String, String> characterNames;
}

List<OutlineGateResult> evaluateContinuityGates(ContinuityGateInput input) {
  return [
    _checkVoiceDrift(input),
    _checkCastConsistency(input),
    _checkLeadPresenceGap(input),
  ];
}

OutlineGateResult _checkVoiceDrift(ContinuityGateInput input) {
  const id = 'continuity_voice_drift';
  const label = '人物台词口吻稳定性';
  if (input.dialogues.isEmpty) {
    return const OutlineGateResult(
      id: id,
      label: label,
      status: OutlineGateStatus.skipped,
      detail: '暂无对白样本，跳过口吻检查',
    );
  }

  final byChar = <String, List<ContinuityDialogueSample>>{};
  for (final sample in input.dialogues) {
    byChar.putIfAbsent(sample.characterId, () => []).add(sample);
  }

  final anomalies = <String>[];
  for (final entry in byChar.entries) {
    final samples = entry.value;
    if (samples.length < 4) {
      continue;
    }
    final lengths = samples
        .map((s) => s.text.replaceAll(RegExp(r'\s+'), '').length)
        .where((len) => len > 0)
        .toList();
    if (lengths.length < 4) {
      continue;
    }
    final avg = lengths.reduce((a, b) => a + b) / lengths.length;
    if (avg < 4) {
      continue;
    }
    for (final sample in samples) {
      final len = sample.text.replaceAll(RegExp(r'\s+'), '').length;
      if (len >= math.max(28, (avg * 2.6).round())) {
        anomalies.add(
          '${sample.characterName}(E${sample.episodeNumber}S${sample.sceneNumber}: $len字 vs 均值${avg.toStringAsFixed(0)}字)',
        );
        break;
      }
    }
  }

  if (anomalies.isEmpty) {
    return const OutlineGateResult(
      id: id,
      label: label,
      status: OutlineGateStatus.pass,
    );
  }
  return OutlineGateResult(
    id: id,
    label: label,
    status: OutlineGateStatus.fail,
    detail: '以下角色单句台词长度显著偏离个人基准：${anomalies.take(4).join('；')}',
  );
}

OutlineGateResult _checkCastConsistency(ContinuityGateInput input) {
  const id = 'continuity_cast_consistency';
  const label = '出场名单与动作/对白一致';
  if (input.scenes.isEmpty) {
    return const OutlineGateResult(
      id: id,
      label: label,
      status: OutlineGateStatus.skipped,
      detail: '暂无场次，跳过出场一致性检查',
    );
  }

  final mismatches = <String>[];
  for (final scene in input.scenes) {
    for (final speakerId in scene.speakerIds) {
      if (!scene.castIds.contains(speakerId)) {
        final name = input.characterNames[speakerId] ?? speakerId;
        mismatches.add('E${scene.episodeNumber}S${scene.sceneNumber} 缺出场登记:$name');
      }
    }
  }

  if (mismatches.isEmpty) {
    return const OutlineGateResult(
      id: id,
      label: label,
      status: OutlineGateStatus.pass,
    );
  }
  return OutlineGateResult(
    id: id,
    label: label,
    status: OutlineGateStatus.fail,
    detail: mismatches.take(5).join('；'),
  );
}

OutlineGateResult _checkLeadPresenceGap(ContinuityGateInput input) {
  const id = 'continuity_lead_gap';
  const label = '主要角色连续断档巡检';
  final sortedEpisodes = [...input.episodeNumbers]..sort();
  if (sortedEpisodes.length < 4) {
    return const OutlineGateResult(
      id: id,
      label: label,
      status: OutlineGateStatus.skipped,
      detail: '不足 4 集，跳过跨集断档巡检',
    );
  }

  final charEpisodes = <String, Set<int>>{};
  for (final scene in input.scenes) {
    for (final charId in {...scene.castIds, ...scene.speakerIds}) {
      charEpisodes.putIfAbsent(charId, () => <int>{}).add(scene.episodeNumber);
    }
  }

  final gaps = <String>[];
  for (final entry in charEpisodes.entries) {
    // 至少在 3 集以上出场视为主要角色。
    if (entry.value.length < 3) {
      continue;
    }
    var consecutiveMissing = 0;
    var maxMissing = 0;
    for (final ep in sortedEpisodes) {
      if (entry.value.contains(ep)) {
        consecutiveMissing = 0;
      } else {
        consecutiveMissing += 1;
        if (consecutiveMissing > maxMissing) {
          maxMissing = consecutiveMissing;
        }
      }
    }
    if (maxMissing >= 3) {
      final name = input.characterNames[entry.key] ?? entry.key;
      gaps.add('$name 连续缺席 $maxMissing 集');
    }
  }

  if (gaps.isEmpty) {
    return const OutlineGateResult(
      id: id,
      label: label,
      status: OutlineGateStatus.pass,
    );
  }
  return OutlineGateResult(
    id: id,
    label: label,
    status: OutlineGateStatus.fail,
    detail: gaps.take(4).join('；'),
  );
}

class ContinuityGateSource {
  const ContinuityGateSource(this.database);

  final NovelContentDatabase database;

  Future<ContinuityGateInput> load(String screenplayId) async {
    final dao = database.screenplayDao;
    final seasons = await dao.getSeasons(screenplayId);
    final chars = await database.characterProfileDao.getAll();
    final charNames = {for (final c in chars) c.id: c.name};

    final episodeNumbers = <int>[];
    final scenes = <ContinuitySceneInfo>[];
    final dialogues = <ContinuityDialogueSample>[];

    for (final season in seasons) {
      final episodes = await dao.getEpisodes(season.id);
      for (final episode in episodes) {
        episodeNumbers.add(episode.episodeNumber);
        final sceneRows = await dao.getSceneRows(episode.id);
        final elements = await dao.getDocumentElements(episode.id);
        final elementsByScene = <String, List<ScreenplayElement>>{};
        for (final el in elements) {
          final sid = el.sceneId;
          if (sid != null) {
            elementsByScene.putIfAbsent(sid, () => []).add(el);
          }
        }
        for (var sIdx = 0; sIdx < sceneRows.length; sIdx++) {
          final scene = sceneRows[sIdx];
          final sceneNum = sIdx + 1;
          final cast = await dao.getSceneCharacters(scene.id);
          final castIds = {for (final row in cast) row.characterId};
          final sceneEls = elementsByScene[scene.id] ?? const [];
          final speakerIds = <String>{};
          final actionBuffer = StringBuffer();
          String? activeSpeakerId;
          var activeVoiceOver = false;
          for (final el in sceneEls) {
            if (el.type == ScreenplayElementType.character) {
              activeSpeakerId = el.characterId;
              final ext = el.extension.toUpperCase();
              activeVoiceOver = ext.contains('V.O') || ext.contains('O.S');
            } else if (el.type == ScreenplayElementType.dialogue) {
              if (activeSpeakerId != null) {
                if (!activeVoiceOver) {
                  speakerIds.add(activeSpeakerId);
                }
                dialogues.add(
                  ContinuityDialogueSample(
                    episodeNumber: episode.episodeNumber,
                    sceneNumber: sceneNum,
                    characterId: activeSpeakerId,
                    characterName: charNames[activeSpeakerId] ?? activeSpeakerId,
                    text: el.text,
                  ),
                );
              }
            } else if (el.type == ScreenplayElementType.action) {
              actionBuffer.writeln(el.text);
              activeSpeakerId = null;
            } else if (el.type != ScreenplayElementType.parenthetical) {
              activeSpeakerId = null;
            }
          }
          scenes.add(
            ContinuitySceneInfo(
              episodeNumber: episode.episodeNumber,
              sceneNumber: sceneNum,
              castIds: castIds,
              speakerIds: speakerIds,
              actionText: actionBuffer.toString(),
              synopsis: scene.synopsis,
            ),
          );
        }
      }
    }

    return ContinuityGateInput(
      episodeNumbers: episodeNumbers,
      scenes: scenes,
      dialogues: dialogues,
      characterNames: charNames,
    );
  }
}
