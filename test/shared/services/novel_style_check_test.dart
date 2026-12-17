// 职责: 写后文风体检的五维评分、分档、口癖豁免与段落定位测试。
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/novel_style_analyzer.dart';
import 'package:reveric/shared/services/novel_style_check.dart';

const _sample = '''
宋慈把供词读了一遍，指尖在“三更”上停了停。
“尸体何时发现的？”
“四更天。”
报案人说睡得很沉。宋慈合上卷宗，没有说话。屋里静了片刻，只有炭盆哔剥一声。
次日他先去茶肆，掌柜的说那晚有人来打过水。更夫支吾半天，说三更时确实看见后院有灯笼。
''';

const _aiFlavoredProse = '''
夜色沉了下来，书房里的烛火在窗纸上投下摇曳的影子，仿佛连空气都凝固了。宋慈坐在案前，心中不禁涌起一股难以名状的寒意，他缓缓抬起头，嘴角勾起一抹意味深长的弧度，深吸一口气，仿佛在诉说着什么不为人知的秘密。
这不是一个简单的案子，而是一场精心策划的阴谋，与其说刘太丞是自尽，不如说是有人借刀杀人，命运的齿轮在这一刻开始转动。
他站起身来，在书房里来回踱步，脑海中不断闪过往日的种种线索，每一个细节都像是拼图的一块，等待着被重新组合，也许这就是真相的重量吧。
''';

void main() {
  test('empty prose and too-short sample are reported without scoring', () {
    final profile = analyzeStyleSample(_sample);
    expect(
      runStyleCheck(profile: profile, chapterText: '   ').proseEmpty,
      isTrue,
    );
    final weak = runStyleCheck(
      profile: analyzeStyleSample('灯下问案。'),
      chapterText: _aiFlavoredProse,
    );
    expect(weak.sampleTooShort, isTrue);
    expect(weak.hasScore, isFalse);
  });

  test('sample-like prose scores close band; ai-flavored prose scores far', () {
    final profile = analyzeStyleSample(
      _sample,
    ); // usable tier requires >=300 chars
    final usableProfile = analyzeStyleSample((_sample + '\n') * 12);
    expect(usableProfile.injectable, isTrue);
    expect(profile.metrics.charCount, lessThan(300));

    final similar = runStyleCheck(
      profile: usableProfile,
      chapterText: (_sample + '\n') * 12,
    );
    expect(similar.hasScore, isTrue);
    expect(similar.score, greaterThanOrEqualTo(90));
    expect(similar.band, StyleCheckBand.close);
    expect(
      similar.findings.where((f) => f.severity == StyleFindingSeverity.major),
      isEmpty,
    );

    final offStyle = runStyleCheck(
      profile: usableProfile,
      chapterText: _aiFlavoredProse * 6,
    );
    expect(offStyle.band, isNot(StyleCheckBand.close));
    expect(offStyle.score, lessThan(similar.score!));
    final flavor = offStyle.findings.where(
      (f) => f.kind == StyleFindingKind.flavorPhrase,
    );
    expect(flavor, isNotEmpty);
    expect(flavor.first.paragraphIndex, greaterThan(0));
  });

  test('quirk exemption: phrase frequent in sample never flagged in prose', () {
    final sample = '他深吸一口气，推门进去。' * 60;
    final profile = analyzeStyleSample(sample);
    expect(profile.exemptPhrases, contains('深吸一口气'));
    final prose = '他又深吸一口气，关上了门。' * 40;
    final result = runStyleCheck(profile: profile, chapterText: prose);
    expect(
      result.findings.any(
        (f) => f.kind == StyleFindingKind.flavorPhrase && f.phrase == '深吸一口气',
      ),
      isFalse,
    );
  });

  test('dimension weights sum to 100 and scores never exceed weight', () {
    expect(
      styleCheckDimensionWeights.values.fold<int>(0, (a, b) => a + b),
      100,
    );
    final result = runStyleCheck(
      profile: analyzeStyleSample((_sample + '\n') * 12),
      chapterText: _aiFlavoredProse * 6,
    );
    for (final d in result.dimensions) {
      expect(d.score, lessThanOrEqualTo(d.weight.toDouble()));
      expect(d.score, greaterThanOrEqualTo(0));
      expect(d.deviation, inInclusiveRange(0.0, 1.0));
    }
  });
}
