// 职责: 剧本（单集正文）质量门 —— 把 shuohao-skills 的 script gateReport 规则改写为 Dart。
//
// 来源与许可:
//   shuohao-skills — Copyright 2026 烁皓 — Apache License 2.0
//   原始实现: skills/novel-script/scripts/novel-script.mjs 的 gateReport()
//            与 skills/novel-script/references/schema.md 的时长折算约定
//   本文件是上述实现的翻译改写，按 Apache-2.0 第 4 条注明改动。
//   改动说明:
//     1. 判定逻辑改写为 Dart，输入改为本项目的集/场/元素结构（对白、动作、出场角色）。
//     2. 门 id 与中文 label 保留原样，方便与上游 report 逐条对账。
//     3. 时长折算保留上游口径：台词秒 = 非空白字符 ÷ 语速，动作秒 = 动作拍数 × 每拍秒数。
//     4. 上游对账 art.json 的「光照/道具」两道，本项目美术设定未建对应字段，只对场地。
//
// 关联文件:
//   lib/shared/services/review/script_gate_loader.dart
//   lib/shared/services/review/outline_gates.dart
//   THIRD_PARTY_NOTICES.md
import 'dart:math' as math;

import 'outline_gates.dart' show OutlineGateResult, OutlineGateStatus;

/// 时长折算参数。上游把它放在 script.json 的 params 里，逐项可覆盖。
class ScriptGateParams {
  const ScriptGateParams({
    this.charsPerSecond = 4.5,
    this.actionSeconds = 2.5,
    this.tolerance = 0.15,
    this.maxLineChars = 35,
    this.hookWindow = 3,
  });

  /// 台词速度：每秒钟念几个字。标点也算时间 —— 停顿也是时间。
  final double charsPerSecond;

  /// 一个动作节拍折算几秒。
  final double actionSeconds;

  /// 允许偏离目标时长的比例。
  final double tolerance;

  /// 单句台词字符上限（非空白字符计）。
  final int maxLineChars;

  /// 钩子必须在全集前几拍内兑现。
  final int hookWindow;
}

class ScriptGateLine {
  const ScriptGateLine({
    required this.text,
    this.speakerId,
    this.isVoiceOver = false,
  });

  final String text;

  /// 说话人。null 表示这一句前面没有挂角色行。
  final String? speakerId;

  /// 明确标了画外音（V.O. / O.S.）的台词不要求在场上。
  final bool isVoiceOver;
}

class ScriptGateScene {
  const ScriptGateScene({
    required this.id,
    required this.episodeNumber,
    required this.sceneNumber,
    this.locationId,
    this.actionTexts = const [],
    this.lines = const [],
    this.castIds = const [],
  });

  final String id;
  final int episodeNumber;
  final int sceneNumber;
  final String? locationId;

  /// 动作节拍正文，用于「动作里不许有台词」的检查。
  final List<String> actionTexts;
  final List<ScriptGateLine> lines;

  /// 本场出场角色。
  final List<String> castIds;

  int get actionCount => actionTexts.length;

  /// 本场折算秒数：台词按字数与语速，动作按拍数。
  double secondsWith(ScriptGateParams params) {
    final chars = lines.fold<int>(
      0,
      (total, line) => total + _nonSpaceCount(line.text),
    );
    return chars / params.charsPerSecond + actionCount * params.actionSeconds;
  }
}

class ScriptGateEpisode {
  const ScriptGateEpisode({
    required this.number,
    this.targetSeconds,
    this.hook = '',
    this.cliff = '',
    this.hookBeatScene,
    this.hookBeatBeat,
    this.beatIds = const [],
  });

  final int number;

  /// 目标时长（秒）。null 时退回项目默认值。
  final int? targetSeconds;
  final String hook;
  final String cliff;

  /// 钩子兑现位置：第几场、第几拍。两个都为空表示还没认领。
  final int? hookBeatScene;
  final int? hookBeatBeat;

  /// 本集认领的爽点 id。
  final List<String> beatIds;
}

class ScriptGateInput {
  const ScriptGateInput({
    this.params = const ScriptGateParams(),
    this.episodes = const [],
    this.scenes = const [],
    this.knownCharacterIds = const {},
    this.knownLocationIds,
    this.defaultTargetSeconds,
  });

  final ScriptGateParams params;
  final List<ScriptGateEpisode> episodes;
  final List<ScriptGateScene> scenes;
  final Set<String> knownCharacterIds;

  /// null 表示本项目未建地点表 —— 对场地的门跳过。
  final Set<String>? knownLocationIds;

  /// 集没有单独设目标时长时用的项目默认值。全都没有就跳过时长门。
  final int? defaultTargetSeconds;
}

int _nonSpaceCount(String text) =>
    text.replaceAll(RegExp(r'\s'), '').runes.length;

final RegExp _quote = RegExp('「|」|『|』|“|”|"');

String _short(String text, [int limit = 12]) {
  final trimmed = text.trim();
  return trimmed.length <= limit ? trimmed : '${trimmed.substring(0, limit)}…';
}

List<OutlineGateResult> evaluateScriptGates(ScriptGateInput input) {
  final params = input.params;
  final gates = <OutlineGateResult>[];

  void add(
    String id,
    String label,
    OutlineGateStatus status, [
    String detail = '',
  ]) {
    gates.add(
      OutlineGateResult(id: id, label: label, status: status, detail: detail),
    );
  }

  void passOrFail(String id, String label, bool ok, [String detail = '']) => add(
        id,
        label,
        ok ? OutlineGateStatus.pass : OutlineGateStatus.fail,
        detail,
      );

  final episodes = input.episodes;
  final scenesByEpisode = <int, List<ScriptGateScene>>{};
  for (final scene in input.scenes) {
    scenesByEpisode.putIfAbsent(scene.episodeNumber, () => []).add(scene);
  }

  // G1 每集时长在目标 ±容差内。
  final timing = <(int, double, int)>[];
  for (final episode in episodes) {
    final target = episode.targetSeconds ?? input.defaultTargetSeconds;
    if (target == null || target <= 0) continue;
    final seconds = (scenesByEpisode[episode.number] ?? const [])
        .fold<double>(0, (total, scene) => total + scene.secondsWith(params));
    timing.add((episode.number, seconds, target));
  }
  if (timing.isEmpty) {
    add(
      'duration',
      '每集时长在目标 ±${(params.tolerance * 100).round()}% 内',
      OutlineGateStatus.skipped,
      '没有设置单集目标时长',
    );
  } else {
    final bad = [
      for (final (number, seconds, target) in timing)
        if ((seconds - target).abs() > target * params.tolerance)
          '第 $number 集 ${seconds.round()} 秒 / 目标 $target 秒'
              '（${((seconds - target) / target * 100).round() > 0 ? '+' : ''}'
              '${((seconds - target) / target * 100).round()}%）',
    ];
    passOrFail(
      'duration',
      '每集时长在目标 ±${(params.tolerance * 100).round()}% 内',
      bad.isEmpty,
      bad.join('；'),
    );
  }

  // G2 单句台词字数上限。
  final longLines = <String>[];
  for (final scene in input.scenes) {
    for (final line in scene.lines) {
      final count = _nonSpaceCount(line.text);
      if (count > params.maxLineChars) {
        longLines.add(
          '第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场'
          '「${_short(line.text)}」$count 字',
        );
      }
    }
  }
  passOrFail(
    'line-length',
    '单句台词 ≤ ${params.maxLineChars} 字',
    longLines.isEmpty,
    longLines.join('；'),
  );

  // G3 说话人在本场人物里，或明确标画外音 VO。
  final offCast = <String>[];
  for (final scene in input.scenes) {
    for (final line in scene.lines) {
      if (line.isVoiceOver) continue;
      final speaker = line.speakerId;
      if (speaker == null) {
        offCast.add(
          '第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场'
          '「${_short(line.text)}」没有挂角色行',
        );
      } else if (scene.castIds.isNotEmpty &&
          !scene.castIds.contains(speaker)) {
        offCast.add(
          '第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场'
          '说话人 $speaker 不在本场人物里',
        );
      }
    }
  }
  passOrFail(
    'speaker',
    '说话人在本场人物里，或明确标画外音 VO',
    offCast.isEmpty,
    offCast.join('；'),
  );

  // G4 开场钩子与结尾悬念都落在纸面。
  final missingHookCliff = [
    for (final episode in episodes)
      if (episode.hook.trim().isEmpty || episode.cliff.trim().isEmpty)
        '第 ${episode.number} 集',
  ];
  passOrFail(
    'hook-cliff',
    '每集开场钩子与结尾悬念都落在纸面',
    episodes.isNotEmpty && missingHookCliff.isEmpty,
    missingHookCliff.isEmpty ? '' : '缺：${missingHookCliff.join('、')}',
  );

  // G5 钩子必须在全集前 N 拍内兑现（冷开场规则）。
  final hookBad = <String>[];
  for (final episode in episodes) {
    if (episode.hook.trim().isEmpty) continue;
    final beat = episode.hookBeatBeat;
    if (beat == null) {
      hookBad.add('第 ${episode.number} 集钩子尚未认领位置');
    } else if (beat < 1 || beat > params.hookWindow) {
      hookBad.add(
        '第 ${episode.number} 集钩子认领在第 $beat 拍，超出前 ${params.hookWindow} 拍',
      );
    }
  }
  passOrFail(
    'hook-open',
    '钩子的具象在全集前 ${params.hookWindow} 拍内兑现（hookBeat 认领）',
    hookBad.isEmpty,
    hookBad.join('；'),
  );

  // G6 每场至少一个动作节拍 —— 纯对白的场是广播剧。
  final noAction = [
    for (final scene in input.scenes)
      if (scene.actionCount == 0)
        '第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场',
  ];
  passOrFail(
    'has-action',
    '每场至少一个动作节拍——纯对白的场是广播剧',
    input.scenes.isNotEmpty && noAction.isEmpty,
    noAction.isEmpty ? '' : '缺：${noAction.join('、')}',
  );

  // G7 动作描述是叙述体，台词只进对白字段。
  final proseBad = <String>[];
  for (final scene in input.scenes) {
    for (final action in scene.actionTexts) {
      if (_quote.hasMatch(action)) {
        proseBad.add(
          '第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场'
          '「${_short(action)}」',
        );
      }
    }
  }
  passOrFail(
    'action-prose',
    '动作描述叙述体，台词只进 dialogue 字段',
    proseBad.isEmpty,
    proseBad.join('；'),
  );

  // G8 大纲爽点逐集认领。
  final unclaimed = [
    for (final episode in episodes)
      if (episode.beatIds.isEmpty) '第 ${episode.number} 集',
  ];
  passOrFail(
    'beats-claimed',
    '大纲爽点逐集认领',
    episodes.isNotEmpty && unclaimed.isEmpty,
    unclaimed.isEmpty ? '' : '没有认领爽点：${unclaimed.join('、')}',
  );

  // G9 角色引用对账角色表。
  final unknownSpeakers = <String>[];
  for (final scene in input.scenes) {
    for (final line in scene.lines) {
      final speaker = line.speakerId;
      if (speaker == null) continue;
      if (input.knownCharacterIds.isNotEmpty &&
          !input.knownCharacterIds.contains(speaker)) {
        unknownSpeakers.add(speaker);
      }
    }
  }
  passOrFail(
    'refs-characters',
    '角色引用对账大纲',
    unknownSpeakers.isEmpty,
    unknownSpeakers.isEmpty
        ? ''
        : '角色表里没有：${unknownSpeakers.toSet().join('、')}',
  );

  // G10 场次地点对账地点表。
  final locations = input.knownLocationIds;
  if (locations == null) {
    add(
      'refs-scenes',
      '场景／光照／道具对账美术设定',
      OutlineGateStatus.skipped,
      '本项目未建地点与美术设定，跳过',
    );
  } else {
    final sceneBad = <String>[];
    for (final scene in input.scenes) {
      final id = scene.locationId;
      if (id == null || id.isEmpty) {
        sceneBad.add('第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场没有地点');
      } else if (!locations.contains(id)) {
        sceneBad.add('第 ${scene.episodeNumber} 集第 ${scene.sceneNumber} 场地点 $id 不存在');
      }
    }
    passOrFail(
      'refs-scenes',
      '场景／光照／道具对账美术设定',
      sceneBad.isEmpty,
      sceneBad.join('；'),
    );
  }

  return gates;
}

/// 单集折算秒数（供时长仪表复用，与门用同一套口径）。
double estimateEpisodeSeconds(
  Iterable<ScriptGateScene> scenes, {
  ScriptGateParams params = const ScriptGateParams(),
}) =>
    scenes.fold<double>(0, (total, scene) => total + scene.secondsWith(params));

/// 百分比偏差，正数超时、负数不足。
int episodeDeviationPercent(double seconds, int target) =>
    target <= 0 ? 0 : ((seconds - target) / target * 100).round();

/// 给界面用的「秒 → 分:秒」。
String formatSeconds(double seconds) {
  final total = math.max(0, seconds.round());
  final minutes = total ~/ 60;
  final rest = total % 60;
  return '$minutes:${rest.toString().padLeft(2, '0')}';
}