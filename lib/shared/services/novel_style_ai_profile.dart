// 职责: AI 深度文风画像 —— 把样文交给模型做一次「结构化读文风」，容错解析并编码为可注入文本。
// 关联文件:
//   lib/shared/services/ai/chat.dart
//   lib/shared/services/novel_style.dart
//   lib/shared/services/novel_style_analyzer.dart
//   lib/desktop/widgets/workspace/style_sample_dialog.dart
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart
//   assets/translations/zh-CN/workspace.json
//   assets/translations/en/workspace.json
// 遵循的 Rules:
//   .agents/rules/ai-calling.md（一次性结构化输出直接走 chatCompletionDetached，不套 Agent）
//   .agents/rules/error-handling.md（类型化异常，UI 侧决定展示文案）
import 'dart:async';
import 'dart:convert';

import '../models/ai_chat_models.dart';
import 'ai/chat.dart';

/// 送给模型的样文上限：比本地分析的 8000 字窄一半，省 token 也够模型读出腔调。
const int styleAiProfileSampleMaxCharacters = 6000;

/// 画像八个维度，顺序即 UI 展示顺序；模型回 camelCase 或 chapter_end 这种下划线写法都认。
const List<String> styleAiProfileDimKeys = <String>[
  'perspective',
  'tone',
  'rhetoric',
  'dialogue',
  'sensory',
  'structure',
  'vocabulary',
  'chapterEnd',
];

/// 采纳进注入的额外避用词上限：再多模型就开始为了绕词而扭曲句子。
const int styleAiProfileExtraBansMax = 10;

/// 样文字数与存档相差超过这个比例，就提醒作者画像可能过期。
const double styleAiProfileStaleRatio = 0.3;

/// 样文字数口径：画像存档与过期判断都用码点数，别一会儿 UTF-16 一会儿字符。
int styleProfileSampleBaseline(String sample) => sample.trim().runes.length;

/// 存档画像是否相对当前样文过期（按 [styleAiProfileStaleRatio] 的±三成判断）。
///
/// 只提醒、不拦人：模型读的是当时那份样文，样文大改后画像确实会失真，
/// 但作者也可能只是补了两个字的标点，所以强制重生成只会烦人。
bool styleAiProfileLooksStale(StyleAiProfile? profile, int sampleCharCount) {
  final recorded = profile?.sampleCharCount ?? 0;
  if (profile == null || recorded <= 0 || sampleCharCount <= 0) {
    return false;
  }
  final delta = (sampleCharCount - recorded).abs();
  return delta > recorded * styleAiProfileStaleRatio;
}

/// 一次深度画像的结果。
///
/// [dims] 只保留 [styleAiProfileDimKeys] 里出现且非空的维度；
/// [extraBans] 已去重并截到 [styleAiProfileExtraBansMax]；
/// [supplement] 是采纳时按当前界面语言渲染好的「补充画像」行，注入阶段直接取用，
/// 这样写章 prompt 不必再依赖 BuildContext。
class StyleAiProfile {
  const StyleAiProfile({
    required this.dims,
    required this.extraBans,
    this.supplement = '',
    this.generatedAt,
    this.sampleCharCount = 0,
  });

  final Map<String, String> dims;
  final List<String> extraBans;
  final String supplement;
  final DateTime? generatedAt;

  /// 生成画像时喂给模型的样文字数，用来判断样文后来改了多少。
  final int sampleCharCount;

  bool get isEmpty => dims.isEmpty && extraBans.isEmpty;

  StyleAiProfile copyWith({
    String? supplement,
    DateTime? generatedAt,
    int? sampleCharCount,
  }) {
    return StyleAiProfile(
      dims: dims,
      extraBans: extraBans,
      supplement: supplement ?? this.supplement,
      generatedAt: generatedAt ?? this.generatedAt,
      sampleCharCount: sampleCharCount ?? this.sampleCharCount,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'dims': dims,
      'extraBans': extraBans,
      if (supplement.isNotEmpty) 'supplement': supplement,
      if (generatedAt != null) 'at': generatedAt!.toIso8601String(),
      if (sampleCharCount > 0) 'chars': sampleCharCount,
    };
  }
}

/// 画像不可用：模型未配置 / 返回内容解析不出任何维度。
class StyleProfileUnavailableException implements Exception {
  const StyleProfileUnavailableException(this.reason);

  /// `'client'` 表示没有可用的 AI 服务；`'parse'` 表示返回内容读不出画像。
  final String reason;

  @override
  String toString() => 'StyleProfileUnavailableException($reason)';
}

/// 请求本身失败（网络、超时、空响应）。
class StyleProfileRequestException implements Exception {
  const StyleProfileRequestException(this.cause);

  final Object cause;

  @override
  String toString() => 'StyleProfileRequestException: $cause';
}

/// 截断样文并保留整字：超上限时切到 [styleAiProfileSampleMaxCharacters]。
String clipStyleAiProfileSample(String sample) {
  final trimmed = sample.trim();
  if (trimmed.length <= styleAiProfileSampleMaxCharacters) {
    return trimmed;
  }
  return trimmed.substring(0, styleAiProfileSampleMaxCharacters);
}

/// 从模型返回的文本里抠出 JSON 对象。
///
/// 只依赖「第一个 `{` 到最后一个 `}`」，因此 ```json 围栏、前后解释句都不影响解析。
String? _extractJsonObject(String raw) {
  final start = raw.indexOf('{');
  final end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) {
    return null;
  }
  return raw.substring(start, end + 1);
}

/// chapterEnd → chapter_end：提示词按作者习惯写下划线，模型两种都回，读的时候都认。
String _snakeCase(String key) {
  final buffer = StringBuffer();
  for (final unit in key.codeUnits) {
    final char = String.fromCharCode(unit);
    final upper = char.toUpperCase();
    if (upper != char.toLowerCase() && char == upper) {
      buffer.write('_${upper.toLowerCase()}');
    } else {
      buffer.write(char);
    }
  }
  return buffer.toString();
}

/// 把模型给的维度值收敛成一行短句：数字也当字符串留着，别丢信息。
String _dimValueText(Object? value) {
  if (value is String) {
    return value.trim();
  }
  if (value is num) {
    return value.toString();
  }
  if (value is bool) {
    return value ? 'yes' : 'no';
  }
  return '';
}

/// 纯解析：模型原始输出 → [StyleAiProfile]。解析不出任何内容时返回 null。
///
/// 容错点：外层非 JSON 文本、```json 围栏、dims 缺字段/多字段、
/// extraBans 不是数组或含非字符串项 —— 全部跳过而不是整体失败。
StyleAiProfile? parseStyleAiProfile(String raw) {
  final jsonText = _extractJsonObject(raw);
  if (jsonText == null) {
    return null;
  }
  Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) {
    return null;
  }

  final dims = <String, String>{};
  final rawDims = decoded['dims'];
  if (rawDims is Map) {
    for (final key in styleAiProfileDimKeys) {
      // 提示词里写的是 chapter_end 这种下划线名，模型也常回 chapterEnd，两种都认。
      final value = _dimValueText(
        rawDims[key] ?? rawDims[_snakeCase(key)],
      );
      if (value.isNotEmpty) {
        dims[key] = value;
      }
    }
  }

  final bans = <String>[];
  final seen = <String>{};
  final rawBans = decoded['extraBans'];
  if (rawBans is List) {
    for (final item in rawBans) {
      final phrase = _dimValueText(item);
      if (phrase.isEmpty || !seen.add(phrase)) {
        continue;
      }
      bans.add(phrase);
      if (bans.length >= styleAiProfileExtraBansMax) {
        break;
      }
    }
  }

  if (dims.isEmpty && bans.isEmpty) {
    return null;
  }
  return StyleAiProfile(dims: dims, extraBans: bans);
}

/// 落库编码；空画像返回 null，让调用方直接删键而不是存个空壳。
String? encodeStyleAiProfile(StyleAiProfile? profile) {
  if (profile == null || profile.isEmpty) {
    return null;
  }
  return jsonEncode(profile.toJson());
}

/// 读库解码：坏 JSON、空对象、旧格式一律当作「没有画像」。
StyleAiProfile? decodeStyleAiProfile(String? stored) {
  if (stored == null) {
    return null;
  }
  final text = stored.trim();
  if (text.isEmpty) {
    return null;
  }
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) {
    return null;
  }
  final profile = parseStyleAiProfile(text);
  if (profile == null) {
    return null;
  }
  Object? at;
  try {
    at = decoded['at'];
  } on Object {
    at = null;
  }
  final supplement = _dimValueText(decoded['supplement']);
  final storedChars = decoded['chars'];
  return profile.copyWith(
    supplement: supplement,
    generatedAt: at is String ? DateTime.tryParse(at) : null,
    sampleCharCount: storedChars is num ? storedChars.round() : 0,
  );
}

/// 调一次模型做深度画像。[systemPrompt] / [userPrompt] 由 UI 侧用 LocaleKeys 组装后传入
/// （服务层拿不到 BuildContext，提示词必须走 i18n）。
///
/// [sampleCharCount] 记下这次读了多少样文，UI 拿它判断「样文后来大改过，画像该重跑了」。
///
/// 复用调用方持有的 [AiClient]：它由 provider 管理生命周期，这里**不能** dispose。
Future<StyleAiProfile> requestStyleAiProfile({
  required AiClient aiClient,
  required String systemPrompt,
  required String userPrompt,
  int? sampleCharCount,
  Duration timeout = const Duration(minutes: 2),
}) async {
  final String content;
  try {
    content = await aiClient.chatCompletionDetached(
      <AiMessage>[
        AiMessage.system(id: 'style-profile-system', content: systemPrompt),
        AiMessage.user(id: 'style-profile-user', content: userPrompt),
      ],
      timeout: timeout,
    );
  } on TimeoutException {
    rethrow;
  } on Object catch (error) {
    throw StyleProfileRequestException(error);
  }
  final profile = parseStyleAiProfile(content);
  if (profile == null) {
    throw const StyleProfileUnavailableException('parse');
  }
  return profile.copyWith(
    generatedAt: DateTime.now(),
    sampleCharCount: sampleCharCount,
  );
}
