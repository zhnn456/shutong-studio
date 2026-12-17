// 职责: 定义分镜段连续性出口、对白审稿与导演预设的数据模型及纯逻辑。
// 关联文件:
//   lib/shared/services/storyboard/continuity_service.dart
//   lib/shared/services/storyboard/service.dart
//   lib/desktop/features/storyboard/edit_form.dart
import 'dart:convert';

/// 段的结尾连续状态：保存后注入下一段提示词，并可在删除/重排时失效。
class ContinuityOut {
  const ContinuityOut({
    this.visual = '',
    this.action = '',
    this.dialogue = '',
    this.updatedAt,
  });

  final String visual;
  final String action;
  final String dialogue;
  final DateTime? updatedAt;

  bool get isEmpty =>
      visual.trim().isEmpty &&
      action.trim().isEmpty &&
      dialogue.trim().isEmpty;

  bool get isNotEmpty => !isEmpty;

  ContinuityOut copyWith({
    String? visual,
    String? action,
    String? dialogue,
    DateTime? updatedAt,
  }) => ContinuityOut(
    visual: visual ?? this.visual,
    action: action ?? this.action,
    dialogue: dialogue ?? this.dialogue,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'visual': visual,
    'action': action,
    'dialogue': dialogue,
    if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
  };

  factory ContinuityOut.fromJson(Map<String, dynamic> json) => ContinuityOut(
    visual: json['visual'] as String? ?? '',
    action: json['action'] as String? ?? '',
    dialogue: json['dialogue'] as String? ?? '',
    updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
  );

  static ContinuityOut? tryParse(Object? raw) {
    if (raw == null) return null;
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final parsed = ContinuityOut.fromJson(map);
      return parsed.isEmpty ? null : parsed;
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final parsed = ContinuityOut.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          return parsed.isEmpty ? null : parsed;
        }
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  String formatForPrompt() {
    final lines = <String>[
      if (visual.trim().isNotEmpty) '画面结尾：${visual.trim()}',
      if (action.trim().isNotEmpty) '动作结尾：${action.trim()}',
      if (dialogue.trim().isNotEmpty) '台词收尾：${dialogue.trim()}',
    ];
    if (lines.isEmpty) return '';
    return '【承接上段】${lines.join('；')}';
  }

  static const empty = ContinuityOut();

  @override
  bool operator ==(Object other) =>
      other is ContinuityOut &&
      other.visual == visual &&
      other.action == action &&
      other.dialogue == dialogue;

  @override
  int get hashCode => Object.hash(visual, action, dialogue);
}

/// 剧本原文中的一句对白。
class ScriptDialogueLine {
  const ScriptDialogueLine({
    required this.character,
    required this.text,
    required this.index,
  });

  final String character;
  final String text;

  /// 原文中的出现序号（0 基）。
  final int index;

  String get normalizedText => normalizeDialogueText(text);
}

/// 分镜段里的对白条目（用于审稿对比）。
class SegmentDialogueLine {
  const SegmentDialogueLine({
    required this.segmentId,
    required this.character,
    required this.text,
    this.segmentIndex = 0,
  });

  final String segmentId;
  final String character;
  final String text;
  final int segmentIndex;

  String get normalizedText => normalizeDialogueText(text);
}

String normalizeDialogueText(String value) => value
    .replaceAll(RegExp(r'[\s，。！？、,.!?；;：:""“”‘’（）()…—-]+'), '')
    .trim();

/// 从剧本正文提取 `角色：台词` / `角色: 台词` 形式的对白，忽略动作描述。
List<ScriptDialogueLine> extractScriptDialogue(String source) {
  final lines = <ScriptDialogueLine>[];
  final pattern = RegExp(
    r'^\s*([^\s：:，。！？!?、]{1,16})\s*(?:（[^）]*）|\([^)]*\))?\s*[：:]\s*(.+)$',
  );
  for (final raw in source.split(RegExp(r'\r?\n'))) {
    final match = pattern.firstMatch(raw);
    if (match == null) continue;
    final character = match.group(1)!.trim();
    final text = match.group(2)!.trim();
    if (character.isEmpty || text.isEmpty) continue;
    // 跳过场景/时间标题等非角色引导词。
    if (const {
      '场景',
      '时间',
      '地点',
      '镜头',
      '景别',
      '运镜',
      '备注',
      '提示',
    }.contains(character)) {
      continue;
    }
    lines.add(
      ScriptDialogueLine(
        character: character,
        text: text,
        index: lines.length,
      ),
    );
  }
  return lines;
}

enum DialogueIssueKind { missing, extra, duplicate, order, characterMismatch }

class DialogueReviewIssue {
  const DialogueReviewIssue({
    required this.kind,
    this.character,
    this.scriptIndex,
    this.segmentId,
    this.segmentIndex,
    this.expected,
    this.actual,
  });

  final DialogueIssueKind kind;

  /// 问题对白对应的角色；角色不一致时以 [expected] / [actual] 表示双方角色。
  final String? character;
  final int? scriptIndex;
  final String? segmentId;
  final int? segmentIndex;
  final String? expected;
  final String? actual;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    if (character != null) 'character': character,
    if (scriptIndex != null) 'script_index': scriptIndex,
    if (segmentId != null) 'segment_id': segmentId,
    if (segmentIndex != null) 'segment_index': segmentIndex,
    if (expected != null) 'expected': expected,
    if (actual != null) 'actual': actual,
  };
}

class DialogueReviewResult {
  const DialogueReviewResult({
    required this.expectedCount,
    required this.actualCount,
    required this.issues,
  });

  final int expectedCount;
  final int actualCount;
  final List<DialogueReviewIssue> issues;

  bool get ok => issues.isEmpty;

  Map<String, dynamic> toJson() => {
    'ok': ok,
    'expected_count': expectedCount,
    'actual_count': actualCount,
    'issues': [for (final issue in issues) issue.toJson()],
  };
}

/// 对白审稿：对比剧本原文顺序、出现次数、角色与分镜段对白，问题可定位到段。
DialogueReviewResult reviewDialogue({
  required String source,
  required List<SegmentDialogueLine> segments,
}) {
  final expected = extractScriptDialogue(source);
  final issues = <DialogueReviewIssue>[];
  final actual = [...segments]..sort((a, b) {
    final byIndex = a.segmentIndex.compareTo(b.segmentIndex);
    return byIndex != 0 ? byIndex : a.segmentId.compareTo(b.segmentId);
  });

  // 逐条匹配剧本原文，按出现次数与顺序报告缺失/重复/顺序/角色问题。
  var cursor = 0;
  for (final line in expected) {
    final matchIndex = actual.indexWhere(
      (item) => item.normalizedText == line.normalizedText,
      cursor,
    );
    if (matchIndex < 0) {
      final earlier = actual.indexWhere(
        (item) => item.normalizedText == line.normalizedText,
      );
      if (earlier >= 0) {
        issues.add(
          DialogueReviewIssue(
            kind: DialogueIssueKind.order,
            character: line.character,
            scriptIndex: line.index,
            segmentId: actual[earlier].segmentId,
            segmentIndex: actual[earlier].segmentIndex,
            expected: line.text,
            actual: actual[earlier].text,
          ),
        );
      } else {
        issues.add(
          DialogueReviewIssue(
            kind: DialogueIssueKind.missing,
            character: line.character,
            scriptIndex: line.index,
            expected: line.text,
          ),
        );
      }
      continue;
    }
    final item = actual[matchIndex];
    if (normalizeDialogueText(item.character) !=
        normalizeDialogueText(line.character)) {
      issues.add(
        DialogueReviewIssue(
          kind: DialogueIssueKind.characterMismatch,
          character: line.character,
          scriptIndex: line.index,
          segmentId: item.segmentId,
          segmentIndex: item.segmentIndex,
          expected: line.character,
          actual: item.character,
        ),
      );
    }
    for (var skipped = cursor; skipped < matchIndex; skipped++) {
      final extra = actual[skipped];
      final known = expected.any(
        (e) => e.normalizedText == extra.normalizedText,
      );
      issues.add(
        DialogueReviewIssue(
          kind: known ? DialogueIssueKind.order : DialogueIssueKind.extra,
          character: extra.character,
          segmentId: extra.segmentId,
          segmentIndex: extra.segmentIndex,
          actual: extra.text,
        ),
      );
    }
    cursor = matchIndex + 1;
  }
  for (final leftover in actual.skip(cursor)) {
    final line = expected.where(
      (e) => e.normalizedText == leftover.normalizedText,
    );
    issues.add(
      DialogueReviewIssue(
        kind: line.isEmpty
            ? DialogueIssueKind.extra
            : DialogueIssueKind.duplicate,
        character: leftover.character,
        segmentId: leftover.segmentId,
        segmentIndex: leftover.segmentIndex,
        actual: leftover.text,
      ),
    );
  }
  return DialogueReviewResult(
    expectedCount: expected.length,
    actualCount: actual.length,
    issues: issues,
  );
}

/// 导演预设：绑定上镜、尾帧接戏、单段试跑。
enum DirectorPreset { bindPrevious, tailFrameMatch, singleSegmentRehearsal }

extension DirectorPresetLabel on DirectorPreset {
  String get value => switch (this) {
    DirectorPreset.bindPrevious => 'bind_previous',
    DirectorPreset.tailFrameMatch => 'tail_frame_match',
    DirectorPreset.singleSegmentRehearsal => 'single_segment_rehearsal',
  };

  bool get injectsContinuity => this != DirectorPreset.singleSegmentRehearsal;
}

/// 单段试跑/导演预设计划：只构造草稿参数，不写库、不发起生成。
class DirectorRehearsalPlan {
  const DirectorRehearsalPlan({
    required this.clipId,
    required this.preset,
    required this.prompt,
    required this.continuityFromClipId,
    required this.firstFrameAssetId,
    required this.inputs,
    required this.preexistingInputIds,
    this.clipInMs,
    this.clipOutMs,
  });

  final String clipId;
  final DirectorPreset preset;
  final String prompt;
  final String? continuityFromClipId;
  final String? firstFrameAssetId;
  final List<Object> inputs;
  final Set<String> preexistingInputIds;
  final int? clipInMs;
  final int? clipOutMs;
}
