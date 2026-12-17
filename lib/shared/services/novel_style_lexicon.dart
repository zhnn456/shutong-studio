// 职责: 中文「AI 味」文风规则库 — 按填充词/情绪套话/模板句式/段末升华/总结连接五类提供词表与正则，供文风统计与写后体检查表。
// 关联文件:
//   lib/shared/services/novel_style_analyzer.dart
//   lib/shared/services/novel_style_check.dart
//   lib/shared/services/novel_style.dart
// 说明: 词表为自研整理，规则组织方式参考 devswha/patina（MIT）的“触发词+排除条件”思路，
//   未复制其代码与文案；已在 THIRD_PARTY_NOTICES.md 登记。

/// AI 味规则的分类，界面按分类做本地化标题。
enum StyleFlavorCategory {
  /// 冗余填充词（不禁、不由得…）。
  filler,

  /// 情绪套话（心中一紧、嘴角勾起…）。
  emotionCliche,

  /// 模板句式（不是…而是…、仿佛…一般…）。
  templatePattern,

  /// 段末升华（也许这就是…、从这一刻起…）。
  endingSublimation,

  /// 总结连接（总而言之、换句话说…）。
  summaryConnector,
}

/// 单条 AI 味规则：展示名 + 匹配正则 + 分类。
class StyleFlavorRule {
  const StyleFlavorRule({
    required this.id,
    required this.category,
    required this.pattern,
  });

  /// 稳定标识，界面据此取本地化文案；不进正则。
  final String id;
  final StyleFlavorCategory category;
  final RegExp pattern;

  int countIn(String text) => pattern.allMatches(text).length;
}

/// 完整规则表。中文类词组直接用字面匹配，句式类用正则。
final List<StyleFlavorRule> styleFlavorRules = <StyleFlavorRule>[
  // ── 填充词 ──
  StyleFlavorRule(id: '不禁', category: StyleFlavorCategory.filler, pattern: RegExp('不禁')),
  StyleFlavorRule(id: '不由得', category: StyleFlavorCategory.filler, pattern: RegExp('不由得')),
  StyleFlavorRule(id: '不由自主', category: StyleFlavorCategory.filler, pattern: RegExp('不由自主')),
  StyleFlavorRule(id: '下意识地', category: StyleFlavorCategory.filler, pattern: RegExp('下意识地')),
  StyleFlavorRule(id: '缓缓地', category: StyleFlavorCategory.filler, pattern: RegExp('缓缓地')),
  StyleFlavorRule(id: '微微', category: StyleFlavorCategory.filler, pattern: RegExp('微微')),
  StyleFlavorRule(id: '轻轻', category: StyleFlavorCategory.filler, pattern: RegExp('轻轻')),

  // ── 情绪套话 ──
  StyleFlavorRule(id: '心中一紧', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('心中一紧')),
  StyleFlavorRule(id: '心中一动', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('心中一动')),
  StyleFlavorRule(id: '心中涌起', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('心中[^，。]{0,3}涌起')),
  StyleFlavorRule(id: '涌起一股', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('涌起一股')),
  StyleFlavorRule(id: '心头一震', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('心头一震')),
  StyleFlavorRule(id: '五味杂陈', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('五味杂陈')),
  StyleFlavorRule(id: '百感交集', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('百感交集')),
  StyleFlavorRule(id: '鼻子一酸', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('鼻子一酸')),
  StyleFlavorRule(id: '眼神复杂', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('眼神[^，。]{0,6}(变得)?复杂')),
  StyleFlavorRule(id: '深邃眼眸', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('深邃的?眼[眸神]')),
  StyleFlavorRule(id: '嘴角勾起', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('嘴角(勾起|上扬|微微上扬)')),
  StyleFlavorRule(id: '意味深长', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('意味深长')),
  StyleFlavorRule(id: '若有所思', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('若有所思')),
  StyleFlavorRule(id: '似笑非笑', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('似笑非笑')),
  StyleFlavorRule(id: '深吸一口气', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('深吸一口气')),
  StyleFlavorRule(id: '叹了口气', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('(长长|缓缓)地?叹了口气')),
  StyleFlavorRule(id: '喃喃道', category: StyleFlavorCategory.emotionCliche, pattern: RegExp('喃喃(自语|道)')),

  // ── 模板句式 ──
  StyleFlavorRule(
    id: '不是而是',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('不是[^，。；！？\n]{1,14}[，、][^，。；！？\n]{0,14}而是'),
  ),
  StyleFlavorRule(
    id: '与其说不如说',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('与其说[^，。；！？\n]{1,14}不如说'),
  ),
  StyleFlavorRule(
    id: '仿佛一般',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('仿佛[^，。；！？\n]{1,18}(一般|似的)'),
  ),
  StyleFlavorRule(
    id: '空气凝固',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('空气[^，。\n]{0,6}(仿佛|似乎)?凝固'),
  ),
  StyleFlavorRule(
    id: '时间静止',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('时间[^，。\n]{0,6}(仿佛|似乎)?(静止|凝固)'),
  ),
  StyleFlavorRule(
    id: '仿佛在诉说',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('仿佛(在诉说|见证)'),
  ),
  StyleFlavorRule(
    id: '连呼吸都',
    category: StyleFlavorCategory.templatePattern,
    pattern: RegExp('连呼吸都[^，。\n]{0,8}(停|滞|屏)'),
  ),

  // ── 段末升华 / 总结连接 ──
  StyleFlavorRule(id: '也许这就是', category: StyleFlavorCategory.endingSublimation, pattern: RegExp('也(许|或许)这就是')),
  StyleFlavorRule(id: '从这一刻起', category: StyleFlavorCategory.endingSublimation, pattern: RegExp('从这一刻起')),
  StyleFlavorRule(id: '这一刻', category: StyleFlavorCategory.endingSublimation, pattern: RegExp('这一刻')),
  StyleFlavorRule(id: '注定', category: StyleFlavorCategory.endingSublimation, pattern: RegExp('有些[^，。\n]{1,10}注定')),
  StyleFlavorRule(id: '总而言之', category: StyleFlavorCategory.summaryConnector, pattern: RegExp('(总而言之|综上所述|值得一提的是)')),
  StyleFlavorRule(id: '换句话说', category: StyleFlavorCategory.summaryConnector, pattern: RegExp('(换句话说|也就是说)')),
];

/// 注入「避用清单」时使用的高危词（样文里没出现才列出来，出现即视为作者口癖）。
const List<String> styleHighRiskPhrases = <String>[
  '不禁',
  '仿佛',
  '似乎',
  '这一刻',
  '心中涌起',
  '一股暖流',
  '深吸一口气',
  '嘴角勾起',
  '意味深长',
  '空气仿佛凝固',
  '若有所思',
  '五味杂陈',
  '不由自主',
];
