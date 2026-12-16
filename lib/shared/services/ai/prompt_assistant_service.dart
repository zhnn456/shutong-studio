// 职责: AI 提示词助手 — 5 模式提示词优化（流式/可取消/结构化解析降级）、图片反推、视频反推、图层规划。
// 关联文件:
//   lib/shared/models/production/prompt_assistant.dart
//   lib/shared/models/production/reverse_prompt.dart
//   lib/shared/models/production/image_layers.dart
//   lib/shared/providers/production_prompt_assistant.dart
//   lib/desktop/features/production/prompt_assistant_panel.dart
// 遵循的 Rules:
//   .agents/rules/service-naming.md
//   .agents/rules/ai-calling.md
//   .agents/rules/error-handling.md
//
// 提示词与模型族 profile 移植自 ddcat-ai/open-ai-canvas 的
// web/src/lib/plugins/builtin/prompt-optimizer.ts（MIT，见 THIRD_PARTY_NOTICES.md）。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../agent/agent_config.dart';
import '../../agent/client.dart';
import '../../agent/message.dart';
import '../../models/production/image_layers.dart';
import '../../models/production/prompt_assistant.dart';
import '../../models/production/reverse_prompt.dart';

/// 已初始化的一次性文本模型连接；调用方负责 [close]。
class PromptAssistantConnection {
  const PromptAssistantConnection({
    required this.client,
    required this.providerId,
    required this.modelId,
    required this.close,
  });

  final ProviderClient client;
  final String providerId;
  final String modelId;
  final Future<void> Function() close;
}

/// 打开连接的结果：模型未配置或缺少视觉模型时返回不可用原因。
class PromptAssistantOpenResult {
  const PromptAssistantOpenResult.ready(PromptAssistantConnection this.connection)
    : unavailableReason = null;
  const PromptAssistantOpenResult.unavailable(this.unavailableReason)
    : connection = null;

  final PromptAssistantConnection? connection;

  /// not_configured（未配置对话模型）/ no_vision_model（未配置支持图片输入的模型）。
  final String? unavailableReason;
}

typedef PromptAssistantClientOpener =
    Future<PromptAssistantOpenResult> Function({required bool vision});

/// 提示词助手不可用（未配置模型/模型不支持图片输入）。
class PromptAssistantUnavailableException implements Exception {
  const PromptAssistantUnavailableException(this.reason);
  final String reason;
  @override
  String toString() => 'PromptAssistantUnavailableException($reason)';
}

/// 模型返回为空或请求失败。
class PromptAssistantRequestException implements Exception {
  const PromptAssistantRequestException(this.code);
  final String code;
  @override
  String toString() => 'PromptAssistantRequestException($code)';
}

/// 流式优化事件：增量文本、最终结构化结果或错误码。
class PromptAssistantUpdate {
  const PromptAssistantUpdate.delta(String this.delta)
    : result = null,
      errorCode = null;
  const PromptAssistantUpdate.done(PromptOptimizationResult this.result)
    : delta = null,
      errorCode = null;
  const PromptAssistantUpdate.error(String this.errorCode)
    : delta = null,
      result = null;

  final String? delta;
  final PromptOptimizationResult? result;
  final String? errorCode;
}

/// 一次优化运行：订阅 [updates] 获取流式文本与最终结果，[cancel] 可随时中止。
class PromptOptimizationRun {
  PromptOptimizationRun({required this.updates, required Future<void> Function() cancel})
    : _cancel = cancel;
  final Stream<PromptAssistantUpdate> updates;
  final Future<void> Function() _cancel;
  Future<void> cancel() => _cancel();
}

class PromptAssistantService {
  PromptAssistantService({required PromptAssistantClientOpener openClient})
    : _openClient = openClient;

  final PromptAssistantClientOpener _openClient;

  /// 检查可用性，不消耗 token；返回 null 表示可用，否则为不可用原因码。
  Future<String?> checkAvailability({required bool vision}) async {
    final opened = await _openClient(vision: vision);
    final connection = opened.connection;
    if (connection != null) {
      await connection.close();
      return null;
    }
    return opened.unavailableReason ?? 'not_configured';
  }

  AgentConfig _options({required int maxTokens}) => AgentConfig(
    temperature: 0.4,
    enableTemperature: true,
    maxTokens: maxTokens,
  );

  /// 5 模式提示词优化：流式输出原文，结束时按 JSON 解析，失败降级纯文本。
  PromptOptimizationRun optimize(PromptOptimizationInput input) {
    final profile = input.mode == PromptOptimizeMode.modelAdapt
        ? resolvePromptModelProfile(input)
        : null;
    final userText = buildPromptOptimizerUserMessage(input, profile: profile);
    final controller = StreamController<PromptAssistantUpdate>();
    PromptAssistantConnection? connection;
    var cancelled = false;
    Future<void> finish() async {
      final current = connection;
      connection = null;
      if (current != null) {
        await current.close();
      }
      if (!controller.isClosed) await controller.close();
    }

    Future<void> drive() async {
      final opened = await _openClient(
        vision: input.referenceImages.isNotEmpty,
      );
      if (cancelled) {
        await opened.connection?.close();
        await finish();
        return;
      }
      final ready = opened.connection;
      if (ready == null) {
        controller.add(
          PromptAssistantUpdate.error(
            opened.unavailableReason ?? 'not_configured',
          ),
        );
        await finish();
        return;
      }
      connection = ready;
      final blocks = <MessageBlock>[TextBlock(userText)];
      for (final image in input.referenceImages.take(2)) {
        blocks.add(
          ImageBlock(
            data: base64Encode(image.bytes),
            mimeType: image.mimeType,
          ),
        );
      }
      final messages = [
        AgentMessage.system(
          id: 'prompt_assistant_system',
          content: promptOptimizerSystemPrompt,
        ),
        AgentMessage.user(id: 'prompt_assistant_user', content: '', blocks: blocks),
      ];
      final buffer = StringBuffer();
      try {
        final stream = ready.client.chatStream(
          messages: messages,
          options: _options(maxTokens: 4096),
        );
        await for (final event in stream) {
          if (cancelled) break;
          switch (event) {
            case TextDelta(:final text):
              if (text.isEmpty) continue;
              buffer.write(text);
              controller.add(PromptAssistantUpdate.delta(text));
            case StreamError(:final message):
              controller.add(PromptAssistantUpdate.error('request_failed:$message'));
              await finish();
              return;
            case StreamComplete():
            case StreamCancelled():
              break;
            default:
              break;
          }
        }
        if (cancelled) {
          await finish();
          return;
        }
        final raw = buffer.toString();
        if (raw.trim().isEmpty) {
          controller.add(const PromptAssistantUpdate.error('empty_response'));
        } else {
          controller.add(
            PromptAssistantUpdate.done(
              parsePromptOptimizationResult(
                raw,
                sourcePrompt: input.prompt,
                profile: profile,
              ),
            ),
          );
        }
      } catch (error) {
        if (!cancelled) {
          controller.add(PromptAssistantUpdate.error('request_failed:$error'));
        }
      } finally {
        await finish();
      }
    }

    unawaited(drive());
    return PromptOptimizationRun(
      updates: controller.stream,
      cancel: () async {
        if (cancelled) return;
        cancelled = true;
        connection?.client.cancel();
        await finish();
      },
    );
  }

  /// 用多模态文本模型描述图片。
  Future<String> describeImage({
    required Uint8List bytes,
    required String mimeType,
    String? instruction,
  }) async {
    final opened = await _openClient(vision: true);
    final connection = opened.connection;
    if (connection == null) {
      throw PromptAssistantUnavailableException(
        opened.unavailableReason ?? 'no_vision_model',
      );
    }
    try {
      final prompt = [
        '你是影视与美术创作助手。请用中文客观描述这张图片，用于生图反推与参考：',
        '1. 主体与数量、身份外观、动作表情；2. 场景与环境；3. 构图、景别与视角；',
        '4. 光线、色彩与氛围；5. 材质与画风；6. 画面中可见文字（原文照录）与位置。',
        '只描述确实可见的内容，不猜测不可见信息，不输出猜测性结论。',
        if (instruction?.trim().isNotEmpty == true)
          '补充要求：${instruction!.trim()}',
      ].join('\n');
      final response = await connection.client.chat(
        messages: [
          AgentMessage.system(
            id: 'reverse_image_system',
            content: '你是严谨的画面分析师，只输出对图片的直接描述，不编造。',
          ),
          AgentMessage.user(
            id: 'reverse_image_user',
            content: '',
            blocks: [
              TextBlock(prompt),
              ImageBlock(data: base64Encode(bytes), mimeType: mimeType),
            ],
          ),
        ],
        options: _options(maxTokens: 2048),
      );
      final text = response.text.trim();
      if (text.isEmpty) {
        throw const PromptAssistantRequestException('empty_response');
      }
      return text;
    } finally {
      await connection.close();
    }
  }

  /// 视频反推：抽帧（带时间戳）+ 转写摘要，输出提示词/分镜表/事实 JSON 并做结构校验。
  Future<ReverseVideoResult> reverseVideo({
    required ReversePromptKind kind,
    required List<({Uint8List bytes, double timeSeconds})> frames,
    required String transcript,
    required double durationSeconds,
    String? instruction,
  }) async {
    final opened = await _openClient(vision: true);
    final connection = opened.connection;
    if (connection == null) {
      throw PromptAssistantUnavailableException(
        opened.unavailableReason ?? 'no_vision_model',
      );
    }
    try {
      final schema = <ReversePromptKind, String>{
        ReversePromptKind.prompt:
            '{"summary":"...","prompt":"可直接用于视频生成的正向提示词","negativePrompt":"...","camera":"镜头与运镜","style":"风格"}',
        ReversePromptKind.storyboard:
            '{"summary":"...","shots":[{"start":0.0,"end":1.5,"description":"镜头内容","visual":"画面","audio":"对白/音效"}]}',
        ReversePromptKind.facts:
            '{"summary":"...","facts":[{"time":0.0,"fact":"画面或对白事实"}]}',
      }[kind]!;
      final buffer = StringBuffer()
        ..writeln('你是视频内容分析师。请根据抽帧与转写内容反推视频信息。')
        ..writeln('视频总时长：${durationSeconds.toStringAsFixed(1)} 秒。')
        ..writeln('抽帧时间点：${frames.map((f) => '${f.timeSeconds.toStringAsFixed(1)}s').join('、')}。')
        ..writeln('转写文本（可能为空）：')
        ..writeln(transcript.trim().isEmpty ? '（无对白转写）' : transcript.trim())
        ..writeln()
        ..writeln('输出必须是一个 JSON 对象，结构：$schema')
        ..writeln('时间单位均为秒；只描述确实可见/可听到的内容，缺失信息不要编造。')
        ..writeln('不要输出 Markdown 或额外解释。');
      if (instruction?.trim().isNotEmpty == true) {
        buffer.writeln('补充要求：${instruction!.trim()}');
      }
      final blocks = <MessageBlock>[TextBlock(buffer.toString())];
      for (final frame in frames.take(6)) {
        blocks.add(
          ImageBlock(
            data: base64Encode(frame.bytes),
            mimeType: 'image/jpeg',
          ),
        );
      }
      final response = await connection.client.chat(
        messages: [
          AgentMessage.system(
            id: 'reverse_video_system',
            content: '你是严谨的影视拉片助手，只依据给出的抽帧与转写做结构化输出。',
          ),
          AgentMessage.user(
            id: 'reverse_video_user',
            content: '',
            blocks: blocks,
          ),
        ],
        options: _options(maxTokens: 3072),
      );
      final text = response.text.trim();
      if (text.isEmpty) {
        throw const PromptAssistantRequestException('empty_response');
      }
      return parseReverseVideoResult(kind, text);
    } finally {
      await connection.close();
    }
  }

  /// 图层规划：识图模型输出 2–8 层结构化 JSON，解析校验失败抛 [LayerPlanException]。
  Future<ImageLayerPlan> planImageLayers({
    required Uint8List bytes,
    required String mimeType,
    required String extra,
    Map<String, dynamic>? context,
    bool allowGenerate = false,
  }) async {
    final opened = await _openClient(vision: true);
    final connection = opened.connection;
    if (connection == null) {
      throw PromptAssistantUnavailableException(
        opened.unavailableReason ?? 'no_vision_model',
      );
    }
    try {
      final text = imageLayerPlanningPrompt(extra: extra);
      final response = await connection.client.chat(
        messages: [
          AgentMessage.system(
            id: 'layer_plan_system',
            content: '你是视觉规划师，只输出符合要求的 JSON，不输出 Markdown。',
          ),
          AgentMessage.user(
            id: 'layer_plan_user',
            content: context == null ? '' : jsonEncode(context),
            blocks: [
              TextBlock(text),
              ImageBlock(data: base64Encode(bytes), mimeType: mimeType),
            ],
          ),
        ],
        options: _options(maxTokens: 3072),
      );
      final raw = response.text.trim();
      if (raw.isEmpty) {
        throw const PromptAssistantRequestException('empty_response');
      }
      return parseImageLayerPlan(raw, allowGenerate: allowGenerate);
    } finally {
      await connection.close();
    }
  }
}

/// 视图层统一把异常转为本地化提示错误码。
String promptAssistantErrorCode(Object error) {
  if (error is PromptAssistantUnavailableException) return error.reason;
  if (error is PromptAssistantRequestException) return error.code;
  if (error is LayerPlanException) return 'layer_plan:${error.code}';
  if (error is ReversePromptFormatException) {
    return 'reverse_format:${error.code}';
  }
  return 'request_failed';
}
