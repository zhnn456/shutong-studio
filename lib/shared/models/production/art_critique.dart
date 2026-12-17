// 职责: 定义 AI 艺术评审报告结构、解析与保存记录，不自动修改图片。
// 关联文件:
//   lib/shared/services/ai/art_critique_service.dart
//   lib/desktop/features/production/art_critique_dialog.dart
import 'dart:convert';

class ArtCritiqueReport {
  const ArtCritiqueReport({
    required this.summary,
    required this.strengths,
    required this.problems,
    required this.suggestions,
    this.modelId,
    this.createdAt,
    this.sourcePrompt,
  });

  final String summary;
  final List<String> strengths;
  final List<String> problems;
  final List<String> suggestions;
  final String? modelId;
  final DateTime? createdAt;
  final String? sourcePrompt;

  Map<String, dynamic> toJson() => {
    'summary': summary,
    'strengths': strengths,
    'problems': problems,
    'suggestions': suggestions,
    if (modelId != null) 'model_id': modelId,
    if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
    if (sourcePrompt != null) 'source_prompt': sourcePrompt,
  };

  factory ArtCritiqueReport.fromJson(Map<String, dynamic> json) =>
      ArtCritiqueReport(
        summary: json['summary'] as String? ?? '',
        strengths: _stringList(json['strengths']),
        problems: _stringList(json['problems']),
        suggestions: _stringList(json['suggestions']),
        modelId: json['model_id'] as String?,
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
        sourcePrompt: json['source_prompt'] as String?,
      );

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item != null && '$item'.trim().isNotEmpty) '$item'.trim(),
    ];
  }

  /// 解析模型返回的 JSON（容忍 markdown 代码围栏与首尾解释文字）。
  static ArtCritiqueReport parseModelOutput(
    String raw, {
    String? modelId,
    String? sourcePrompt,
    DateTime? createdAt,
  }) {
    var text = raw.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fence != null) {
      text = fence.group(1)!.trim();
    }
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw const FormatException('art_critique_invalid_json');
    }
    final decoded = jsonDecode(text.substring(start, end + 1));
    if (decoded is! Map) {
      throw const FormatException('art_critique_invalid_json');
    }
    final json = Map<String, dynamic>.from(decoded);
    final summary = (json['summary'] as String?)?.trim() ?? '';
    final strengths = _stringList(json['strengths']);
    final problems = _stringList(json['problems']);
    final suggestions = _stringList(json['suggestions']);
    if (summary.isEmpty &&
        strengths.isEmpty &&
        problems.isEmpty &&
        suggestions.isEmpty) {
      throw const FormatException('art_critique_empty');
    }
    return ArtCritiqueReport(
      summary: summary,
      strengths: strengths,
      problems: problems,
      suggestions: suggestions,
      modelId: modelId,
      createdAt: createdAt ?? DateTime.now(),
      sourcePrompt: sourcePrompt,
    );
  }

  /// 把一条可执行建议合并进原提示词（追加修改约束，不覆盖原提示词）。
  static String applySuggestionToPrompt(String prompt, String suggestion) {
    final base = prompt.trim();
    final addition = suggestion.trim();
    if (addition.isEmpty) return base;
    if (base.contains(addition)) return base;
    if (base.isEmpty) return addition;
    return '$base；修改要求：$addition';
  }
}
