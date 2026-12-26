// 职责: 对单个剧本正文元素做轻量实时工艺检查（短剧台词长度、不可拍心理描写、动作混入台词）。
// 关联文件:
//   lib/shared/models/screenplay_element.dart
//   lib/shared/widgets/screenplay/document_rows.dart
//   lib/shared/services/review/script_gates.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md

import '../../models/screenplay_element.dart';

enum InlineCraftSeverity { warning, error }

class InlineCraftIssue {
  const InlineCraftIssue({
    required this.code,
    required this.severity,
    required this.message,
    required this.aiFixPrompt,
  });

  final String code;
  final InlineCraftSeverity severity;
  final String message;
  final String aiFixPrompt;
}

final _unfilmableMindPattern = RegExp(
  r'(心里|心想|觉得|感到|意识到|生怕|暗自|内心深处|心中暗想)',
);
final _quotedDialoguePattern = RegExp(r'[“"][^”"]{2,}[”"]');

InlineCraftIssue? inspectScreenplayElement(
  ScreenplayElement element, {
  int maxShortDramaDialogueChars = 15,
}) {
  final text = element.text.trim();
  if (text.isEmpty) {
    return null;
  }

  switch (element.type) {
    case ScreenplayElementType.dialogue:
      final unitCount = text.replaceAll(RegExp(r'\s+'), '').length;
      if (unitCount > maxShortDramaDialogueChars) {
        return InlineCraftIssue(
          code: 'dialogue_too_long',
          severity: InlineCraftSeverity.warning,
          message:
              '台词 $unitCount 字（建议 ≤$maxShortDramaDialogueChars 字，短句更有节奏）',
          aiFixPrompt:
              '请将这句台词精简压缩到 $maxShortDramaDialogueChars 字以内，保留情绪与潜台词：\n$text',
        );
      }
      return null;

    case ScreenplayElementType.action:
      if (_quotedDialoguePattern.hasMatch(text)) {
        return InlineCraftIssue(
          code: 'dialogue_in_action',
          severity: InlineCraftSeverity.error,
          message: '动作描写中疑似混入了带引号的台词，建议拆为角色+对白行',
          aiFixPrompt: '请把这段动作描写中混入的台词拆分成标准的「角色 + 对白」元素：\n$text',
        );
      }
      final mindMatch = _unfilmableMindPattern.firstMatch(text);
      if (mindMatch != null) {
        return InlineCraftIssue(
          code: 'unfilmable_internal',
          severity: InlineCraftSeverity.warning,
          message: '包含不可拍心理词「${mindMatch.group(0)}」，建议改为外化动作/微表情',
          aiFixPrompt:
              '请将这段动作中的心理描写（${mindMatch.group(0)}）改写为镜头可拍的具体动作或神态：\n$text',
        );
      }
      return null;

    case ScreenplayElementType.scene_heading:
    case ScreenplayElementType.character:
    case ScreenplayElementType.parenthetical:
    case ScreenplayElementType.transition:
    case ScreenplayElementType.subtitle:
    case ScreenplayElementType.note:
      return null;
  }
}
