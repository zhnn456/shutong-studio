// 职责: AgentSkill 工具定义 — 按技能名称加载 Agent 技能完整指令，或只读检索全库技能。
// 关联文件:
//   lib/shared/services/ai/tools.dart (part)
//   lib/shared/models/agent_skill.dart

part of 'tools.dart';

const String skillToolName = 'AgentSkill';

const String _skillToolDescription = '''
按名称加载技能完整指令。开始任务前，检查 <available_agent_skills> 中的 <when_to_use>；若有明确匹配当前任务或子任务的技能，先加载并遵循其指令，再执行对应工作。多个技能分别覆盖不同任务环节时，按需加载；没有匹配技能时直接执行任务。

需要依据技能确定路径、参数或操作步骤时，等待技能返回后再生成相关调用，不与本次技能加载放在同一批调用中。互不依赖的调用可以并行。

同一次 Agent 运行中，每个技能最多加载一次。若当前上下文已有同名 <agent_skill> 的 <instructions>，直接遵循已有指令，不要重复加载。

也可以只传 query 只读检索整个技能库（包含当前未启用/禁用的技能），只返回名称、描述与匹配片段，不会启用或执行技能。''';

const Map<String, dynamic> _skillToolInputSchema = {
  'type': 'object',
  'properties': {
    'name': {
      'type': 'string',
      'description':
          '要加载的技能名称，须与可用列表中 <name> 一致。该名称若已在当前上下文中出现完整 instructions，不要再次调用本工具。与 query 二选一。',
    },
    'query': {
      'type': 'string',
      'description': '只读检索技能库的关键词；只返回匹配技能摘要，不加载完整指令、不启用技能。与 name 二选一。',
    },
  },
  'additionalProperties': false,
};

Future<Map<String, dynamic>> handleAgentSkillTool(
  Map<String, dynamic> input,
  SkillLoaderCallback? skillLoader, {
  List<String> availableNames = const <String>[],
  SkillSearchCallback? skillSearcher,
}) async {
  final query = (input['query'] as String? ?? '').trim();
  final name = agentSkillNameFromInput(input);
  if (name.isEmpty && query.isNotEmpty) {
    if (skillSearcher == null) {
      return <String, dynamic>{
        'ok': false,
        'error': 'AgentSkill search is not initialized',
        'error_code': ToolErrorCode.unavailable.name,
      };
    }
    final results = await skillSearcher(query);
    return <String, dynamic>{
      'ok': true,
      'type': 'skill_search',
      'query': query,
      'read_only': true,
      'results': results,
      'hint':
          'Search is read-only and includes disabled skills. Call AgentSkill with name to load one for execution.',
    };
  }
  if (name.isEmpty) {
    return <String, dynamic>{
      'ok': false,
      'error': 'name or query is required',
      'error_code': ToolErrorCode.invalid_argument.name,
    };
  }
  if (skillLoader == null) {
    return <String, dynamic>{
      'ok': false,
      'error': 'AgentSkill tool not initialized',
      'error_code': ToolErrorCode.unavailable.name,
    };
  }
  final loaded = await skillLoader(name);
  if (loaded == null) {
    return <String, dynamic>{
      'ok': false,
      'error': 'AgentSkill "$name" not found or not enabled',
      'error_code': ToolErrorCode.not_found.name,
      'available_agent_skill_names': availableNames,
      'hint': availableNames.isEmpty
          ? 'Use an exact <name> from available_agent_skills.'
          : 'Use one of the available_agent_skill_names exactly.',
    };
  }
  return <String, dynamic>{
    'ok': true,
    'content': buildAgentSkillBlock(
      name,
      instructions: loaded.instructions,
      references: loaded.references,
    ),
  };
}
