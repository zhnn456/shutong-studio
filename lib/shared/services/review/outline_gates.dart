// 职责: 剧本大纲质量门 —— 把 shuohao-skills 的 outline gateReport 规则改写为 Dart 纯函数。
//
// 来源与许可:
//   shuohao-skills — Copyright 2026 烁皓 — Apache License 2.0
//   原始实现: skills/novel-outline/scripts/novel-outline.mjs 的 gateReport()
//   本文件是上述实现的翻译改写（并非复制原文件），按 Apache-2.0 第 4 条注明改动。
//   改动说明:
//     1. 判定逻辑改写为 Dart，输入改为本项目的剧本数据结构（剧集/场次/爽点/角色/地点/道具）。
//     2. 门 id 与中文 label 保留原样，方便与上游 report 逐条对账。
//     3. 本项目尚未建立的字段（钩子、悬念、爽点权重、同框拆解方案、叙事道具、
//        一次性场景规避方案）在读取时传 null，门返回「跳过」并说明原因，
//        不判失败 —— 与上游「没有该字段的旧大纲照常通过」的口径一致。
//
// 关联文件:
//   lib/shared/services/review/outline_gate_loader.dart
//   THIRD_PARTY_NOTICES.md
import 'dart:math' as math;

/// 门的三种结果。上游只有 ok/不 ok 两态；我们多一个 [skipped]，
/// 用于「数据还没建，判不了」这种情况，避免一升级就全红。
enum OutlineGateStatus { pass, fail, skipped }

/// 角色分档。上游把「观众要记住谁」和「制作要维护多少张脸」拆开，
/// 一刀切的「有名字角色 ≤ 6」会混淆这两件事。
enum OutlineCharacterTier { lead, support, functional }

class OutlineGateResult {
  const OutlineGateResult({
    required this.id,
    required this.label,
    required this.status,
    this.detail = '',
  });

  /// 稳定不变的门 id —— 它是日志与下游对账的凭据。
  final String id;
  final String label;
  final OutlineGateStatus status;

  /// 失败时写清病灶（哪几集、哪几场、哪个 id），通过时可留空。
  final String detail;

  bool get failed => status == OutlineGateStatus.fail;
  bool get skipped => status == OutlineGateStatus.skipped;

  @override
  String toString() => '[${status.name}] $label${detail.isEmpty ? '' : ' — $detail'}';
}

class OutlineGateReport {
  const OutlineGateReport(this.gates);

  final List<OutlineGateResult> gates;

  int get total => gates.length;
  int get failures => gates.where((gate) => gate.failed).length;
  int get skippedCount => gates.where((gate) => gate.skipped).length;

  /// 没有失败项。跳过项不算脏，但调用方应当把跳过原因给用户看一眼。
  bool get isClean => failures == 0;

  @override
  String toString() => gates.map((gate) => gate.toString()).join('\n');
}

/// 阈值参数化：「爽点间隔 ≤ 3 集」在不同平台不是一个数。
class OutlineGateThresholds {
  const OutlineGateThresholds({
    this.maxLeads = 5,
    this.maxSupport = 10,
    this.maxFunctional = 10,
    this.maxBeatGap = 3,
    this.maxProps = 8,
    this.maxPrimaryScenes,
  });

  /// 主角组上限（男女主 + 主反派）。
  final int maxLeads;

  /// 有名字的重要配角上限。
  final int maxSupport;

  /// 功能性角色上限（占脸不占名）。
  final int maxFunctional;

  /// 相邻爽点最大间隔（集）。
  final int maxBeatGap;

  /// 叙事道具上限。跟主角数量一个量级 —— 收多了就不是叙事道具，是场景陈设。
  final int maxProps;

  /// 显式给定时优先，否则按集数动态算，见 [primarySceneCap]。
  final int? maxPrimaryScenes;

  /// 主场景上限随集数走：`clamp(4 + ⌈集数 / 10⌉, 5, 15)`。
  ///
  /// 这是给 AI 短剧定的数，不是实景剧组的数 —— 场景是生成的，没有搭景钱。
  /// 守的只剩两件事：每个主场景的跨集一致性资产，以及观众的空间认知负担。
  static int primarySceneCap(int? episodes) {
    if (episodes == null || episodes < 1) return 8; // 没有集数信息给个居中值
    return math.max(5, math.min(15, 4 + (episodes / 10).ceil()));
  }
}

class OutlineGateCharacter {
  const OutlineGateCharacter({
    required this.id,
    required this.name,
    required this.tier,
  });

  final String id;
  final String name;
  final OutlineCharacterTier tier;
}

class OutlineGateScene {
  const OutlineGateScene({
    required this.id,
    required this.name,
    this.locationId,
    this.reusePlan,
    this.episodeNumbers = const [],
  });

  final String id;
  final String name;

  /// 场次引用的地点。同一地点跨集复用才是「主场景」，没有地点时退回场次 id。
  final String? locationId;

  /// 一次性场景的规避方案。null 表示本集数据未建该字段。
  final String? reusePlan;

  /// 该场景出现在哪几集。
  final List<int> episodeNumbers;

  /// 主场景 / 一次性场景的归并键：地点优先，没有地点就把每场当独立场景。
  String get stageKey => (locationId == null || locationId!.isEmpty) ? id : locationId!;
}

class OutlineGateProp {
  const OutlineGateProp({
    required this.id,
    required this.name,
    this.useCount = 0,
    this.beatIds = const [],
  });

  final String id;
  final String name;
  final int useCount;
  final List<String> beatIds;
}

class OutlineGateBeat {
  const OutlineGateBeat({
    required this.id,
    this.episode,
    this.weight,
  });

  final String id;
  final int? episode;

  /// 'major' / 'minor'。null 表示爽点表未建权重。
  final String? weight;
}

class OutlineGateEpisode {
  const OutlineGateEpisode({
    required this.number,
    this.sceneIds = const [],
    this.characterIds = const [],
    this.propIds = const [],
    this.synopsis,
    this.hook,
    this.suspense,
    this.crowdPlan,
    this.warnings = const [],
    this.scanText,
  });

  final int number;
  final List<String> sceneIds;
  final List<String> characterIds;
  final List<String> propIds;

  /// 四个字段都是「null = 本集未建字段，'' = 建了但没写」。
  final String? synopsis;
  final String? hook;
  final String? suspense;

  /// 三人以上同框的拆解方案。null 表示未建字段。
  final String? crowdPlan;

  /// 已登记的生成难点。
  final List<String> warnings;

  /// 用于关键词扫描的正文（风险预警、引号检查）。null 表示没抓到可扫的正文。
  final String? scanText;
}

class OutlineGateInput {
  const OutlineGateInput({
    this.episodes,
    this.characters = const [],
    this.scenes = const [],
    this.props,
    this.beats = const [],
    this.episodeList = const [],
    this.thresholds = const OutlineGateThresholds(),
  });

  /// 大纲声明的总集数。null 时退回 [episodeList] 的长度。
  final int? episodes;
  final List<OutlineGateCharacter> characters;
  final List<OutlineGateScene> scenes;

  /// null 表示本项目未建叙事道具表 —— 相关门跳过。
  final List<OutlineGateProp>? props;

  final List<OutlineGateBeat> beats;
  final List<OutlineGateEpisode> episodeList;
  final OutlineGateThresholds thresholds;

  OutlineGateThresholds get _effectiveThresholds => thresholds.maxPrimaryScenes ==
          null
      ? OutlineGateThresholds(
          maxLeads: thresholds.maxLeads,
          maxSupport: thresholds.maxSupport,
          maxFunctional: thresholds.maxFunctional,
          maxBeatGap: thresholds.maxBeatGap,
          maxProps: thresholds.maxProps,
          maxPrimaryScenes: OutlineGateThresholds.primarySceneCap(totalEpisodes),
        )
      : thresholds;

  int get totalEpisodes => episodes ?? episodeList.length;
}

/// 生成难点关键词表：正文里扫到就必须进该集的 warnings。
/// 宁可多报不可漏报 —— 预警清单的意义就是拍摄前有人看过一眼。
final Map<String, RegExp> outlineRiskPatterns = {
  '雨戏': RegExp('雨'),
  '肢体接触': RegExp('吻|拥抱|相拥|牵手|贴身|扭打|搂'),
  '人群': RegExp('人群|围观|众人|满堂|满座|集市|人山'),
  '手部特写': RegExp('手部|指尖|十指|特写.{0,4}手'),
};

/// 梗概必须是叙述体 —— 出现引号对白就是在写剧本，越界。
final RegExp _dialogueQuote = RegExp('「|」|『|』|“|”');

const Map<OutlineCharacterTier, String> outlineTierLabels = {
  OutlineCharacterTier.lead: '主角组',
  OutlineCharacterTier.support: '重要配角',
  OutlineCharacterTier.functional: '功能性角色',
};

List<OutlineGateResult> evaluateOutlineGates(OutlineGateInput input) {
  final thresholds = input._effectiveThresholds;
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

  void passOrFail(String id, String label, bool ok, [String detail = '']) =>
      add(id, label, ok ? OutlineGateStatus.pass : OutlineGateStatus.fail, detail);

  final total = input.totalEpisodes;
  final episodes = input.episodeList;
  final characters = input.characters;
  final scenes = input.scenes;
  final beats = input.beats;

  // G1a–G1c 角色分档上限。主角组还要求至少 1 人 —— 没有主角的剧不成立。
  final tierCap = {
    OutlineCharacterTier.lead: thresholds.maxLeads,
    OutlineCharacterTier.support: thresholds.maxSupport,
    OutlineCharacterTier.functional: thresholds.maxFunctional,
  };
  for (final tier in OutlineCharacterTier.values) {
    final count = characters.where((c) => c.tier == tier).length;
    final cap = tierCap[tier]!;
    final needsMin = tier == OutlineCharacterTier.lead;
    add(
      '${tier.name}-cap',
      '${outlineTierLabels[tier]} ${needsMin ? '1–$cap' : '≤ $cap'} 人',
      (needsMin ? count >= 1 : true) && count <= cap
          ? OutlineGateStatus.pass
          : OutlineGateStatus.fail,
      '$count 位',
    );
  }

  // G2 主场景上限。
  final cap = thresholds.maxPrimaryScenes ??
      OutlineGateThresholds.primarySceneCap(total);
  final stageKeys = scenes.map((s) => s.stageKey).toSet();
  final primaryCount = stageKeys.length;
  passOrFail(
    'scene-cap',
    '主场景 ≤ $cap',
    scenes.isNotEmpty && primaryCount <= cap,
    '$primaryCount 个',
  );

  // G2b 叙事道具上限。没有 props 字段的项目明说跳过，不判失败。
  final props = input.props;
  if (props == null) {
    add(
      'prop-cap',
      '叙事道具 ≤ ${thresholds.maxProps} 件',
      OutlineGateStatus.skipped,
      '本项目未建叙事道具表，跳过',
    );
  } else {
    passOrFail(
      'prop-cap',
      '叙事道具 ≤ ${thresholds.maxProps} 件',
      props.length <= thresholds.maxProps,
      '${props.length} 件',
    );
  }

  // G3 一次性场景要有规避方案。规避方案字段未建时只能报事实，判不了通过与否。
  final episodesByStage = <String, Set<int>>{};
  final nameByStage = <String, String>{};
  for (final scene in scenes) {
    episodesByStage
        .putIfAbsent(scene.stageKey, () => <int>{})
        .addAll(scene.episodeNumbers);
    nameByStage[scene.stageKey] = scene.name.isEmpty ? scene.id : scene.name;
  }
  final onceKeys = episodesByStage.entries
      .where((entry) => entry.value.length == 1)
      .map((entry) => entry.key)
      .toList();
  final onceNoPlan = onceKeys
      .where(
        (key) => scenes
            .where((s) => s.stageKey == key)
            .every((s) => (s.reusePlan ?? '').trim().isEmpty),
      )
      .toList();
  if (onceNoPlan.isEmpty) {
    passOrFail('once-scene', '一次性场景已标注规避方案', episodes.isNotEmpty);
  } else {
    final names = onceNoPlan.map((key) => nameByStage[key] ?? key).join('、');
    final hasField = scenes
        .where((s) => onceNoPlan.contains(s.stageKey))
        .any((s) => s.reusePlan != null);
    if (hasField) {
      passOrFail('once-scene', '一次性场景已标注规避方案', false, '缺：$names');
    } else {
      add(
        'once-scene',
        '一次性场景已标注规避方案',
        OutlineGateStatus.skipped,
        '只出现一次：$names（本集数据未建规避方案字段）',
      );
    }
  }

  // G4 爽点间隔 ≤ N 集，首尾无真空。
  final beatEpisodes = beats
      .map((b) => b.episode)
      .whereType<int>()
      .toSet()
      .toList()
    ..sort();
  var gapOk = beatEpisodes.isNotEmpty && total > 0;
  var gapDetail = '';
  if (gapOk) {
    if (beatEpisodes.first > thresholds.maxBeatGap) {
      gapOk = false;
      gapDetail = '开头 ${beatEpisodes.first - 1} 集真空';
    }
    for (var i = 1; i < beatEpisodes.length && gapOk; i++) {
      if (beatEpisodes[i] - beatEpisodes[i - 1] > thresholds.maxBeatGap) {
        gapOk = false;
        gapDetail =
            '第 ${beatEpisodes[i - 1]}–${beatEpisodes[i]} 集之间断档';
      }
    }
    if (gapOk &&
        total - beatEpisodes.last >= thresholds.maxBeatGap) {
      gapOk = false;
      gapDetail = '结尾 ${total - beatEpisodes.last} 集真空';
    }
  } else {
    gapDetail = beats.isEmpty ? '爽点表为空' : '没有可用的集号';
  }
  passOrFail(
    'beat-gap',
    '爽点间隔 ≤ ${thresholds.maxBeatGap} 集，无真空区',
    gapOk,
    gapDetail,
  );

  // G5 第 1 集有钩子。钩子字段未建时跳过。
  if (episodes.isEmpty) {
    passOrFail('ep1-hook', '第 1 集有钩子', false, '还没有剧集数据');
  } else if (episodes.every((e) => e.hook == null)) {
    add('ep1-hook', '第 1 集有钩子', OutlineGateStatus.skipped, '本集数据未建钩子字段');
  } else {
    passOrFail(
      'ep1-hook',
      '第 1 集有钩子',
      (episodes.first.hook ?? '').trim().isNotEmpty,
      '第 1 集的钩子为空',
    );
  }

  // G6 大爆点不能到最后一集才第一次出现。需要爽点权重。
  final hasWeight = beats.any((b) => b.weight != null);
  if (!hasWeight) {
    add(
      'major-early',
      '大爆点不在最后一集才首次出现',
      OutlineGateStatus.skipped,
      '爽点表未建 major/minor 权重',
    );
  } else {
    final majors = beats
        .where((b) => b.weight == 'major')
        .map((b) => b.episode)
        .whereType<int>()
        .toList();
    passOrFail(
      'major-early',
      '大爆点不在最后一集才首次出现',
      majors.isNotEmpty && majors.reduce(math.min) < total,
      majors.isEmpty ? '没有 major 爽点' : '最早在第 ${majors.reduce(math.min)} 集',
    );
  }

  // G7 每集梗概三栏齐全（钩子/悬念必填）。
  final hasEpisodeFields =
      episodes.any((e) => e.hook != null || e.suspense != null);
  if (!hasEpisodeFields) {
    add(
      'ep-fields',
      '每集梗概三栏齐全（含【钩子】【悬念】）',
      OutlineGateStatus.skipped,
      '本集数据未建钩子/悬念字段',
    );
  } else {
    final incomplete = episodes
        .where(
          (e) =>
              (e.synopsis ?? '').trim().isEmpty ||
              (e.hook ?? '').trim().isEmpty ||
              (e.suspense ?? '').trim().isEmpty,
        )
        .map((e) => e.number)
        .toList();
    passOrFail(
      'ep-fields',
      '每集梗概三栏齐全（含【钩子】【悬念】）',
      episodes.isNotEmpty && incomplete.isEmpty,
      incomplete.isEmpty ? '' : '缺栏：第 ${incomplete.join('、')} 集',
    );
  }

  // G8 三人以上同框要有拆解方案。方案字段未建时只报事实。
  final crowdBad = episodes
      .where((e) => e.characterIds.length >= 3 && (e.crowdPlan ?? '').trim().isEmpty)
      .map((e) => e.number)
      .toList();
  if (crowdBad.isEmpty) {
    passOrFail('crowd-plan', '三人以上同框已标注拆解方案', true);
  } else if (episodes.every((e) => e.crowdPlan == null)) {
    add(
      'crowd-plan',
      '三人以上同框已标注拆解方案',
      OutlineGateStatus.skipped,
      '第 ${crowdBad.join('、')} 集三人以上同框（本集数据未建拆解方案字段）',
    );
  } else {
    passOrFail(
      'crowd-plan',
      '三人以上同框已标注拆解方案',
      false,
      '缺：第 ${crowdBad.join('、')} 集',
    );
  }

  // G9 生成难点进预警清单（关键词扫描，宁可多报）。
  final riskBad = <String>[];
  var scanned = 0;
  for (final episode in episodes) {
    final text = episode.scanText?.trim() ?? '';
    if (text.isEmpty) continue;
    scanned++;
    for (final entry in outlineRiskPatterns.entries) {
      if (entry.value.hasMatch(text) && !episode.warnings.contains(entry.key)) {
        riskBad.add('第 ${episode.number} 集缺「${entry.key}」');
      }
    }
  }
  if (scanned == 0) {
    add('risk-flag', '生成难点已进预警清单', OutlineGateStatus.skipped, '没有可扫描的梗概正文');
  } else {
    passOrFail(
      'risk-flag',
      '生成难点已进预警清单',
      riskBad.isEmpty,
      riskBad.join('；'),
    );
  }

  // G10 引用完整：ID 都存在、没有失业角色、没有空转场景、没有零集道具。
  final beatIds = beats.map((b) => b.id).toSet();
  final sceneUse = {for (final s in scenes) s.id: 0};
  final characterUse = {for (final c in characters) c.id: 0};
  final propUse = {for (final p in props ?? const <OutlineGateProp>[]) p.id: 0};
  final refBad = <String>[];
  for (final episode in episodes) {
    for (final id in episode.sceneIds) {
      if (sceneUse.containsKey(id)) {
        sceneUse[id] = sceneUse[id]! + 1;
      } else {
        refBad.add('第 ${episode.number} 集引用了不存在的场景 $id');
      }
    }
    for (final id in episode.characterIds) {
      if (characterUse.containsKey(id)) {
        characterUse[id] = characterUse[id]! + 1;
      } else {
        refBad.add('第 ${episode.number} 集引用了不存在的角色 $id');
      }
    }
    for (final id in episode.propIds) {
      if (propUse.containsKey(id)) {
        propUse[id] = propUse[id]! + 1;
      } else if (props != null) {
        refBad.add('第 ${episode.number} 集引用了不存在的道具 $id');
      }
    }
  }
  for (final beat in beats) {
    final episode = beat.episode;
    if (episode != null && (episode < 1 || episode > total)) {
      refBad.add('爽点 ${beat.id} 落在不存在的第 $episode 集');
    }
  }
  for (final entry in characterUse.entries) {
    if (entry.value == 0) refBad.add('角色 ${entry.key} 从未在任何一集出现');
  }
  for (final entry in sceneUse.entries) {
    if (entry.value == 0) refBad.add('场景 ${entry.key} 从未被用到');
  }
  if (props != null) {
    for (final entry in propUse.entries) {
      if (entry.value == 0) refBad.add('道具 ${entry.key} 从未在任何一集出现');
    }
    for (final prop in props) {
      for (final id in prop.beatIds) {
        if (!beatIds.contains(id)) {
          refBad.add('道具 ${prop.id} 关联了不存在的爽点 $id');
        }
      }
    }
  }
  passOrFail(
    'refs',
    props != null
        ? '场景/角色/道具引用完整，无失业角色、无空转场景、无零集道具'
        : '场景/角色引用完整，无失业角色、无空转场景',
    episodes.isNotEmpty && refBad.isEmpty,
    refBad.join('；'),
  );

  // G11 梗概是叙述体。
  final dialogueBad = episodes
      .where((e) => _dialogueQuote.hasMatch(e.scanText ?? ''))
      .map((e) => e.number)
      .toList();
  passOrFail(
    'no-dialogue',
    '梗概是叙述体，无引号对白',
    dialogueBad.isEmpty,
    dialogueBad.isEmpty ? '' : '第 ${dialogueBad.join('、')} 集出现引号',
  );

  return gates;
}