// 职责: 图片/视频反推提示词输出的结构化模型与校验。
// 关联文件:
//   lib/shared/services/ai/prompt_assistant_service.dart
//   lib/desktop/features/production/prompt_assistant_panel.dart
// 遵循的 Rules:
//   .agents/rules/model-naming.md

import 'prompt_assistant.dart' show parsePromptJsonObject;

/// 视频反推的输出形态。
enum ReversePromptKind {
  prompt('prompt'),
  storyboard('storyboard'),
  facts('facts');

  const ReversePromptKind(this.value);
  final String value;
}

class ReversePromptFormatException implements Exception {
  const ReversePromptFormatException(this.code);
  final String code;
  @override
  String toString() => 'ReversePromptFormatException($code)';
}

class ReverseStoryboardShot {
  const ReverseStoryboardShot({
    required this.index,
    required this.start,
    required this.end,
    required this.description,
    required this.visual,
    required this.audio,
  });
  final int index;
  final double start;
  final double end;
  final String description;
  final String visual;
  final String audio;

  Map<String, dynamic> toJson() => {
    'index': index,
    'start': start,
    'end': end,
    'description': description,
    'visual': visual,
    'audio': audio,
  };
}

class ReverseVideoFact {
  const ReverseVideoFact({required this.time, required this.fact});
  final double time;
  final String fact;

  Map<String, dynamic> toJson() => {'time': time, 'fact': fact};
}

class ReverseVideoResult {
  const ReverseVideoResult({
    required this.kind,
    required this.summary,
    this.prompt,
    this.negativePrompt,
    this.camera,
    this.style,
    this.shots = const [],
    this.facts = const [],
    this.raw,
  });

  final ReversePromptKind kind;
  final String summary;
  final String? prompt;
  final String? negativePrompt;
  final String? camera;
  final String? style;
  final List<ReverseStoryboardShot> shots;
  final List<ReverseVideoFact> facts;
  final String? raw;

  Map<String, dynamic> toJson() => {
    'kind': kind.value,
    'summary': summary,
    if (prompt != null) 'prompt': prompt,
    if (negativePrompt != null) 'negativePrompt': negativePrompt,
    if (camera != null) 'camera': camera,
    if (style != null) 'style': style,
    if (kind == ReversePromptKind.storyboard)
      'shots': shots.map((item) => item.toJson()).toList(growable: false),
    if (kind == ReversePromptKind.facts)
      'facts': facts.map((item) => item.toJson()).toList(growable: false),
    if (raw != null) 'raw': raw,
  };
}

String _readText(Object? value) => value is String ? value.trim() : '';

/// 校验并解析视频反推 JSON；结构不合法时抛 [ReversePromptFormatException]。
///
/// 对获取类输出（提示词/分镜表/事实表）做字段校验，缺失关键字段视为格式错误，
/// 由界面提示用户重试或查看原文，不静默编造内容。
ReverseVideoResult parseReverseVideoResult(
  ReversePromptKind kind,
  String raw,
) {
  final value = parsePromptJsonObject(raw);
  if (value == null) {
    throw const ReversePromptFormatException('invalid_json');
  }
  final summary = _readText(value['summary']);
  switch (kind) {
    case ReversePromptKind.prompt:
      final prompt = _readText(value['prompt']);
      if (prompt.isEmpty) {
        throw const ReversePromptFormatException('missing_prompt');
      }
      return ReverseVideoResult(
        kind: kind,
        summary: summary,
        prompt: prompt,
        negativePrompt: _readText(value['negativePrompt']),
        camera: _readText(value['camera']),
        style: _readText(value['style']),
      );
    case ReversePromptKind.storyboard:
      final rawShots = value['shots'];
      if (rawShots is! List || rawShots.isEmpty) {
        throw const ReversePromptFormatException('missing_shots');
      }
      final shots = <ReverseStoryboardShot>[];
      for (var i = 0; i < rawShots.length; i++) {
        final item = rawShots[i];
        if (item is! Map) {
          throw const ReversePromptFormatException('invalid_shot');
        }
        final start = item['start'];
        final end = item['end'];
        final description = _readText(item['description']);
        if (start is! num || end is! num || end <= start || description.isEmpty) {
          throw const ReversePromptFormatException('invalid_shot');
        }
        shots.add(
          ReverseStoryboardShot(
            index: shots.length + 1,
            start: start.toDouble(),
            end: end.toDouble(),
            description: description,
            visual: _readText(item['visual']),
            audio: _readText(item['audio']),
          ),
        );
      }
      return ReverseVideoResult(
        kind: kind,
        summary: summary,
        shots: shots,
      );
    case ReversePromptKind.facts:
      final rawFacts = value['facts'];
      if (rawFacts is! List || rawFacts.isEmpty) {
        throw const ReversePromptFormatException('missing_facts');
      }
      final facts = <ReverseVideoFact>[];
      for (final item in rawFacts) {
        if (item is! Map) {
          throw const ReversePromptFormatException('invalid_fact');
        }
        final time = item['time'];
        final fact = _readText(item['fact']);
        if (time is! num || fact.isEmpty) {
          throw const ReversePromptFormatException('invalid_fact');
        }
        facts.add(ReverseVideoFact(time: time.toDouble(), fact: fact));
      }
      return ReverseVideoResult(
        kind: kind,
        summary: summary,
        facts: facts,
      );
  }
}
