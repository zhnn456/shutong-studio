// 职责: 验证 @ 智能引用的候选过滤、名称/标签/序号匹配、Tab/回车补全、重名歧义与一键引用正文。
// 关联文件: lib/shared/models/production/prompt_mentions.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/prompt_mentions.dart';
import 'package:reveric/shared/models/storyboard/prompt.dart';

const _candidates = [
  MentionCandidate(
    inputId: 'in-hero',
    label: '主角',
    sequence: 1,
    type: 'image',
    tags: ['character', '角色'],
  ),
  MentionCandidate(
    inputId: 'in-scene',
    label: '雨夜街口',
    sequence: 2,
    type: 'image',
    tags: ['scene', '场景'],
  ),
  MentionCandidate(
    inputId: 'in-deleted',
    label: '已删素材',
    sequence: 3,
    active: false,
  ),
];

void main() {
  test('filters inactive candidates and sorts by sequence', () {
    final active = activeMentionCandidates(_candidates);

    expect(active.map((c) => c.inputId), ['in-hero', 'in-scene']);
  });

  test('parses active @ token and matches label, tag and sequence', () {
    final token = activeMentionToken('镜头里 @主', 6);
    expect(token, isNotNull);
    expect(token!.query, '主');
    expect(activeMentionToken('no mention', 10), isNull);

    final active = activeMentionCandidates(_candidates);
    expect(
      matchMentionCandidates(active, '雨夜').map((c) => c.inputId),
      ['in-scene'],
    );
    expect(
      matchMentionCandidates(active, '2').map((c) => c.inputId),
      ['in-scene'],
    );
    expect(
      matchMentionCandidates(active, '角色').map((c) => c.inputId),
      ['in-hero'],
    );
  });

  test('completes by name and picks second suggestion on Tab', () {
    final active = activeMentionCandidates(_candidates);
    final byName = completeMention(
      text: '雨夜 @主',
      cursor: 5,
      connected: active,
    );
    expect(byName.candidate?.inputId, 'in-hero');
    expect(byName.replaceStart, 3);
    expect(byName.replaceEnd, 5);

    final bySequence = completeMention(
      text: '@2',
      cursor: 2,
      connected: active,
    );
    expect(bySequence.candidate?.inputId, 'in-scene');

    final next = completeMention(
      text: '@',
      cursor: 1,
      connected: active,
      next: true,
    );
    expect(next.candidate?.inputId, 'in-scene');
  });

  test('skips insertion and reports ambiguity for duplicate names', () {
    final connected = activeMentionCandidates([
      const MentionCandidate(inputId: 'a', label: '主角', sequence: 1),
      const MentionCandidate(inputId: 'b', label: '主角', sequence: 2),
    ]);
    final result = completeMention(text: '看 @主角', cursor: 5, connected: connected);
    expect(result.candidate, isNull);
    expect(result.ambiguous, ['主角', '主角']);
    expect(result.handled, isTrue);
  });

  test('one-click converts mentioned names to references and skips duplicates', () {
    final result = convertMentionLabelsToReferences(
      source: '主角走进@雨夜街口，背景是雨夜街口；另一个主角出现。',
      connected: [
        ..._candidates,
        const MentionCandidate(inputId: 'dup', label: '主角', sequence: 9),
      ],
    );
    // 重名的「主角」跳过不转换，「雨夜街口」正常转换两处。
    expect(result.converted, 2);
    expect(result.ambiguous, contains('主角'));
    expect(result.text.contains('主角走进'), isTrue);

    final single = convertMentionLabelsToReferences(
      source: '主角走进雨夜街口，@雨夜街口 还有灯光。',
      connected: _candidates,
    );
    expect(single.converted, 3);
    expect(single.ambiguous, isEmpty);
    final parsed = StoryboardPrompt.parse(single.text);
    expect(parsed.parts.where((part) => part.isReference).length, 3);
    expect(single.text.contains('@'), isFalse);
  });
}
