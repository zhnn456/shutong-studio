// 职责: 提示词 @ 智能引用的纯逻辑：候选过滤（已连接且激活）、按名称/标签/序号匹配、
//       Tab/回车补全、重名歧义跳过与提示、一键把正文素材名转为引用。
// 关联文件:
//   lib/shared/models/storyboard/prompt.dart
//   lib/shared/services/production/reference_guard.dart
//   lib/desktop/features/production/prompt_field.dart
//   lib/desktop/features/production/composer.dart
// 遵循的 Rules:
//   .agents/rules/directory-structure.md
//   .agents/rules/testing.md
import '../storyboard/prompt.dart' show StoryboardPrompt;

/// 一个可被 @ 引用的已连接素材。
class MentionCandidate {
  const MentionCandidate({
    required this.inputId,
    required this.label,
    required this.sequence,
    this.type,
    this.tags = const [],
    this.active = true,
  });

  final String inputId;
  final String label;

  /// 序号（从 1 开始），在提示词里可用 `@序号` 补全。
  final int sequence;
  final String? type;
  final List<String> tags;
  final bool active;
}

class MentionToken {
  const MentionToken({required this.start, required this.end, required this.query});
  final int start;
  final int end;
  final String query;
}

class MentionCompletion {
  const MentionCompletion({
    this.candidate,
    this.ambiguous = const [],
    this.replaceStart = 0,
    this.replaceEnd = 0,
    this.suggestions = const [],
  });

  final MentionCandidate? candidate;

  /// 重名歧义时同名的候选标签（或输入不完整时匹配到的多个同名标签）；非空时不要插入。
  final List<String> ambiguous;
  final int replaceStart;
  final int replaceEnd;
  final List<MentionCandidate> suggestions;

  bool get handled => candidate != null || ambiguous.isNotEmpty;
}

/// 只保留已连接且仍激活（未删除）的候选，并按序号排序。
List<MentionCandidate> activeMentionCandidates(
  Iterable<MentionCandidate> connected,
) =>
    connected
        .where((candidate) => candidate.active && candidate.label.trim().isNotEmpty)
        .toList()
      ..sort((a, b) {
        final bySeq = a.sequence.compareTo(b.sequence);
        if (bySeq != 0) return bySeq;
        final byLabel = a.label.compareTo(b.label);
        return byLabel != 0 ? byLabel : a.inputId.compareTo(b.inputId);
      });

/// 取出光标前正在输入的 `@查询`；没有则返回 null。
MentionToken? activeMentionToken(String text, int cursor) {
  if (cursor <= 0 || cursor > text.length) return null;
  var start = cursor - 1;
  while (start >= 0 && text[start] != '@') {
    final code = text.codeUnitAt(start);
    if (code == 0x20 || code == 0x0a || code == 0x0d || code == 0x09 || text[start] == '＠') {
      return null;
    }
    start--;
  }
  if (start < 0 || text[start] != '@') return null;
  return MentionToken(
    start: start,
    end: cursor,
    query: text.substring(start + 1, cursor).trim(),
  );
}

List<MentionCandidate> matchMentionCandidates(
  List<MentionCandidate> active,
  String query,
) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return active;
  bool matches(MentionCandidate candidate) {
    if (candidate.label.toLowerCase().contains(normalized)) return true;
    if (candidate.sequence.toString() == normalized) return true;
    if (candidate.sequence.toString().startsWith(normalized)) return true;
    for (final tag in candidate.tags) {
      if (tag.toLowerCase().contains(normalized)) return true;
    }
    return false;
  }

  final matched = active.where(matches).toList();
  if (matched.isEmpty) return const [];
  matched.sort((a, b) {
    final seqA = a.sequence.toString();
    final seqB = b.sequence.toString();
    final exactSeqA = seqA == normalized ? 0 : 1;
    final exactSeqB = seqB == normalized ? 0 : 1;
    if (exactSeqA != exactSeqB) return exactSeqA - exactSeqB;
    final bySeq = a.sequence.compareTo(b.sequence);
    if (bySeq != 0) return bySeq;
    final byLabel = a.label.compareTo(b.label);
    return byLabel != 0 ? byLabel : a.inputId.compareTo(b.inputId);
  });
  return matched;
}

/// Tab / 回车补全：名称、标签、序号均可匹配；多个候选同名时跳过插入并返回歧义标签。
MentionCompletion completeMention({
  required String text,
  required int cursor,
  required List<MentionCandidate> connected,
  bool next = false,
}) {
  final token = activeMentionToken(text, cursor);
  if (token == null) return const MentionCompletion();
  final active = activeMentionCandidates(connected);
  final matched = matchMentionCandidates(active, token.query);
  if (matched.isEmpty) {
    return MentionCompletion(replaceStart: token.start, replaceEnd: token.end);
  }
  // 同名歧义：多个候选共享同一名称时无法确定引用对象，跳过并让界面提示。
  final exact = matched
      .where(
        (candidate) =>
            candidate.label.toLowerCase() == token.query.toLowerCase() ||
            candidate.sequence.toString() == token.query,
      )
      .toList();
  final pool = exact.isNotEmpty ? exact : matched;
  final labels = pool.map((candidate) => candidate.label).toSet();
  if (labels.length == 1 && pool.length > 1) {
    return MentionCompletion(
      ambiguous: pool.map((candidate) => candidate.label).toList()..sort(),
      replaceStart: token.start,
      replaceEnd: token.end,
      suggestions: matched,
    );
  }
  final candidate = next && pool.length > 1 ? pool[1] : pool.first;
  return MentionCompletion(
    candidate: candidate,
    replaceStart: token.start,
    replaceEnd: token.end,
    suggestions: matched,
  );
}

/// 一键引用全文：把正文里出现的已连接素材名（或 `@名称`）替换为引用标记。
/// 同名候选存在歧义时跳过该名称并记录在 [ambiguous] 中。
({String text, int converted, List<String> ambiguous})
convertMentionLabelsToReferences({
  required String source,
  required List<MentionCandidate> connected,
}) {
  final active = activeMentionCandidates(connected);
  if (source.isEmpty || active.isEmpty) {
    return (text: source, converted: 0, ambiguous: const []);
  }
  final byLabel = <String, List<MentionCandidate>>{};
  for (final candidate in active) {
    (byLabel[candidate.label] ??= []).add(candidate);
  }
  final unambiguous = <String, MentionCandidate>{};
  final ambiguous = <String>[];
  for (final entry in byLabel.entries) {
    if (entry.value.length > 1) {
      ambiguous.add(entry.key);
    } else {
      unambiguous[entry.key] = entry.value.single;
    }
  }
  final names = unambiguous.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final pattern = names.isEmpty
      ? null
      : RegExp('@?(${names.map(RegExp.escape).join('|')})');
  var converted = 0;
  final output = StringBuffer();
  final parsed = StoryboardPrompt.parse(source);
  for (final part in parsed.parts) {
    if (part.isReference) {
      output.write(part.text);
      continue;
    }
    var text = part.text;
    if (pattern != null) {
      text = text.replaceAllMapped(pattern, (match) {
        final name = match.group(1)!;
        final candidate = unambiguous[name]!;
        converted++;
        return StoryboardPrompt.reference(candidate.inputId, candidate.label);
      });
    }
    output.write(text);
  }
  final presentAmbiguous = [
    for (final name in ambiguous)
      if (source.contains(name)) name,
  ]..sort();
  return (
    text: output.toString(),
    converted: converted,
    ambiguous: presentAmbiguous,
  );
}
