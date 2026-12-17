// 职责: SearchMemory 工具 — 只读检索当前作品内其他会话的历史对话，回忆用户跨会话约定。
// 关联文件:
//   lib/shared/services/ai/tools.dart (part)
//   lib/shared/services/ai/cross_session_memory.dart
//   lib/shared/models/tool_receipt.dart

part of 'tools.dart';

const String memorySearchToolName = 'SearchMemory';

const String _memorySearchToolDescription = '''
在当前作品的历史聊天会话中检索相关消息（只读）。当用户提到之前聊过的设定、决定或偏好，而当前会话没有记录时，用它按关键词召回；返回命中的会话 id、消息 id、摘要片段与时间。不要用它检索当前会话——当前对话历史已在上下文中。''';

const Map<String, dynamic> _memorySearchToolInputSchema = {
  'type': 'object',
  'properties': {
    'query': {
      'type': 'string',
      'description': '要检索的关键词（空格分隔多个词，2 个字符以上）。',
    },
    'limit': {
      'type': 'integer',
      'minimum': 1,
      'maximum': 20,
      'description': '最多返回条数，默认 8。',
    },
  },
  'required': ['query'],
  'additionalProperties': false,
};

mixin _AiToolManagerMemoryMixin on _AiToolManagerBase {
  Future<Map<String, dynamic>> _searchCrossSessionMemoryTool(
    Map<String, dynamic> input,
  ) async {
    final query = (input['query'] as String? ?? '').trim();
    if (query.isEmpty) {
      return {
        'ok': false,
        'error': 'query is required.',
        'error_code': ToolErrorCode.invalid_argument.name,
      };
    }
    final rawLimit = input['limit'];
    final limit = rawLimit is int ? rawLimit.clamp(1, 20) : 8;
    final context = _currentToolExecutionContext;
    final currentSessionId =
        context?.sourceSessionId ?? context?.sessionId ?? sessionId ?? '';
    final hits = await searchCrossSessionMemory(
      _contentService.database,
      query,
      currentSessionId: currentSessionId,
      limit: limit,
    );
    return ToolReceipt(
      action: 'memory.search',
      status: ToolReceiptStatus.ok,
      target: 'sessions:other',
      changed: [for (final hit in hits) hit.messageId],
      message: hits.isEmpty
          ? 'No matching messages in other sessions.'
          : 'Found ${hits.length} matching messages in other sessions.',
    ).attachTo({
      'ok': true,
      'type': 'memory_search',
      'query': query,
      'read_only': true,
      'hits': [for (final hit in hits) hit.toJson()],
    });
  }
}
