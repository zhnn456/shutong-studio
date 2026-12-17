// 职责: 验证 AI 深度文风画像的容错解析、编解码往返、样文截断与「画像过期」判定。
// 关联文件:
//   lib/shared/services/novel_style_ai_profile.dart
//   lib/shared/services/novel_style.dart（存档键）
// 遵循的 Rules:
//   .agents/rules/testing.md（纯函数直接 test，不启 widget）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/novel_style_ai_profile.dart';

void main() {
  group('parseStyleAiProfile', () {
    test('正常 JSON：八维与 extraBans 都读出来', () {
      final profile = parseStyleAiProfile(
        jsonEncode(<String, Object?>{
          'dims': <String, Object?>{
            'perspective': '第三人称限知，贴着主角走',
            'tone': '冷硬克制，不抒情',
            'rhetoric': '少比喻，多用白描',
            'dialogue': '短句交锋，话里有话',
            'sensory': '重气味与光线',
            'structure': '先给异常再倒推',
            'vocabulary': '市井口语为主',
            'chapterEnd': '收在动作上，不升华',
          },
          'extraBans': <String>['不由得', '深吸一口气'],
        }),
      );
      expect(profile, isNotNull);
      expect(profile!.dims.length, styleAiProfileDimKeys.length);
      expect(profile.dims['tone'], '冷硬克制，不抒情');
      expect(profile.extraBans, <String>['不由得', '深吸一口气']);
      // 没采纳前 supplement 为空，注入段不该凭空多出补充画像行。
      expect(profile.supplement, isEmpty);
    });

    test('```json 围栏与前后解释句都不影响解析', () {
      final profile = parseStyleAiProfile(
        '好的，这是我读出的画像：\n```json\n'
        '{"dims": {"tone": "阴郁"}, "extraBans": ["这一刻"]}\n``` '
        '如果还有别的需要我再看看。',
      );
      expect(profile, isNotNull);
      expect(profile!.dims, <String, String>{'tone': '阴郁'});
      expect(profile.extraBans, <String>['这一刻']);
    });

    test('坏 JSON / 没有对象体：返回 null 而不是抛异常', () {
      expect(parseStyleAiProfile(''), isNull);
      expect(parseStyleAiProfile('这段样文我读不出什么。'), isNull);
      expect(parseStyleAiProfile('{"dims": {"tone": '), isNull);
      expect(parseStyleAiProfile('[1, 2, 3]'), isNull);
    });

    test('缺字段只取有的；dims 类型不对就跳过', () {
      final partial = parseStyleAiProfile('{"dims": {"tone": "轻快", "nope": "多余字段"}}');
      expect(partial, isNotNull);
      expect(partial!.dims.keys, <String>['tone']);
      expect(partial.extraBans, isEmpty);
      // dims 不是对象、extraBans 不是数组：什么都拿不到，判为不可用。
      expect(parseStyleAiProfile('{"dims": "tone", "extraBans": "不由得"}'), isNull);
      // 数字也当字符串留着，别把信息丢了。
      expect(parseStyleAiProfile('{"dims": {"tone": 3}}')?.dims['tone'], '3');
    });

    test('chapter_end 与 chapterEnd 两种写法都认', () {
      expect(
        parseStyleAiProfile('{"dims": {"chapter_end": "悬念收束"}}')?.dims['chapterEnd'],
        '悬念收束',
      );
      expect(
        parseStyleAiProfile('{"dims": {"chapterEnd": "悬念收束"}}')?.dims['chapterEnd'],
        '悬念收束',
      );
    });

    test('extraBans 去重并截到上限', () {
      final many = List<String>.generate(
        styleAiProfileExtraBansMax + 5,
        (index) => '词$index',
      );
      final duplicated = parseStyleAiProfile(
        jsonEncode(<String, Object?>{
          'dims': <String, Object?>{'tone': 'x'},
          'extraBans': <String>['重复', '重复', '另一个'],
        }),
      );
      expect(duplicated?.extraBans, <String>['重复', '另一个']);
      final capped = parseStyleAiProfile(
        jsonEncode(<String, Object?>{'extraBans': many}),
      );
      expect(capped?.extraBans.length, styleAiProfileExtraBansMax);
    });
  });

  group('encode / decode 往返', () {
    test('采纳后的画像存进去能原样读出来', () {
      final at = DateTime(2026, 12, 17, 9, 30);
      final original = StyleAiProfile(
        dims: const <String, String>{'tone': '阴郁'},
        extraBans: const <String>['不由得'],
        supplement: '整体偏冷，句末多动作。',
        generatedAt: at,
        sampleCharCount: 1234,
      );
      final restored = decodeStyleAiProfile(encodeStyleAiProfile(original));
      expect(restored, isNotNull);
      expect(restored!.dims['tone'], '阴郁');
      expect(restored.extraBans, <String>['不由得']);
      expect(restored.supplement, '整体偏冷，句末多动作。');
      expect(restored.generatedAt, at);
      expect(restored.sampleCharCount, 1234);
    });

    test('空画像编码为 null；旧格式纯文本解码为 null', () {
      expect(encodeStyleAiProfile(null), isNull);
      expect(
        encodeStyleAiProfile(const StyleAiProfile(dims: {}, extraBans: [])),
        isNull,
      );
      expect(decodeStyleAiProfile('第三人称限知，冷硬克制'), isNull);
      expect(decodeStyleAiProfile(null), isNull);
      expect(decodeStyleAiProfile('   '), isNull);
      expect(decodeStyleAiProfile('{"dims": {}, "extraBans": []}'), isNull);
    });
  });

  group('样文截断与过期判定', () {
    test('超过上限切到上限，没超过只做 trim', () {
      final long = '文' * (styleAiProfileSampleMaxCharacters + 100);
      expect(
        clipStyleAiProfileSample(long).runes.length,
        styleAiProfileSampleMaxCharacters,
      );
      expect(clipStyleAiProfileSample('  短句  '), '短句');
    });

    test('字数基线按码点算，只去首尾空白', () {
      expect(styleProfileSampleBaseline(' 汉字 '), 2);
      expect(styleProfileSampleBaseline('汉 字'), 3); // 中间的空格照样占位
      expect(styleProfileSampleBaseline(''), 0);
    });

    test('相差三成以内不算过期，超过才算', () {
      final profile = StyleAiProfile(
        dims: const <String, String>{'tone': '阴郁'},
        extraBans: const <String>[],
        generatedAt: DateTime(2026, 12, 1),
        sampleCharCount: 1000,
      );
      expect(styleAiProfileLooksStale(profile, 1000), isFalse);
      expect(styleAiProfileLooksStale(profile, 1200), isFalse);
      expect(styleAiProfileLooksStale(profile, 800), isFalse);
      expect(styleAiProfileLooksStale(profile, 1400), isTrue);
      expect(styleAiProfileLooksStale(profile, 600), isTrue);
      // 没采纳过、或旧存档没记字数：不瞎提醒。
      expect(styleAiProfileLooksStale(null, 5000), isFalse);
      expect(
        styleAiProfileLooksStale(
          const StyleAiProfile(dims: {}, extraBans: []),
          5000,
        ),
        isFalse,
      );
      expect(styleAiProfileLooksStale(profile, 0), isFalse);
    });
  });
}
