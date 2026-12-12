// 职责: 分镜质量门 —— 判定「镜头是否成片可用」的一组纯函数。
//
// 来源与改动声明（Apache-2.0，详见 THIRD_PARTY_NOTICES.md）：
//   规则思路与阈值取自 shuohao-skills / skills/novel-storyboard/scripts/
//   novel-storyboard.mjs 的 gateReport()（Copyright 2026 烁皓，Apache-2.0）。
//   改动：JS→Dart 重写；输入从 storyboard.json（含 segment / h3Prompt / 配方卡）
//   改为我方生产库里的镜头行（production_clips，一条视频镜头=一个分镜）。
//   v4 起镜头表有了景别/运镜/同框角色/节拍区间/拆解说明五个结构化字段，
//   对应门从「读提示词猜」升级为「读字段 + 校验提示词」。
//   依赖 H3 提示词结构、段结构与配方卡库的门在我方暂无数据源，
//   统一按 skipped 返回并说明原因，不伪造通过。
//
// 关联文件:
//   lib/shared/services/review/storyboard_gate_loader.dart
//   lib/shared/services/review/outline_gates.dart
//   THIRD_PARTY_NOTICES.md

import 'outline_gates.dart';

/// 分镜门用到的阈值。默认值与上游一致。
class StoryboardGateThresholds {
  const StoryboardGateThresholds({
    this.minCutSeconds = 2,
    this.maxCutSeconds = 5,
    this.maxSegmentSeconds = 15,
    this.maxOnScreen = 3,
    this.tolerance = .15,
  });

  /// 单个分镜下限 / 上限（秒）。3 秒左右是短剧的呼吸。
  final double minCutSeconds;
  final double maxCutSeconds;

  /// 视频模型单段生成上限（秒）。
  final double maxSegmentSeconds;

  /// 单个分镜同框人数上限，超了必须带拆解说明。
  final int maxOnScreen;

  /// 每集总时长对剧本目标的容差。
  final double tolerance;
}

/// 景别枚举：值即库里的存储值，中文词必须写进提示词才算数。
const shotSizes = <String, String>{
  'extreme_close': '大特写',
  'close': '特写',
  'medium_close': '近景',
  'medium': '中景',
  'medium_full': '中全景',
  'full': '全景',
  'wide': '远景',
  'extreme_wide': '大全景',
};

/// 运镜枚举：值即库里的存储值，中文词必须写进提示词。
const cameraMoves = <String, String>{
  'static': '固定',
  'dolly_in': '推近',
  'dolly_out': '拉远',
  'pan': '摇镜',
  'truck': '横移',
  'follow': '跟拍',
  'crane': '升降',
  'arc': '环绕',
  'handheld': '手持',
};

/// 一条镜头（对应 production_clips 的一行，kind = 'video' 才算分镜）。
class StoryboardGateShot {
  const StoryboardGateShot({
    required this.id,
    required this.episodeNumber,
    required this.seconds,
    required this.prompt,
    required this.hasScene,
    required this.sortOrder,
    this.size,
    this.camera,
    this.onScreenCount = 0,
    this.hasOnScreenData = false,
    this.crowdNote = '',
    this.beatFrom,
    this.beatTo,
  });

  final String id;
  final int episodeNumber;
  final double? seconds;
  final String prompt;

  /// 是否挂到了具体场次。
  final bool hasScene;
  final int? sortOrder;

  /// 景别 / 运镜：库里的枚举名，未填为 null。
  final String? size;
  final String? camera;

  /// 同框人数，以及这条镜头是否记录过同框信息。
  final int onScreenCount;
  final bool hasOnScreenData;

  /// 同框超限时的拆解说明。
  final String crowdNote;

  /// 认领的节拍区间（1 基，闭区间）。
  final int? beatFrom;
  final int? beatTo;

  bool get hasBeatClaim => beatFrom != null && beatTo != null;
}

class StoryboardGateEpisode {
  const StoryboardGateEpisode({
    required this.number,
    required this.shots,
    this.targetSeconds,
    this.beatCount = 0,
  });

  final int number;

  /// 时间线顺序：先场次后镜头序号。
  final List<StoryboardGateShot> shots;
  final int? targetSeconds;

  /// 该集剧本里的节拍条数（未建节拍时为 0）。
  final int beatCount;
}

class StoryboardGateInput {
  const StoryboardGateInput({
    required this.episodes,
    this.thresholds = const StoryboardGateThresholds(),
  });

  final List<StoryboardGateEpisode> episodes;
  final StoryboardGateThresholds thresholds;

  List<StoryboardGateShot> get allShots =>
      [for (final episode in episodes) ...episode.shots];
}

const _skipBeatClaim = '镜头还没记录节拍区间';
const _skipSegment = '我方镜头按条生产，没有“多段”结构，本门不适用';
const _skipDialogue = '镜头未记录台词秒数，本门待分镜数据结构接入';
const _skipCrowd = '镜头还没记录同框人物';
const _skipShotLanguage = '分镜未记录 H3 提示词与配方卡，本门待数据结构接入';
const _skipRecipe = '未挂载镜头配方卡库，本门待配方库接入';
const _skipPromptNames = '我方分镜提示词按角色名引用设定图，与上游口径相反，本门不适用';
const _skipNoShots = '还没有视频分镜';

/// 提示词里不许出现的写法：模型会把它当画面内容或作弊指令。
final seedanceForbidden = <({String what, RegExp pattern})>[
  (what: '时间码', pattern: RegExp(r'\b\d{1,2}:\d{2}\b')),
  (what: '镜头编号', pattern: RegExp(r'\[Shot\s*\d+\]|镜头\s*\d+|第\s*\d+\s*镜')),
  (what: '协议符号（<> 之类）', pattern: RegExp(r'[<>]')),
  (
    what: '图片引用（@image 之类）',
    pattern: RegExp(r'@(image|video|audio)\b', caseSensitive: false),
  ),
];

/// 判定一整部分镜，返回与上游同序的 18 门。
List<OutlineGateResult> evaluateStoryboardGates(StoryboardGateInput input) {
  final thresholds = input.thresholds;
  final episodes = input.episodes;
  final shots = input.allShots;

  final tooLong = <String>[];
  final duration = <String>[];
  final emptyPrompt = <String>[];
  final noScene = <String>[];
  final order = <String>[];
  final noSize = <String>[];
  final noCamera = <String>[];
  final protocol = <String>[];
  final crowd = <String>[];
  final coverage = <String>[];

  var hasOnScreenData = false;

  for (final shot in shots) {
    final label = 'E${shot.episodeNumber.toString().padLeft(2, '0')}';
    final seconds = shot.seconds;
    if (seconds == null ||
        seconds < thresholds.minCutSeconds ||
        seconds > thresholds.maxCutSeconds) {
      final value = seconds == null ? '未填时长' : '${_r1(seconds)} 秒';
      tooLong.add('$label ${shot.id} $value');
    }
    if (shot.prompt.trim().isEmpty) {
      emptyPrompt.add('$label ${shot.id}');
    } else {
      final prompt = shot.prompt;
      final sizeWord = shotSizes[shot.size];
      if (shot.size != null && sizeWord == null) {
        noSize.add('$label ${shot.id} 景别「${shot.size}」不在词表里');
      } else if (sizeWord != null) {
        if (!prompt.contains(sizeWord)) {
          noSize.add('$label ${shot.id} 景别是「$sizeWord」，提示词里没写这个词');
        }
      } else if (!shotSizes.values.any(prompt.contains)) {
        noSize.add('$label ${shot.id}');
      }

      final cameraWord = cameraMoves[shot.camera];
      if (shot.camera != null && cameraWord == null) {
        noCamera.add('$label ${shot.id} 运镜「${shot.camera}」不在词表里');
      } else if (cameraWord != null) {
        if (!prompt.contains(cameraWord)) {
          noCamera.add('$label ${shot.id} 运镜是「$cameraWord」，提示词里没写这个词');
        }
      } else if (!cameraMoves.values.any(prompt.contains)) {
        noCamera.add('$label ${shot.id}');
      }

      final hit = seedanceForbidden
          .where((rule) => rule.pattern.hasMatch(prompt))
          .map((rule) => rule.what)
          .toSet();
      if (hit.isNotEmpty) {
        protocol.add('$label ${shot.id} 写了${hit.join('、')}');
      }
    }
    if (!shot.hasScene) {
      noScene.add('$label ${shot.id} 未挂场次');
    }
    if (shot.hasOnScreenData) {
      hasOnScreenData = true;
      if (shot.onScreenCount > thresholds.maxOnScreen &&
          shot.crowdNote.trim().isEmpty) {
        crowd.add('$label ${shot.id} 同框 ${shot.onScreenCount} 人且没有拆解说明');
      }
    }
  }

  for (final episode in episodes) {
    final label = 'E${episode.number.toString().padLeft(2, '0')}';
    // 镜头顺序：同一集内 sortOrder 必须 1..n 连号，否则时间线会错位。
    final orders = episode.shots
        .map((shot) => shot.sortOrder)
        .whereType<int>()
        .toList()
      ..sort();
    if (episode.shots.isNotEmpty && orders.length != episode.shots.length) {
      order.add('$label 有镜头没排顺序');
    } else if (orders.isNotEmpty) {
      for (var i = 0; i < orders.length; i++) {
        if (orders[i] != i + 1) {
          order.add('$label 第 ${i + 1} 镜的顺序应为 ${i + 1}，实际 ${orders[i]}');
          break;
        }
      }
    }

    // 节拍认领：按时间线顺序，每个节拍被恰好一次、连续覆盖。
    if (episode.beatCount > 0 &&
        episode.shots.any((shot) => shot.hasBeatClaim)) {
      var cursor = 1;
      for (final shot in episode.shots) {
        if (!shot.hasBeatClaim) {
          continue;
        }
        final from = shot.beatFrom!;
        final to = shot.beatTo!;
        if (from < 1 || to > episode.beatCount || from > to) {
          coverage.add(
            '$label ${shot.id} 的节拍区间 [$from, $to] 不合法（该集共 ${episode.beatCount} 拍）',
          );
          continue;
        }
        if (from != cursor) {
          coverage.add(
            from > cursor
                ? '$label 第 $cursor 拍没人认领（下一镜从第 $from 拍开始）'
                : '$label 第 $cursor 拍被 ${shot.id} 重复认领',
          );
        }
        if (to + 1 > cursor) {
          cursor = to + 1;
        }
      }
      if (cursor <= episode.beatCount) {
        coverage.add('$label 第 $cursor–${episode.beatCount} 拍没人认领');
      }
    }

    final target = episode.targetSeconds;
    if (target == null || target <= 0) {
      continue;
    }
    final total = episode.shots.fold<double>(
      0,
      (sum, shot) => sum + (shot.seconds ?? 0),
    );
    final low = target * (1 - thresholds.tolerance);
    final high = target * (1 + thresholds.tolerance);
    if (total <= 0) {
      duration.add('$label 还没有可用的镜头时长');
    } else if (total < low) {
      duration.add('$label 欠 ${_r1(low - total)} 秒（${_r1(total)}s / 目标 ${target}s）');
    } else if (total > high) {
      duration.add('$label 超 ${_r1(total - high)} 秒（${_r1(total)}s / 目标 ${target}s）');
    }
  }

  final hasShots = shots.isNotEmpty;
  final hasDurationSource = episodes.any(
    (episode) => (episode.targetSeconds ?? 0) > 0 && episode.shots.isNotEmpty,
  );
  final hasBeatSource = episodes.any(
    (episode) =>
        episode.beatCount > 0 && episode.shots.any((shot) => shot.hasBeatClaim),
  );

  OutlineGateResult gate(
    String id,
    String label,
    bool ok, {
    String detail = '',
    String skipReason = '',
    bool skip = false,
  }) => OutlineGateResult(
    id: id,
    label: label,
    status: skip
        ? OutlineGateStatus.skipped
        : (ok ? OutlineGateStatus.pass : OutlineGateStatus.fail),
    detail: skip ? skipReason : detail,
  );

  return [
    gate(
      'coverage',
      '每集节拍被镜头恰好一次、按顺序、连续认领',
      hasBeatSource && coverage.isEmpty,
      detail: coverage.join('；'),
      skip: !hasBeatSource,
      skipReason: _skipBeatClaim,
    ),
    gate(
      'segment-cap',
      '每段 0 < 总秒数 ≤ ${_r1(thresholds.maxSegmentSeconds)}（一次生成的上限）',
      false,
      skip: true,
      skipReason: _skipSegment,
    ),
    gate(
      'cut-length',
      '每个分镜 ${_r1(thresholds.minCutSeconds)}–${_r1(thresholds.maxCutSeconds)} 秒——短剧的注意力节奏',
      hasShots && tooLong.isEmpty,
      detail: hasShots ? tooLong.join('；') : '',
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      'dialogue-fit',
      '认领节拍的台词装得进分镜秒数',
      false,
      skip: true,
      skipReason: _skipDialogue,
    ),
    gate(
      'ep-duration',
      '每集总时长在剧本目标 ±${(thresholds.tolerance * 100).round()}% 内',
      hasDurationSource && duration.isEmpty,
      detail: duration.join('；'),
      skip: !hasDurationSource,
      skipReason: '剧本未设每集时长目标',
    ),
    gate(
      'crowd',
      '单个分镜同框 ≤ ${thresholds.maxOnScreen} 人，超了必须带拆解说明',
      hasOnScreenData && crowd.isEmpty,
      detail: crowd.join('；'),
      skip: !hasOnScreenData,
      skipReason: _skipCrowd,
    ),
    gate(
      'segment-id',
      '每集镜头顺序连号，不乱序',
      hasShots && order.isEmpty,
      detail: hasShots ? order.join('；') : '',
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      'size-phrase',
      '景别写进分镜提示词（特写/近景/中景/全景/远景）',
      hasShots && noSize.isEmpty,
      detail: hasShots ? '这些镜头景别没落到提示词：${noSize.join('、')}' : '',
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      'camera-phrase',
      '运镜写进分镜提示词（推/拉/摇/移/跟/升降/固定）',
      hasShots && noCamera.isEmpty,
      detail: hasShots ? '这些镜头运镜没落到提示词：${noCamera.join('、')}' : '',
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      'h3-structure',
      'H3 首行对齐指令逐字对账，切点时刻逐个对',
      false,
      skip: true,
      skipReason: _skipShotLanguage,
    ),
    gate(
      'h3-dialogue',
      '认领节拍的台词逐字进 H3 提示词',
      false,
      skip: true,
      skipReason: _skipShotLanguage,
    ),
    gate(
      'h3-lang',
      'H3 提示词语言与设定一致',
      false,
      skip: true,
      skipReason: _skipShotLanguage,
    ),
    gate(
      'frame-prompt',
      '每个镜头都有出图/出视频提示词',
      hasShots && emptyPrompt.isEmpty,
      detail: hasShots ? '这些镜头还没有提示词：${emptyPrompt.join('、')}' : '',
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      'prompt-no-names',
      '视频提示词不含角色名',
      false,
      skip: true,
      skipReason: _skipPromptNames,
    ),
    gate(
      'composition',
      '构图量化字段齐全',
      false,
      skip: true,
      skipReason: _skipShotLanguage,
    ),
    gate(
      'seedance-shot',
      '镜头提示词不写时间码、镜头编号和协议符号',
      hasShots && protocol.isEmpty,
      detail: protocol.join('；'),
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      // 上游门 id 为 refs；我方大纲门已占用 refs，这里改成 shot-refs 以免重名。
      'shot-refs',
      '镜头都挂在具体场次上',
      hasShots && noScene.isEmpty,
      detail: hasShots ? noScene.join('；') : '',
      skip: !hasShots,
      skipReason: _skipNoShots,
    ),
    gate(
      'shot-recipe',
      '引用的配方存在、必备短语进了提示词',
      false,
      skip: true,
      skipReason: _skipRecipe,
    ),
  ];
}

String _r1(double value) {
  final rounded = (value * 10).round() / 10;
  return rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(1);
}