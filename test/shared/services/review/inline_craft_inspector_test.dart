import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/screenplay_element.dart';
import 'package:reveric/shared/services/review/inline_craft_inspector.dart';

void main() {
  test('flags overly long short-drama dialogue', () {
    const shortLine = ScreenplayElement(
      type: ScreenplayElementType.dialogue,
      text: '六百块年终奖，明天别来了。',
    );
    const longLine = ScreenplayElement(
      type: ScreenplayElementType.dialogue,
      text: '你在公司干了三年，今年年终奖就这六百块，嫌少的话明天可以不用来了，外面大把年轻人等着接你的位置。',
    );

    expect(inspectScreenplayElement(shortLine), isNull);
    final issue = inspectScreenplayElement(longLine);
    expect(issue, isNotNull);
    expect(issue!.code, 'dialogue_too_long');
    expect(issue.severity, InlineCraftSeverity.warning);
  });

  test('flags unfilmable internal state and quoted dialogue in action', () {
    const mindAction = ScreenplayElement(
      type: ScreenplayElementType.action,
      text: '苏晚推门进来，心里其实非常慌张。',
    );
    const quotedAction = ScreenplayElement(
      type: ScreenplayElementType.action,
      text: '林默冷笑一声：“这笔账今天算清。”',
    );
    const cleanAction = ScreenplayElement(
      type: ScreenplayElementType.action,
      text: '苏晚推门进来，指尖攥紧文件夹。',
    );

    expect(inspectScreenplayElement(cleanAction), isNull);
    expect(inspectScreenplayElement(mindAction)?.code, 'unfilmable_internal');
    expect(inspectScreenplayElement(quotedAction)?.code, 'dialogue_in_action');
  });
}
