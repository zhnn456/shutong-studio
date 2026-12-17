// 职责: 跨会话记忆检索 — 在当前作品内容库的历史聊天消息中按关键词检索其他会话片段，只读。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/ai/tools_memory.dart
//   lib/shared/services/ai/tools.dart

import 'package:drift/drift.dart';

import '../../database/novel_content_database.dart';

class CrossSessionMemoryHit {
  const CrossSessionMemoryHit({
    required this.sessionId,
    required this.messageId,
    required this.role,
    required this.excerpt,
    required this.createdAt,
    required this.matchedTerms,
  });

  final String sessionId;
  final String messageId;
  final String role;
  final String excerpt;
  final DateTime createdAt;
  final int matchedTerms;

  Map<String, dynamic> toJson() => {
    'session_id': sessionId,
    'message_id': messageId,
    'role': role,
    'excerpt': excerpt,
    'created_at': createdAt.toIso8601String(),
    'matched_terms': matchedTerms,
  };
}

/// 把查询拆成安全关键词（去掉 LIKE 通配符、去重、限长）。
List<String> memoryQueryTerms(String query) {
  final seen = <String>{};
  final terms = <String>[];
  for (final raw in query.toLowerCase().split(RegExp(r'\s+'))) {
    final term = raw.replaceAll(RegExp(r'[%_\\]'), '').trim();
    if (term.length < 2) continue;
    if (seen.add(term)) {
      terms.add(term.length > 32 ? term.substring(0, 32) : term);
    }
    if (terms.length >= 5) break;
  }
  return terms;
}

/// 取命中关键词附近的文本片段，保持长度可控。
String memoryExcerpt(String content, List<String> terms, {int radius = 48}) {
  final normalized = content.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return '';
  final lower = normalized.toLowerCase();
  var index = -1;
  for (final term in terms) {
    final found = lower.indexOf(term);
    if (found >= 0 && (index < 0 || found < index)) index = found;
  }
  if (index < 0 || normalized.length <= radius * 2) {
    return normalized.length <= 160
        ? normalized
        : '${normalized.substring(0, 160)}…';
  }
  final start = (index - radius).clamp(0, normalized.length);
  final end = (index + radius).clamp(0, normalized.length);
  return '${start > 0 ? '…' : ''}'
      '${normalized.substring(start, end)}'
      '${end < normalized.length ? '…' : ''}';
}

/// 在作品内容数据库中检索其他会话的历史消息；当前会话消息被排除。
Future<List<CrossSessionMemoryHit>> searchCrossSessionMemory(
  NovelContentDatabase database,
  String query, {
  required String currentSessionId,
  int limit = 8,
}) async {
  final terms = memoryQueryTerms(query);
  if (terms.isEmpty || limit <= 0) return const [];
  final matched = <String, ({AiChatMessage row, Set<String> terms})>{};
  for (final term in terms) {
    final pattern = '%$term%';
    final rows =
        await (database.select(database.aiChatMessages)
              ..where(
                (t) =>
                    t.sessionId.equals(currentSessionId).not() &
                    t.content.like(pattern) &
                    t.type.isNotValue('system_remind'),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
              ..limit(40))
            .get();
    for (final row in rows) {
      final content = row.content.trim();
      if (content.isEmpty || content.startsWith('<system-remind>')) continue;
      final existing = matched[row.id];
      if (existing == null) {
        matched[row.id] = (row: row, terms: {term});
      } else {
        existing.terms.add(term);
      }
    }
  }
  final hits = [
    for (final entry in matched.values)
      CrossSessionMemoryHit(
        sessionId: entry.row.sessionId,
        messageId: entry.row.id,
        role: entry.row.role,
        excerpt: memoryExcerpt(entry.row.content, terms),
        createdAt: entry.row.createdAt,
        matchedTerms: entry.terms.length,
      ),
  ];
  hits.sort((a, b) {
    final byTerms = b.matchedTerms.compareTo(a.matchedTerms);
    if (byTerms != 0) return byTerms;
    return b.createdAt.compareTo(a.createdAt);
  });
  return hits.take(limit).toList(growable: false);
}
