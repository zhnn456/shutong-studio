// 职责: 调用现有 BYOK 视觉文本模型评审图片/视频抽帧，输出结构化评审报告，不消耗生成额度。
// 关联文件:
//   lib/shared/models/production/art_critique.dart
//   lib/shared/services/ai/prompt_assistant_service.dart
//   lib/shared/providers/production_prompt_assistant.dart
import 'dart:convert';
import 'dart:typed_data';

import '../../agent/agent_config.dart';
import '../../agent/message.dart';
import '../../models/production/art_critique.dart';
import 'prompt_assistant_service.dart';

class ArtCritiqueUnavailableException implements Exception {
  const ArtCritiqueUnavailableException(this.reason);
  final String reason;
  @override
  String toString() => 'ArtCritiqueUnavailableException($reason)';
}

class ArtCritiqueService {
  ArtCritiqueService({required PromptAssistantClientOpener openClient})
    : _openClient = openClient;

  final PromptAssistantClientOpener _openClient;

  static const String _systemPrompt =
      '你是短剧视觉审片顾问。请评审给定的画面（图片或视频抽帧）与生成提示词，'
      '指出视觉优点、明确问题与可执行修改建议。只输出 JSON 对象，字段为：'
      'summary 字符串；strengths 字符串数组；problems 字符串数组；'
      'suggestions 字符串数组（每条建议可直接追加到提示词，避免空泛）。不要修改图片。';

  String _buildUserPrompt({
    required String prompt,
    String? mediaKind,
    String? extraInstruction,
  }) {
    final buffer = StringBuffer()
      ..writeln('画面类型：${mediaKind ?? 'image'}')
      ..writeln('生成提示词：${prompt.trim().isEmpty ? '（无）' : prompt.trim()}');
    if (extraInstruction != null && extraInstruction.trim().isNotEmpty) {
      buffer.writeln('补充关注点：${extraInstruction.trim()}');
    }
    buffer.writeln('请按系统要求输出 JSON。');
    return buffer.toString();
  }

  /// 检查可用性，不消耗 token；返回 null 表示视觉模型可用，否则为不可用原因码。
  Future<String?> checkAvailability() async {
    final opened = await _openClient(vision: true);
    final connection = opened.connection;
    if (connection != null) {
      await connection.close();
      return null;
    }
    return opened.unavailableReason ?? 'no_vision_model';
  }

  /// 发送多模态评审请求；不创建生成任务、不扣生成额度。
  Future<ArtCritiqueReport> critique({
    required Uint8List imageBytes,
    required String mimeType,
    required String prompt,
    String? mediaKind,
    String? extraInstruction,
  }) async {
    final opened = await _openClient(vision: true);
    final connection = opened.connection;
    if (connection == null) {
      throw ArtCritiqueUnavailableException(
        opened.unavailableReason ?? 'no_vision_model',
      );
    }
    try {
      final userText = _buildUserPrompt(
        prompt: prompt,
        mediaKind: mediaKind,
        extraInstruction: extraInstruction,
      );
      final response = await connection.client.chat(
        messages: [
          AgentMessage.system(id: 'art_critique_system', content: _systemPrompt),
          AgentMessage.user(
            id: 'art_critique_user',
            content: '',
            blocks: [
              TextBlock(userText),
              ImageBlock(data: base64Encode(imageBytes), mimeType: mimeType),
            ],
          ),
        ],
        options: AgentConfig(
          temperature: 0.4,
          enableTemperature: true,
          maxTokens: 1600,
        ),
      );
      final text = response.text.trim();
      if (text.isEmpty) {
        throw const PromptAssistantRequestException('empty_response');
      }
      try {
        return ArtCritiqueReport.parseModelOutput(
          text,
          modelId: connection.modelId,
          sourcePrompt: prompt,
        );
      } on FormatException {
        // 模型未严格输出 JSON 时保留原文摘要，不伪造结构化字段。
        return ArtCritiqueReport(
          summary: text,
          strengths: const [],
          problems: const [],
          suggestions: const [],
          modelId: connection.modelId,
          createdAt: DateTime.now(),
          sourcePrompt: prompt,
        );
      }
    } finally {
      await connection.close();
    }
  }
}

String artCritiqueRecordJson(ArtCritiqueReport report) =>
    jsonEncode(report.toJson());
