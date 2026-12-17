// 职责: 文风统计服务的分档、指标、口癖豁免与注入段渲染测试。
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/novel_style_analyzer.dart';

void main() {
  group('analyzeStyleSample', () {
    test('empty and short samples are tooShort and not injectable', () {
      expect(analyzeStyleSample('').tier, StyleConfidenceTier.tooShort);
      expect(analyzeStyleSample('灯下问案。').injectable, isFalse);
      expect(renderStyleInjection(analyzeStyleSample('短句。')), isEmpty);
    });

    test('tier boundaries follow usable/strong thresholds', () {
      final usable = analyzeStyleSample('案。' * 150); // 300 chars
      expect(usable.tier, StyleConfidenceTier.usable);
      final strong = analyzeStyleSample('案。' * 1000); // 2000 chars
      expect(strong.tier, StyleConfidenceTier.strong);
    });

    test('metrics capture sentence rhythm, dialogue ratio and quote style', () {
      const sample = '宋慈收了卷宗。\n\n“尸体何时发现的？”\n“四更。”\n\n他回到廊下，炭盆哔剥响了一声，屋里很静。';
      final profile = analyzeStyleSample(sample);
      expect(profile.metrics.charCount, greaterThan(0));
      expect(profile.metrics.dialogueCharRatio, greaterThan(0));
      expect(
        profile.metrics.quotePreference,
        StyleQuotePreference.curly,
      ); // “” 引号
      expect(profile.metrics.shortSentenceRatio, greaterThan(0.3));
    });

    test('high-risk phrase appearing twice becomes exempt quirk, zero appears in avoid list', () {
      final repeated = analyzeStyleSample('他沉吟片刻，又沉吟片刻。' * 100);
      final text = '他沉吟片刻，又沉吟片刻。' * 100;
      final profile = analyzeStyleSample(
        text.length > 40 ? '仿佛他来了。仿佛你又走了。' + text : text,
      );
      expect(repeated.exemptPhrases, isEmpty);
      expect(profile.exemptPhrases.contains('仿佛'), isTrue);
      expect(profile.avoidPhrases.contains('仿佛'), isFalse);
      // 样文没出现的高危词进入避用清单。
      final clean = analyzeStyleSample('他验了尸。记录在册。他验了尸。记录在册。' * 60);
      expect(clean.avoidPhrases, contains('仿佛'));
    });
  });

  group('renderStyleInjection', () {
    test('renders structured lines and respects character budget', () {
      final long = List.generate(
        400,
        (i) => '第${i}句稍长的叙述，灯花爆了一下，宋慈没有抬头。',
      ).join('\n');
      final section = renderStyleInjection(analyzeStyleSample(long));
      expect(section, startsWith('## 文风'));
      expect(section, contains('尽量避用'));
      expect(section.length, lessThanOrEqualTo(styleInjectionMaxCharacters));
    });
  });
}
