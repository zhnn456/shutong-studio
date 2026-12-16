// 职责: 验证提示词优化器的模型族 profile 匹配、用户消息构造、结构化解析与纯文本降级。
// 关联文件:
//   lib/shared/models/production/prompt_assistant.dart

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/prompt_assistant.dart';

PromptOptimizationInput _input({
  String? targetModel,
  PromptGenerationKind kind = PromptGenerationKind.image,
  PromptOptimizeMode mode = PromptOptimizeMode.modelAdapt,
}) => PromptOptimizationInput(
  mode: mode,
  kind: kind,
  prompt: '雨夜古巷里的红衣女子',
  targetModel: targetModel,
);

void main() {
  test('resolves model family profiles for image and video models', () {
    expect(
      resolvePromptModelProfile(_input(targetModel: 'doubao-seedream-4')).id,
      'seedream-image',
    );
    expect(
      resolvePromptModelProfile(_input(targetModel: 'gpt-image-1')).id,
      'openai-image',
    );
    expect(
      resolvePromptModelProfile(_input(targetModel: 'gemini-2.5-flash-image')).id,
      'gemini-image',
    );
    expect(
      resolvePromptModelProfile(_input(targetModel: 'sdxl-base')).id,
      'stable-diffusion-image',
    );
    expect(
      resolvePromptModelProfile(_input(targetModel: 'unknown-model')).id,
      'generic-image',
    );
    expect(
      resolvePromptModelProfile(
        _input(targetModel: 'doubao-seedance-1.0', kind: PromptGenerationKind.video),
      ).id,
      'seedance-video',
    );
    expect(
      resolvePromptModelProfile(
        _input(targetModel: 'kling-v2', kind: PromptGenerationKind.video),
      ).id,
      'kling-video',
    );
    expect(
      resolvePromptModelProfile(
        _input(targetModel: 'wan2.1', kind: PromptGenerationKind.video),
      ).id,
      'general-video-family',
    );
    expect(
      resolvePromptModelProfile(
        _input(targetModel: 'unknown', kind: PromptGenerationKind.video),
      ).id,
      'generic-video',
    );
  });

  test('user message includes mode, profile rules, context and references', () {
    final input = PromptOptimizationInput(
      mode: PromptOptimizeMode.modelAdapt,
      kind: PromptGenerationKind.image,
      prompt: '古巷红衣女子',
      targetModel: 'doubao-seedream-4',
      contextTexts: const [(title: '场记', text: '雨夜，青石板路')],
      referenceLabels: const ['@参考图1'],
      extraInstruction: '保持冷色调',
    );
    final profile = resolvePromptModelProfile(input);
    final message = buildPromptOptimizerUserMessage(input, profile: profile);
    expect(message, contains('适配当前模型'));
    expect(message, contains(profile.label));
    expect(message, contains('雨夜，青石板路'));
    expect(message, contains('@参考图1'));
    expect(message, contains('保持冷色调'));
    expect(message, contains('optimizedPrompt'));
  });

  test('parses structured json output and keeps at most two variants', () {
    final raw = jsonEncode({
      'optimizedPrompt': '雨夜古巷，红衣女子撑伞回眸，电影感冷色调',
      'negativePrompt': '模糊，畸形手指',
      'changes': ['补充镜头与光线', '明确色调'],
      'assumptions': ['默认古装'],
      'variants': [
        {'label': '备选A', 'prompt': '版本A'},
        {'label': '备选B', 'prompt': '版本B'},
        {'label': '备选C', 'prompt': '版本C'},
      ],
    });
    final profile = resolvePromptModelProfile(_input(targetModel: 'seedream-4'));
    final result = parsePromptOptimizationResult(
      '```json\n$raw\n```',
      sourcePrompt: '原提示词',
      profile: profile,
    );
    expect(result.plainTextFallback, isFalse);
    expect(result.optimizedPrompt, contains('红衣女子'));
    expect(result.negativePrompt, '模糊，畸形手指');
    expect(result.changes.length, 2);
    expect(result.assumptions.single, '默认古装');
    expect(result.variants.length, 2);
    expect(result.modelProfileId, 'seedream-image');
  });

  test('falls back to plain text when json is unavailable', () {
    final result = parsePromptOptimizationResult(
      '雨夜古巷，红衣女子撑伞，冷色调电影感',
      sourcePrompt: '原提示词',
    );
    expect(result.plainTextFallback, isTrue);
    expect(result.optimizedPrompt, '雨夜古巷，红衣女子撑伞，冷色调电影感');
    expect(result.variants, isEmpty);
    final empty = parsePromptOptimizationResult('   ', sourcePrompt: '原提示词');
    expect(empty.optimizedPrompt, '原提示词');
  });
}
