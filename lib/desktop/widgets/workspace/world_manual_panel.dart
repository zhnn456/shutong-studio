// 职责: 「世界观手册」工作区页 — 六个标签（手册整理 / 阅读与图谱 / AI 分层 /
//       补齐设定 / 一致性 / 资料与版本）+ 世界观样本库入口。
//
// 口径（务必保持）：
//   * 页面里的势力 / 地点 / 人物数量来自现有实体表，不另建副本。
//   * AI 按钮走真实指令：把当前手册与该区块的已有内容作为参考送进对话，
//     并要求「只回写这一个区块」，不写库、不改正文。
//   * 一致性标签只展示能确定性判定的问题，不猜、不编。
//
// 关联文件:
//   lib/shared/services/world_manual.dart
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart
//   assets/world_samples.json
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/database/novel_content_database.dart'
    show Document;
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/world_manual.dart';
import '../../../shared/theme/theme.dart';

/// 传给页面的实体摘要（只带名字与「有没有内容」，避免把整张表搬进 UI）。
class WorldEntityBrief {
  const WorldEntityBrief({required this.name, required this.hasContent});

  final String name;
  final bool hasContent;
}

class WorldManualPanel extends ConsumerStatefulWidget {
  const WorldManualPanel({
    super.key,
    required this.databasePath,
    required this.novelId,
    required this.novelTitle,
    required this.chapterCount,
    required this.factions,
    required this.locations,
    required this.characters,
    required this.unrecoveredForeshadowings,
    this.onAskAi,
  });

  final String? databasePath;
  final String novelId;
  final String novelTitle;
  final int chapterCount;
  final List<WorldEntityBrief> factions;
  final List<WorldEntityBrief> locations;
  final List<WorldEntityBrief> characters;
  final List<String> unrecoveredForeshadowings;

  /// 把「指令 + 参考」送进右侧对话。为空时按钮禁用，不假装能发。
  final void Function(String prompt, List<AiContextReference> references)? onAskAi;

  @override
  ConsumerState<WorldManualPanel> createState() => _WorldManualPanelState();
}

class _WorldManualPanelState extends ConsumerState<WorldManualPanel> {
  int _tab = 0;
  bool _loading = true;
  String? _savingNote;

  WorldManual _manual = const WorldManual();
  List<WorldManualVersionEntry> _versions = const [];
  List<WorldSample> _builtinSamples = const [];
  List<WorldSample> _userSamples = const [];

  /// 最近一次套用样本的结果，用于样本库页顶部常驻「撤销这次套用」。
  WorldSampleApply? _lastApplied;

  /// 监听手册记录的变化：AI 在对话里写完，页面这边不用重开就能看到。
  StreamSubscription? _manualWatch;

  late final TextEditingController _name;
  late final TextEditingController _tags;
  late final TextEditingController _oneLine;
  late final TextEditingController _readerGlimpse;
  late final TextEditingController _tone;
  late final TextEditingController _coreConflict;
  late final TextEditingController _rulesSummary;
  late final TextEditingController _rulesDetail;
  late final TextEditingController _factionsActive;
  late final TextEditingController _factionsPressure;
  late final TextEditingController _locationsAvailable;
  late final TextEditingController _locationsRisk;
  late final TextEditingController _tensionRelations;
  late final TextEditingController _tensionOutcome;

  /// 「阅读与图谱」里直接编辑整段手册正文用的临时草稿，写回后才落到各字段。
  late final TextEditingController _composedEdit;
  bool _composedEditing = false;

  List<TextEditingController> get _allControllers => [
    _name,
    _tags,
    _oneLine,
    _readerGlimpse,
    _tone,
    _coreConflict,
    _rulesSummary,
    _rulesDetail,
    _factionsActive,
    _factionsPressure,
    _locationsAvailable,
    _locationsRisk,
    _tensionRelations,
    _tensionOutcome,
  ];

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _tags = TextEditingController();
    _oneLine = TextEditingController();
    _readerGlimpse = TextEditingController();
    _tone = TextEditingController();
    _coreConflict = TextEditingController();
    _rulesSummary = TextEditingController();
    _rulesDetail = TextEditingController();
    _factionsActive = TextEditingController();
    _factionsPressure = TextEditingController();
    _locationsAvailable = TextEditingController();
    _locationsRisk = TextEditingController();
    _tensionRelations = TextEditingController();
    _tensionOutcome = TextEditingController();
    _composedEdit = TextEditingController();
    _load();
    _watchManual();
  }

  /// AI 与页面共用同一条 `type=world_manual` 记录，所以盯住这条记录即可：
  /// 对话里写完，页面自己刷新，不用切页、不用重开。
  void _watchManual() {
    final path = widget.databasePath;
    if (path == null) return;
    final db = ref.read(novelContentDatabaseProvider(path));
    _manualWatch = (db.select(db.documents)
          ..where((t) => t.type.equals(worldManualDocType)))
        .watch()
        .listen((rows) async {
          if (!mounted || _loading) return;
          final remote = rows.isEmpty
              ? const WorldManual()
              : WorldManual.decode(rows.first.content);
          final local = _manual;
          // 页面上改了还没保存：别覆盖作者的输入，只提示。
          final unsaved = _draft().encode() != local.encode();
          if (unsaved) {
            if (remote.encode() == local.encode()) return;
            _toast('AI 刚更新了世界观手册，你手上有未保存的改动，先保存再看新版');
            return;
          }
          if (remote.encode() == local.encode()) return;
          if (!mounted) return;
          _applyToControllers(remote);
          setState(() => _manual = remote);
          _toast('AI 已把内容写进世界观手册');
        });
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void dispose() {
    _manualWatch?.cancel();
    for (final controller in _allControllers) {
      controller.dispose();
    }
    _composedEdit.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    final manual = await readWorldManual(db);
    final versions = await listWorldManualVersions(db);
    final builtin = await loadBuiltinWorldSamples();
    final user = await listUserWorldSamples(db);
    final loaded = manual ?? WorldManual(name: widget.novelTitle);
    _applyToControllers(loaded);
    if (!mounted) return;
    setState(() {
      _manual = loaded;
      _versions = versions;
      _builtinSamples = builtin;
      _userSamples = user;
      _loading = false;
    });
  }

  void _applyToControllers(WorldManual manual) {
    _name.text = manual.name;
    _tags.text = manual.impressionTags;
    _oneLine.text = manual.oneLine;
    _readerGlimpse.text = manual.readerGlimpse;
    _tone.text = manual.tone;
    _coreConflict.text = manual.coreConflict;
    _rulesSummary.text = manual.rulesSummary;
    _rulesDetail.text = manual.rulesDetail;
    _factionsActive.text = manual.factionsActive;
    _factionsPressure.text = manual.factionsPressure;
    _locationsAvailable.text = manual.locationsAvailable;
    _locationsRisk.text = manual.locationsRisk;
    _tensionRelations.text = manual.tensionRelations;
    _tensionOutcome.text = manual.tensionOutcome;
  }

  WorldManual _draft() {
    String clip(String value) => value.length > worldManualFieldMaxCharacters
        ? value.substring(0, worldManualFieldMaxCharacters)
        : value;
    return WorldManual(
      name: _name.text.trim(),
      impressionTags: _tags.text.trim(),
      oneLine: clip(_oneLine.text.trim()),
      readerGlimpse: clip(_readerGlimpse.text.trim()),
      tone: clip(_tone.text.trim()),
      coreConflict: clip(_coreConflict.text.trim()),
      rulesSummary: clip(_rulesSummary.text.trim()),
      rulesDetail: clip(_rulesDetail.text.trim()),
      factionsActive: clip(_factionsActive.text.trim()),
      factionsPressure: clip(_factionsPressure.text.trim()),
      locationsAvailable: clip(_locationsAvailable.text.trim()),
      locationsRisk: clip(_locationsRisk.text.trim()),
      tensionRelations: clip(_tensionRelations.text.trim()),
      tensionOutcome: clip(_tensionOutcome.text.trim()),
      sampleId: _manual.sampleId,
    );
  }

  Future<void> _save({bool snapshot = false}) async {    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    final draft = _draft();
    setState(() => _savingNote = '正在保存…');
    await saveWorldManual(db, draft, widget.novelTitle);
    var versions = _versions;
    if (snapshot) {
      await snapshotWorldManual(db, draft, '手动保存');
      versions = await listWorldManualVersions(db);
    }
    if (!mounted) return;
    setState(() {
      _manual = draft;
      _versions = versions;
      _savingNote = snapshot ? '已保存并记录版本' : '已保存';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(snapshot ? '已保存手册并记录一个版本' : '手册已保存')),
    );
  }

  /// 把「阅读与图谱」里直接编辑的整段正文按区块标题解析回字段并落库。
  /// 解析用与历史存档同一套锚点（## 标签），所以用户改标题写法也能对上。
  Future<void> _writeBackComposed() async {
    final text = _composedEdit.text;
    final parsed = WorldManual.salvageLegacyMarkdown(text);
    if (parsed == null) {
      _toast('没认出任何区块标题。请保留「## 一句话世界印象」这类标题再写回。');
      return;
    }
    // composeText 不输出「世界印象标签」和手册名，这两项沿用当前值，免得写回时被清空。
    final next = parsed.copyWith(
      name: _manual.name,
      impressionTags: _manual.impressionTags,
    );
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    await saveWorldManual(db, next, widget.novelTitle);
    _applyToControllers(next);
    if (!mounted) return;
    setState(() {
      _manual = next;
      _composedEditing = false;
      _composedEdit.clear();
    });
    _toast('已按区块写回手册');
  }

  /// 把「设定」里的那份文档搬进手册：能认出 `## 区块` 就按区块落库，
  /// 认不出就让 AI 按字段重写（仍旧写 world_manual，不新建文档）。
  Future<void> _importFromLoreDoc() async {
    final path = widget.databasePath;
    if (path == null) {
      _toast('这本书还没有内容库，先写一章再来');
      return;
    }
    final service = ref.read(novelContentServiceProvider(path));
    final docs = (await service.documentsService.getDocumentsByType('lore'))
        .where((doc) => !doc.isFolder && doc.content.trim().isNotEmpty)
        .toList();
    if (docs.isEmpty) {
      _toast('「设定」里还没有可以搬的文档');
      return;
    }
    if (!mounted) return;
    final picked = await showDialog<Document>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('从设定文档导入'),
        content: SizedBox(
          width: 520,
          height: 360,
          child: ListView.separated(
            itemCount: docs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 4),
            itemBuilder: (_, index) {
              final doc = docs[index];
              return ListTile(
                dense: true,
                title: Text(doc.title),
                subtitle: Text('${doc.content.characters.length} 字'),
                onTap: () => Navigator.of(dialogContext).pop(doc),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;

    final parsed = WorldManual.salvageLegacyMarkdown(picked.content);
    if (parsed != null) {
      // 只拿有内容的字段，已经填好的格子不被空值冲掉。
      final incoming = <String, dynamic>{};
      parsed.toAiFields().forEach((key, value) {
        if (value.toString().trim().isNotEmpty) incoming[key] = value;
      });
      final next = _manual.mergeAiFields(incoming);
      final db = ref.read(novelContentDatabaseProvider(path));
      await saveWorldManual(db, next, widget.novelTitle);
      await snapshotWorldManual(db, next, '从设定文档导入');
      _applyToControllers(next);
      if (!mounted) return;
      setState(() => _manual = next);
      _toast('已按区块把《${picked.title}》搬进手册');
      return;
    }
    _askWithContent(
      '把参考里的这份世界观文档，按世界观手册的字段重写：impression_tags / one_line / '
      'reader_glimpse / tone / core_conflict / rules_summary / rules_detail / '
      'factions_active / factions_pressure / locations_available / locations_risk / '
      'tension_relations / tension_outcome。'
      '必须调用 Write 工具写 `world_manual`（页面上的输入框就是这些字段），'
      '不要新建 lore 文档，也不要只在回复里贴正文。已填的字段保持不动，只补空的和明显不完整的。',
      '设定文档：${picked.title}',
      picked.content,
    );
  }

  void _ask(String prompt, String label) {
    final text = _draft().composeText();
    _askWithContent(prompt, label, text.isEmpty ? '（手册目前为空）' : text);
  }

  void _askWithContent(String prompt, String label, String content) {
    final ask = widget.onAskAi;
    if (ask == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('右侧对话尚未就绪，稍后再试')),
      );
      return;
    }
    ask(prompt, [
      AiContextReference.file(
        itemId: 'world_manual',
        label: label,
        content: content,
      ),
    ]);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已把「$label」送进右侧对话；AI 会直接写进手册，写完这里自动刷新')),
    );
  }

  String _entityContext() {
    final buffer = StringBuffer();
    void dump(String label, List<WorldEntityBrief> items) {
      if (items.isEmpty) return;
      buffer.writeln('$label（共 ${items.length} 条）：${items.take(20).map((e) => e.name).join('、')}');
    }

    dump('已有势力', widget.factions);
    dump('已有地点', widget.locations);
    dump('已有角色', widget.characters);
    if (widget.unrecoveredForeshadowings.isNotEmpty) {
      buffer.writeln(
        '未回收伏笔（共 ${widget.unrecoveredForeshadowings.length} 条）：'
        '${widget.unrecoveredForeshadowings.take(12).join('、')}',
      );
    }
    if (widget.chapterCount > 0) {
      buffer.writeln('已有章节：${widget.chapterCount} 章');
    }
    return buffer.toString().trim();
  }

  /// 区块中文名 → 手册字段名（与 `WorldManual.aiFieldLabels` 对齐）。
  static const Map<String, List<String>> _blockFields = {
    '世界印象五段': [
      'impression_tags',
      'one_line',
      'reader_glimpse',
      'tone',
      'core_conflict',
    ],
    '核心规则': ['rules_summary', 'rules_detail'],
    '主要势力': ['factions_active', 'factions_pressure'],
    '故事舞台': ['locations_available', 'locations_risk'],
    '冲突张力': ['tension_relations', 'tension_outcome'],
  };

  String _blockPrompt(String block, String requirement) {
    final entities = _entityContext();
    final fields = _blockFields[block];
    final target = fields == null
        ? '`world_manual` 里最空的那一组字段'
        : '`world_manual` 的 ${fields.map((f) => '`$f`').join('、')} 字段';
    return '请把世界观手册的「$block」区块补进 $target，其他字段一律不动。\n'
        '$requirement\n'
        '硬性要求：\n'
        '1. 必须调用 Write 工具直接写 `world_manual`，内容落在上面点名的字段里；不要新建 lore 设定文档，也不要只把正文贴在回复里等我手抄。\n'
        '2. 动手前先 Read `world_manual`，看哪些字段已经有内容；只补空的和明显不完整的，已有的好内容不要重写。\n'
        '3. 只用下面给出的已有设定做归纳，不要新造人名、地名、势力名；确实缺的可以留空并说明缺什么。\n'
        '4. 不要写解释性开场白，正文要直接能读。\n'
        '5. 语气克制，不用「震撼」「史诗」这类营销词。\n'
        '${entities.isEmpty ? '' : '\n$entities'}';
  }

  // ---------------------------------------------------------------------------
  // 视图
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    if (widget.databasePath == null) {
      return Center(
        child: Text(
          '书库尚未就绪，稍后再打开世界观手册。',
          style: RevericTheme.typographyOf(
            context,
          ).bodySmall.copyWith(color: colors.textMuted),
        ),
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context, colors),
        _buildTabs(context, colors),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  switch (_tab) {
                    0 => _buildArrangeTab(context, colors),
                    1 => _buildReadTab(context, colors),
                    2 => _buildLayerTab(context, colors),
                    3 => _buildFillTab(context, colors),
                    4 => _buildConsistencyTab(context, colors),
                    5 => _buildVersionTab(context, colors),
                    _ => _buildSampleTab(context, colors),
                  },
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, RevericColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _manual.name.trim().isEmpty
                      ? worldManualDefaultTitle
                      : _manual.name,
                  style: RevericTheme.typographyOf(context).heading2,
                ),
                const SizedBox(height: 2),
                Text(
                  '${widget.novelTitle} · 版本 ${_versions.isEmpty ? '未记录' : 'v${_versions.first.version}'}'
                  '${_savingNote == null ? '' : '　·　$_savingNote'}',
                  style: RevericTheme.typographyOf(
                    context,
                  ).uiSmall.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
          OutlinedButton(
            onPressed: () => _save(snapshot: true),
            child: const Text('保存并记版本'),
          ),
          const SizedBox(width: RevericSpacing.sm),
          FilledButton(
            onPressed: () => _save(),
            child: const Text('保存手册'),
          ),
        ],
      ),
    );
  }

  /// 样本库是这一页里唯一"不用先建设就能用"的功能，但和六个标签长得一样
  /// 就等于没入口。这里给它一枚翡翠色胶囊 + 星标 +「可套用」角标，
  /// 未选中也保持可辨识。颜色跟随主题的翡翠色，不再用玫红。
  static const _sampleTabIndex = 6;

  /// 翡翠底色：浅色主题是深翡翠，深色主题是亮翡翠。
  Color _sampleBase(RevericColors colors) => colors.accentAmber;

  /// 胶囊上的文字/图标色：底色深用白，底色浅用墨。
  Color _onSample(Color base) =>
      ThemeData.estimateBrightnessForColor(base) == Brightness.dark
      ? Colors.white
      : const Color(0xFF0E1F19);

  /// 未选中态的文字色：浅色主题要把翡翠压深，否则小字发飘。
  Color _sampleInk(RevericColors colors) {
    final base = _sampleBase(colors);
    return ThemeData.estimateBrightnessForColor(base) == Brightness.light
        ? Color.lerp(base, Colors.black, 0.28)!
        : base;
  }

  Widget _buildTabs(BuildContext context, RevericColors colors) {
    const labels = ['手册整理', '阅读与图谱', 'AI 分层', '补齐设定', '一致性', '资料与版本', '样本库'];
    final issues = _collectIssues();
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      // 窗口收窄时标签横向滚动，不挤压、不换行，页面其余部分不会被带歪。
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              if (i == _sampleTabIndex)
                Padding(
                  padding: const EdgeInsets.only(left: RevericSpacing.lg),
                  child: _buildSampleTabPill(context, colors),
                )
              else
                InkWell(
                  onTap: () => setState(() => _tab = i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: RevericSpacing.lg,
                      vertical: RevericSpacing.md,
                    ),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: _tab == i ? colors.accent : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          labels[i],
                          style: RevericTheme.typographyOf(context).uiSmall.copyWith(
                            color: _tab == i ? colors.textPrimary : colors.textMuted,
                            fontWeight: _tab == i ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                        if ((i == 4 && issues.isNotEmpty) || (i == 3 && _collectGaps().isNotEmpty))
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: colors.warningBg,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${i == 4 ? issues.length : _collectGaps().length}',
                                style: RevericTheme.typographyOf(
                                  context,
                                ).uiTiny.copyWith(color: colors.warningText),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _buildSampleTabPill(BuildContext context, RevericColors colors) {
    final selected = _tab == _sampleTabIndex;
    final typography = RevericTheme.typographyOf(context);
    final base = _sampleBase(colors);
    final deep = Color.lerp(base, Colors.black, 0.18)!;
    final ink = _sampleInk(colors);
    final onAccent = _onSample(base);
    return InkWell(
      onTap: () => setState(() => _tab = _sampleTabIndex),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        decoration: BoxDecoration(
          gradient: selected ? LinearGradient(colors: [base, deep]) : null,
          color: selected ? null : base.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: base.withValues(alpha: selected ? 0 : 0.40)),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: base.withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome, size: 13, color: selected ? onAccent : ink),
            const SizedBox(width: 4),
            Text(
              '样本库',
              style: typography.uiSmall.copyWith(
                color: selected ? onAccent : ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 0.5),
              decoration: BoxDecoration(
                color: selected ? onAccent : base,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                '可套用',
                style: typography.uiTiny.copyWith(
                  color: selected ? ink : _onSample(base),
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- 标签 1：手册整理 -------------------------------------------------------

  Widget _buildArrangeTab(BuildContext context, RevericColors colors) {
    final blank = _draft().isBlank;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, colors, '整理世界手册',
            '先确认世界给读者的印象与核心矛盾，再按需整理规则、势力、地点和冲突张力。'),
        if (blank) ...[
          _card(
            colors,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '这本手册还空着，三条路都能开始',
                  style: RevericTheme.typographyOf(context).uiMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '往下每个框都能直接打字，填完点右上角「保存手册」。也可以先用现成的底子：',
                  style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
                ),
                const SizedBox(height: RevericSpacing.md),
                Wrap(
                  spacing: RevericSpacing.sm,
                  runSpacing: RevericSpacing.sm,
                  children: [
                    FilledButton(
                      onPressed: () => setState(() => _tab = _sampleTabIndex),
                      child: const Text('套用内置样本'),
                    ),
                    OutlinedButton(
                      onPressed: widget.onAskAi == null
                          ? null
                          : () => _ask(
                              _blockPrompt(
                                '世界印象五段',
                                '按这本书已有的章节、人物和势力，把五段印象与 5–7 个印象标签写实；缺依据的部分留空并说明缺什么。',
                              ),
                              'AI 起稿五段印象',
                            ),
                      child: const Text('让 AI 起稿'),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _tab = 1),
                      child: const Text('看看手册正文'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.x2l),
        ],
        _impressionCard(context, colors),
        const SizedBox(height: RevericSpacing.x2l),
        _card(
          colors,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('已经有世界观文档？', style: RevericTheme.typographyOf(context).uiMedium),
              const SizedBox(height: 2),
              Text(
                '「设定」里那份整篇的设定文档，可以按区块搬进这里的两列输入框；认不出分节就让 AI 按字段重写，写进来的都是手册字段，不会另存文档。',
                style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: RevericSpacing.md),
              OutlinedButton(
                onPressed: widget.databasePath == null ? null : _importFromLoreDoc,
                child: const Text('从设定文档导入'),
              ),
            ],
          ),
        ),
        const SizedBox(height: RevericSpacing.x2l),
        _aiAssistRow(context, colors),
        const SizedBox(height: RevericSpacing.x3l),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoColumn = constraints.maxWidth > 760;
            final cards = [
              _blockCard(
                context,
                colors,
                title: '核心规则',
                hint: '规则限制力量、资源、禁忌和代价。',
                fieldA: ('规则总纲', _rulesSummary),
                fieldB: ('代表性规则', _rulesDetail),
                aiBlock: '核心规则',
                aiRequirement:
                    '归纳 3–5 条硬规则：谁受限制、限制什么、违反的代价是什么。每条一行，写清「规则名：内容」。',
              ),
              _blockCard(
                context,
                colors,
                title: '主要势力',
                hint: '势力决定角色归属、阵营压力和资源争夺。',
                fieldA: ('活跃势力', _factionsActive),
                fieldB: ('故事压力', _factionsPressure),
                aiBlock: '主要势力',
                aiRequirement:
                    '把已有势力按「谁掌什么、要什么、怕什么」写清，一行一个势力；然后写这些势力对主角构成的压力。',
              ),
              _blockCard(
                context,
                colors,
                title: '故事舞台',
                hint: '地点承载开局、升级、转折、决战。',
                fieldA: ('可用地点', _locationsAvailable),
                fieldB: ('进入风险', _locationsRisk),
                aiBlock: '故事舞台',
                aiRequirement:
                    '只写已有地点，一行一个，说明这个地点适合发生什么；再写进入该地点的风险或代价。',
              ),
              _blockCard(
                context,
                colors,
                title: '冲突张力',
                hint: '记势力关系、控制权与共同后果，让世界保持可写。',
                fieldA: ('势力关系', _tensionRelations),
                fieldB: ('共同后果', _tensionOutcome),
                aiBlock: '冲突张力',
                aiRequirement:
                    '写出两两势力之间「争什么」的关系，一行一组；再写这些冲突一旦爆发的共同后果。',
              ),
            ];
            if (twoColumn) {
              return Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: cards[0]),
                      const SizedBox(width: RevericSpacing.x2l),
                      Expanded(child: cards[1]),
                    ],
                  ),
                  const SizedBox(height: RevericSpacing.x2l),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: cards[2]),
                      const SizedBox(width: RevericSpacing.x2l),
                      Expanded(child: cards[3]),
                    ],
                  ),
                ],
              );
            }
            return Column(
              children: [
                for (final card in cards) ...[
                  card,
                  const SizedBox(height: RevericSpacing.x2l),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _impressionCard(BuildContext context, RevericColors colors) {
    return _card(
      colors,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('世界印象', style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted)),
              const SizedBox(width: RevericSpacing.md),
              // 说明文字可换行：窗口收窄时折行，不把整行撑爆。
              Expanded(
                child: Text(
                  '标签用顿号或逗号分隔，会作为整体气质注入写章上下文',
                  textAlign: TextAlign.right,
                  style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textSubtle),
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          _inlineField(colors, _tags, hint: '气象恢宏、衣冠楚楚、党争暗涌……', maxLines: 1),
          const SizedBox(height: RevericSpacing.x2l),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 700;
              final left = Column(
                children: [
                  _labeledField(context, colors, '一句话世界印象', _oneLine, 2),
                  const SizedBox(height: RevericSpacing.lg),
                  _labeledField(context, colors, '阅读气质', _tone, 2),
                ],
              );
              final right = Column(
                children: [
                  _labeledField(context, colors, '读者一眼', _readerGlimpse, 3),
                  const SizedBox(height: RevericSpacing.lg),
                  _labeledField(context, colors, '持续推动剧情的矛盾', _coreConflict, 3),
                ],
              );
              if (!wide) {
                return Column(children: [left, const SizedBox(height: RevericSpacing.lg), right]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: left),
                  const SizedBox(width: RevericSpacing.x3l),
                  Expanded(child: right),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _aiAssistRow(BuildContext context, RevericColors colors) {
    final buttons = <(String, String)>[
      ('世界概要', _blockPrompt('世界印象五段', '用已有内容把这五段写实：一句话世界印象、读者一眼、阅读气质、持续推动剧情的矛盾，以及 5–7 个印象标签。')),
      ('规则', _blockPrompt('核心规则', '归纳 3–5 条硬规则，写清谁受限制、违反的代价。')),
      ('势力', _blockPrompt('主要势力', '把已有势力按「谁掌什么、要什么、怕什么」写清，并归纳对主角的压力。')),
      ('地点', _blockPrompt('故事舞台', '只写已有地点，说明适合发生什么、进入的风险。')),
      ('张力', _blockPrompt('冲突张力', '写两两势力争什么，以及冲突爆发的共同后果。')),
      (
        '补齐选中区块',
        _blockPrompt(
          '当前光标所在区块',
          '清点下面四块里哪一块最空（核心规则 / 主要势力 / 故事舞台 / 冲突张力），只补最空的那一块，并说明为什么先补它。',
        ),
      ),
    ];
    final prompts = buttons;
    return _card(
      colors,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final title = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('AI 辅助整理', style: RevericTheme.typographyOf(context).uiMedium),
              const SizedBox(height: 2),
              Text(
                '每个按钮对应一个区块；AI 只回写该区块，不改正文、不建条目。',
                style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
              ),
            ],
          );
          final buttonsWrap = Wrap(
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.sm,
            children: [
              for (final item in prompts)
                OutlinedButton(
                  onPressed: widget.onAskAi == null ? null : () => _ask(item.$2, item.$1),
                  child: Text(item.$1),
                ),
            ],
          );
          // 窄窗口上下排，宽窗口左右排；按钮永远换行，不把说明文字挤成一列。
          if (constraints.maxWidth < 720) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: RevericSpacing.md),
                buttonsWrap,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: title),
              const SizedBox(width: RevericSpacing.lg),
              Flexible(
                child: Align(alignment: Alignment.centerRight, child: buttonsWrap),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _blockCard(
    BuildContext context,
    RevericColors colors, {
    required String title,
    required String hint,
    required (String, TextEditingController) fieldA,
    required (String, TextEditingController) fieldB,
    required String aiBlock,
    required String aiRequirement,
  }) {
    return _card(
      colors,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: RevericTheme.typographyOf(context).uiMedium),
                    const SizedBox(height: 2),
                    Text(
                      hint,
                      style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: widget.onAskAi == null
                    ? null
                    : () => _ask(_blockPrompt(aiBlock, aiRequirement), '整理$title'),
                child: Text('整理$title'),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          _labeledField(context, colors, fieldA.$1, fieldA.$2, 4),
          const SizedBox(height: RevericSpacing.lg),
          _labeledField(context, colors, fieldB.$1, fieldB.$2, 4),
        ],
      ),
    );
  }

  // --- 标签 2：阅读与图谱 -----------------------------------------------------

  Widget _buildReadTab(BuildContext context, RevericColors colors) {
    final text = _composedEditing ? _composedEdit.text : _draft().composeText();
    final typography = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, colors, '阅读与图谱',
            '这里就是写章时真正注入的手册正文。想在这页直接改也行：点「直接编辑」，改完写回手册字段。'),
        _card(
          colors,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: RevericSpacing.sm,
                runSpacing: RevericSpacing.xs,
                children: [
                  Text('手册正文', style: typography.uiSmall.copyWith(color: colors.textMuted)),
                  Text(
                    '约 ${text.length} 字',
                    style: typography.uiTiny.copyWith(color: colors.textSubtle),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (!_composedEditing) {
                          _composedEdit.text = _draft().composeText();
                        }
                        _composedEditing = !_composedEditing;
                      });
                    },
                    child: Text(_composedEditing ? '预览' : '直接编辑'),
                  ),
                  if (_composedEditing) ...[
                    FilledButton(
                      onPressed: _writeBackComposed,
                      child: const Text('写回手册'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _composedEditing = false;
                        _composedEdit.clear();
                      }),
                      child: const Text('放弃改动'),
                    ),
                  ] else
                    TextButton(
                      onPressed: text.isEmpty ? null : () => _ask(text, '手册正文'),
                      child: const Text('送入本轮对话'),
                    ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              if (_composedEditing)
                TextField(
                  controller: _composedEdit,
                  minLines: 14,
                  maxLines: 30,
                  style: typography.bodySmall,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '## 一句话世界印象\n…\n\n## 核心规则 · 总纲\n…',
                    hintStyle: typography.uiSmall.copyWith(color: colors.textSubtle),
                    contentPadding: const EdgeInsets.all(RevericSpacing.lg),
                    border: OutlineInputBorder(borderSide: BorderSide(color: colors.borderSubtle)),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: colors.borderSubtle)),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: colors.accent)),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.all(RevericSpacing.lg),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    border: Border.all(color: colors.borderSubtle),
                  ),
                  constraints: const BoxConstraints(minHeight: 220),
                  child: SelectableText(
                    text.isEmpty ? '手册还是空的。回到「手册整理」填五段印象，或从样本库套一个底子。' : text,
                    style: typography.bodySmall,
                  ),
                ),
              if (text.isEmpty && !_composedEditing) ...[
                const SizedBox(height: RevericSpacing.md),
                Wrap(
                  spacing: RevericSpacing.sm,
                  runSpacing: RevericSpacing.sm,
                  children: [
                    OutlinedButton(
                      onPressed: () => setState(() => _tab = 0),
                      child: const Text('去「手册整理」开始填'),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _tab = _sampleTabIndex),
                      child: const Text('从样本库套一个底子'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: RevericSpacing.x2l),
        _card(
          colors,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('图谱摘要', style: RevericTheme.typographyOf(context).uiMedium),
              const SizedBox(height: RevericSpacing.sm),
              _kv(context, colors, '章节', '${widget.chapterCount} 章'),
              _kv(context, colors, '势力', '${widget.factions.length} 个${_names(widget.factions)}'),
              _kv(context, colors, '地点', '${widget.locations.length} 个${_names(widget.locations)}'),
              _kv(context, colors, '角色', '${widget.characters.length} 人${_names(widget.characters)}'),
              _kv(
                context,
                colors,
                '未回收伏笔',
                widget.unrecoveredForeshadowings.isEmpty
                    ? '无'
                    : '${widget.unrecoveredForeshadowings.length} 条：${widget.unrecoveredForeshadowings.take(6).join('、')}',
              ),
              const SizedBox(height: RevericSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '关系图与节点连线在左侧「实体关系」页维护，这里只读汇总。',
                  style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textSubtle),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _names(List<WorldEntityBrief> items) {
    if (items.isEmpty) return '';
    return '：${items.take(8).map((e) => e.name).join('、')}';
  }

  // --- 标签 3：AI 分层 -------------------------------------------------------

  Widget _buildLayerTab(BuildContext context, RevericColors colors) {
    final layers = [
      (
        '世界层',
        '全书恒定：一句话印象、阅读气质、核心矛盾、核心规则。每章都注入，永不被裁剪。',
        _manual.oneLine.isNotEmpty || _manual.rulesSummary.isNotEmpty,
        '${_manual.oneLine.isNotEmpty ? '一句话印象 已填' : '一句话印象 空'}　'
            '${_manual.coreConflict.isNotEmpty ? '核心矛盾 已填' : '核心矛盾 空'}　'
            '${_manual.rulesSummary.isNotEmpty ? '规则总纲 已填' : '规则总纲 空'}',
        0,
      ),
      (
        '势力层',
        '按本章出场角色所属阵营带入，不是全书全塞。',
        widget.factions.isNotEmpty,
        '实体 ${widget.factions.length} 个；手册登记 ${splitNames(_manual.factionsActive).length} 项',
        3,
      ),
      (
        '舞台层',
        '只带本章发生在的地点，以及该地点的进入风险。',
        widget.locations.isNotEmpty,
        '实体 ${widget.locations.length} 个；手册登记 ${splitNames(_manual.locationsAvailable).length} 项',
        3,
      ),
      (
        '人物层',
        '带本章出场角色的档案与当前状态，不带全书角色表。',
        widget.characters.isNotEmpty,
        '角色 ${widget.characters.length} 人，其中 ${widget.characters.where((c) => c.hasContent).length} 人有小传',
        3,
      ),
      (
        '线索层',
        '只带「本章该埋 / 该收」的伏笔，不列全部。',
        widget.unrecoveredForeshadowings.isNotEmpty,
        '未回收 ${widget.unrecoveredForeshadowings.length} 条',
        3,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, colors, 'AI 分层',
            '这是写章时上下文的分层口径：越靠上越常驻，越靠下越按需。空白层不注入。'),
        for (final layer in layers) ...[
          _card(
            colors,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 3,
                  height: 44,
                  color: layer.$3 ? colors.accent : colors.borderSubtle,
                ),
                const SizedBox(width: RevericSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: RevericSpacing.sm,
                        children: [
                          Text(layer.$1, style: RevericTheme.typographyOf(context).uiMedium),
                          Text(
                            layer.$3 ? '已就绪' : '待补',
                            style: RevericTheme.typographyOf(context).uiTiny.copyWith(
                              color: layer.$3 ? colors.success : colors.warningText,
                            ),
                          ),
                          if (!layer.$3)
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 28),
                                padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => setState(() => _tab = layer.$5),
                              child: const Text('去补'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        layer.$2,
                        style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
                      ),
                      const SizedBox(height: 4),
                      Text(layer.$4, style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textSubtle)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.lg),
        ],
      ],
    );
  }

  // --- 标签 4：补齐设定 -------------------------------------------------------

  List<({String title, String detail, String block, String requirement})> _collectGaps() {
    final gaps = <({String title, String detail, String block, String requirement})>[];
    final manual = _draft();
    void addIfEmpty(String title, String value, String block, String requirement) {
      if (value.trim().isNotEmpty) return;
      gaps.add((title: title, detail: '这一项空着，写手只能自由发挥。', block: block, requirement: requirement));
    }

    addIfEmpty('一句话世界印象', manual.oneLine, '世界印象五段', '写一句 30–60 字的世界印象。');
    addIfEmpty('阅读气质', manual.tone, '世界印象五段', '写 15–30 字的阅读气质。');
    addIfEmpty('核心矛盾', manual.coreConflict, '世界印象五段', '写一条能持续推动剧情的矛盾。');
    addIfEmpty('核心规则', manual.rulesSummary, '核心规则', '归纳 3–5 条硬规则。');
    addIfEmpty('活跃势力', manual.factionsActive, '主要势力', '写出势力与它们各自要什么。');
    addIfEmpty('可用地点', manual.locationsAvailable, '故事舞台', '写出可用地点与作用。');
    addIfEmpty('势力关系', manual.tensionRelations, '冲突张力', '写两两势力之间的关系。');

    final thinFactions = widget.factions.where((e) => !e.hasContent).toList();
    if (thinFactions.length >= 2) {
      gaps.add((
        title: '${thinFactions.length} 个势力只有名字',
        detail: '${thinFactions.take(5).map((e) => e.name).join('、')} 等条目没有内容，写手拿到的是空壳。',
        block: '主要势力',
        requirement: '为这些只有名字的势力各补一句「它掌什么、要什么」。',
      ));
    }
    final thinLocations = widget.locations.where((e) => !e.hasContent).toList();
    if (thinLocations.length >= 2) {
      gaps.add((
        title: '${thinLocations.length} 个地点只有名字',
        detail: '${thinLocations.take(5).map((e) => e.name).join('、')} 等条目没有描述。',
        block: '故事舞台',
        requirement: '为这些地点各补一句「这里会发生什么、进入的风险」。',
      ));
    }
    final thinCharacters = widget.characters.where((e) => !e.hasContent).toList();
    if (thinCharacters.length >= 2) {
      gaps.add((
        title: '${thinCharacters.length} 个角色没有小传',
        detail: '${thinCharacters.take(5).map((e) => e.name).join('、')} 等角色档案为空。',
        block: '人物层',
        requirement: '为这些角色补一句话身份与动机。',
      ));
    }
    return gaps;
  }

  Widget _buildFillTab(BuildContext context, RevericColors colors) {
    final gaps = _collectGaps();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, colors, '补齐设定',
            '按「缺了什么、为什么会飘」列出问题，每一项都能直接发指令补。'),
        if (gaps.isEmpty)
          _card(
            colors,
            child: Text(
              '手册与实体都没有明显缺口。接下来该盯的是章节里有没有偏离这些设定。',
              style: RevericTheme.typographyOf(context).bodySmall,
            ),
          )
        else
          for (final gap in gaps) ...[
            _card(
              colors,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(gap.title, style: RevericTheme.typographyOf(context).uiMedium),
                        const SizedBox(height: 2),
                        Text(
                          gap.detail,
                          style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onAskAi == null
                        ? null
                        : () => _ask(_blockPrompt(gap.block, gap.requirement), '补齐${gap.title}'),
                    child: const Text('发指令补'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: RevericSpacing.lg),
          ],
      ],
    );
  }

  // --- 标签 5：一致性 -------------------------------------------------------

  List<WorldManualIssue> _collectIssues() {
    final manual = _draftOrLoaded();
    if (manual.isBlank) {
      return const [
        WorldManualIssue(
          title: '手册还是空的',
          detail: '没有手册时，写章只能靠章纲自由发挥，最容易出基础错误。先去「手册整理」填，或从样本库套一个底子。',
          level: WorldManualIssueLevel.block,
        ),
      ];
    }
    final issues = <WorldManualIssue>[];
    if (!manual.impressionComplete) {
      issues.add(
        const WorldManualIssue(
          title: '五段印象没填全',
          detail: '一句话印象 / 读者一眼 / 阅读气质 / 核心矛盾 有空白，写手对世界的把握会漂。',
          level: WorldManualIssueLevel.warn,
          action: '补齐五段',
        ),
      );
    }
    if (!manual.blocksComplete) {
      issues.add(
        const WorldManualIssue(
          title: '四个区块有空白',
          detail: '规则 / 势力 / 地点 / 张力 有空白区块，对应内容写手只能自己编。',
          level: WorldManualIssueLevel.warn,
          action: '补齐区块',
        ),
      );
    }
    final nameDrift = checkNameDrift(
      manual: manual,
      factionNames: widget.factions.map((e) => e.name).toList(),
      locationNames: widget.locations.map((e) => e.name).toList(),
    );
    issues.addAll(nameDrift);

    // 手册标签与实体重复登记：同一势力在手册里登记两次，写手会当成两个。
    final duplicateFactions = _duplicatedNames(splitNames(manual.factionsActive));
    if (duplicateFactions.isNotEmpty) {
      issues.add(
        WorldManualIssue(
          title: '势力重复登记',
          detail: '「${duplicateFactions.join('、')}」在活跃势力里出现了两次以上。',
          level: WorldManualIssueLevel.hint,
          action: '去重',
        ),
      );
    }
    if (manual.rulesSummary.trim().isNotEmpty && manual.rulesDetail.trim().isEmpty) {
      issues.add(
        const WorldManualIssue(
          title: '只有规则总纲，没有代表性规则',
          detail: '总纲是口号，代表性规则才是写手能照着写的约束。',
          level: WorldManualIssueLevel.hint,
          action: '补代表性规则',
        ),
      );
    }
    if (widget.unrecoveredForeshadowings.length >= 5) {
      issues.add(
        WorldManualIssue(
          title: '${widget.unrecoveredForeshadowings.length} 条伏笔还没回收',
          detail: '到这里还不收，读者的耐心会先耗尽；在冲突张力里也没写它们的出口。',
          level: WorldManualIssueLevel.hint,
          action: '去伏笔分布看',
        ),
      );
    }
    return issues;
  }

  WorldManual _draftOrLoaded() {
    final draft = _draft();
    if (draft.isBlank && !_manual.isBlank) return _manual;
    return draft;
  }

  List<String> _duplicatedNames(List<String> names) {
    final seen = <String>{};
    final duplicated = <String>[];
    for (final name in names) {
      if (!seen.add(name)) {
        if (!duplicated.contains(name)) duplicated.add(name);
      }
    }
    return duplicated;
  }

  Widget _buildConsistencyTab(BuildContext context, RevericColors colors) {
    final issues = _collectIssues();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, colors, '一致性',
            '这里只报能确定性判定的问题：空项、名字对不上、重复登记、伏笔悬空。不做语义猜测。'),
        if (issues.isEmpty)
          _card(
            colors,
            child: Text('没有检出一致性问题。', style: RevericTheme.typographyOf(context).bodySmall),
          )
        else
          for (final issue in issues) ...[
            _card(
              colors,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 3),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: switch (issue.level) {
                        WorldManualIssueLevel.block => colors.deletionBg,
                        WorldManualIssueLevel.warn => colors.warningBg,
                        WorldManualIssueLevel.hint => colors.surfaceContainer,
                      },
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      switch (issue.level) {
                        WorldManualIssueLevel.block => '阻断',
                        WorldManualIssueLevel.warn => '提醒',
                        WorldManualIssueLevel.hint => '建议',
                      },
                      style: RevericTheme.typographyOf(context).uiTiny.copyWith(
                        color: switch (issue.level) {
                          WorldManualIssueLevel.block => colors.error,
                          WorldManualIssueLevel.warn => colors.warningText,
                          WorldManualIssueLevel.hint => colors.textMuted,
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(issue.title, style: RevericTheme.typographyOf(context).uiMedium),
                        const SizedBox(height: 2),
                        Text(
                          issue.detail,
                          style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (issue.action != null)
                    TextButton(
                      onPressed: widget.onAskAi == null
                          ? null
                          : () => _ask(
                              _blockPrompt('一致性修复：${issue.title}', '只针对这条问题给出可直接粘贴的修正，说明改哪一句、为什么改。'),
                              issue.action!,
                            ),
                      child: Text(issue.action!),
                    ),
                ],
              ),
            ),
            const SizedBox(height: RevericSpacing.lg),
          ],
      ],
    );
  }

  // --- 标签 6：资料与版本 ---------------------------------------------------

  Widget _buildVersionTab(BuildContext context, RevericColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, colors, '资料与版本',
            '每次「保存并记版本」都会留一份快照；改坏了能看出是哪几个字段变的，再手改回去。'),
        if (_versions.isEmpty)
          _card(
            colors,
            child: Text(
              '还没有版本快照。第一次点右上角「保存并记版本」，这里就会出现 v1。',
              style: RevericTheme.typographyOf(context).bodySmall,
            ),
          )
        else
          for (var i = 0; i < _versions.length; i++) ...[
            _card(
              colors,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_versions[i].note, style: RevericTheme.typographyOf(context).uiMedium),
                        const SizedBox(height: 2),
                        Text(
                          '${_formatTime(_versions[i].createdAt)}　·　'
                          '${_versions[i].snapshot.composeText().length} 字'
                          '${i + 1 < _versions.length ? '　·　相比下一版改动：${_changedSummary(_versions[i], _versions[i + 1])}' : '　·　最早一版'}',
                          style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => _restoreVersion(context, _versions[i]),
                    child: const Text('回到这一版'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: RevericSpacing.lg),
          ],
        const SizedBox(height: RevericSpacing.x2l),
        _card(
          colors,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('复用与共享', style: RevericTheme.typographyOf(context).uiMedium),
              const SizedBox(height: 2),
              Text(
                '把这套设定存成样本，下次开同题材的新书直接套用，不用重新铺世界。',
                style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: RevericSpacing.md),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: RevericSpacing.sm,
                  runSpacing: RevericSpacing.sm,
                  children: [
                    OutlinedButton(
                      onPressed: () => _saveAsSample(context),
                      child: const Text('存为我的样本'),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _tab = 6),
                      child: const Text('打开样本库'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _changedSummary(WorldManualVersionEntry newer, WorldManualVersionEntry older) {
    final changed = newer.snapshot.diffFields(older.snapshot);
    if (changed.isEmpty) return '无';
    return changed.take(3).join('、') + (changed.length > 3 ? ' 等 ${changed.length} 项' : '');
  }

  String _formatTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }

  Future<void> _restoreVersion(BuildContext context, WorldManualVersionEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('回到 ${entry.note}'),
        content: const Text('会用这一版覆盖当前编辑区，并把当前内容先存成一个版本，改坏了还能回来。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('回到这一版')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _save(snapshot: true);
    _applyToControllers(entry.snapshot);
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    await saveWorldManual(db, entry.snapshot, widget.novelTitle);
    if (!mounted) return;
    setState(() => _manual = entry.snapshot);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已回到 ${entry.note}')));
  }

  Future<void> _saveAsSample(BuildContext context) async {
    final draft = _draft();
    if (draft.isBlank) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('手册是空的，先填内容再存样本')));
      return;
    }
    final nameController = TextEditingController(text: draft.name.trim().isEmpty ? widget.novelTitle : draft.name);
    final genreController = TextEditingController();
    final summaryController = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('存为我的样本'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameController, decoration: const InputDecoration(labelText: '样本名')),
              const SizedBox(height: RevericSpacing.md),
              TextField(controller: genreController, decoration: const InputDecoration(labelText: '题材（如 历史 · 官场）')),
              const SizedBox(height: RevericSpacing.md),
              TextField(
                controller: summaryController,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(labelText: '一句话说明这套设定适合写什么'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('保存')),
        ],
      ),
    );
    if (saved != true) return;
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    await saveWorldSampleFromManual(
      db,
      draft.copyWith(name: nameController.text.trim()),
      genreController.text.trim(),
      summaryController.text.trim(),
    );
    nameController.dispose();
    genreController.dispose();
    summaryController.dispose();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已存为我的样本')));
  }

  // --- 标签 7：样本库 -------------------------------------------------------

  /// 样本库（方案 A：第 7 个标签，原地展示，不弹窗、不跳页）。
  Widget _buildSampleTab(BuildContext context, RevericColors colors) {
    final builtin = _builtinSamples;
    final user = _userSamples;
    final lastApplied = _lastApplied;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(
          context,
          colors,
          '世界观样本库',
          '套用只写手册与同名条目，书名不动；书里已有的同名势力 / 地点不会重复建。套完不满意，点下面的「撤销」就能整回。',
        ),
        if (lastApplied != null) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(
              RevericSpacing.lg,
              RevericSpacing.md,
              RevericSpacing.md,
              RevericSpacing.md,
            ),
            decoration: BoxDecoration(
              color: colors.warningBg,
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '上次套用了「${lastApplied.sampleName}」'
                    '${lastApplied.created == 0 ? '' : '，新建 ${lastApplied.created} 个势力 / 地点'}。'
                    '不满意可以撤销，手册会回到套用前。',
                    style: RevericTheme.typographyOf(
                      context,
                    ).uiSmall.copyWith(color: colors.warningText),
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                TextButton(
                  onPressed: () => _revertSampleApply(lastApplied),
                  child: const Text('撤销这次套用'),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.xl),
        ],
        _sampleGroupTitle(context, colors, '内置样本（随包）'),
        if (builtin.isEmpty)
          Text(
            '内置样本未加载。',
            style: RevericTheme.typographyOf(
              context,
            ).uiSmall.copyWith(color: colors.textMuted),
          ),
        for (final sample in builtin) ...[
          _sampleTile(context, colors, sample),
          const SizedBox(height: RevericSpacing.lg),
        ],
        const SizedBox(height: RevericSpacing.md),
        _sampleGroupTitle(context, colors, '我的样本'),
        if (user.isEmpty)
          Text(
            '还没有自建样本。在「资料与版本」把当前手册存为样本即可。',
            style: RevericTheme.typographyOf(
              context,
            ).uiSmall.copyWith(color: colors.textMuted),
          ),
        for (final sample in user) ...[
          _sampleTile(context, colors, sample, deletable: true),
          const SizedBox(height: RevericSpacing.lg),
        ],
      ],
    );
  }

  Widget _sampleGroupTitle(BuildContext context, RevericColors colors, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
      child: Text(text, style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted)),
    );
  }

  Widget _sampleTile(
    BuildContext context,
    RevericColors colors,
    WorldSample sample, {
    bool deletable = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      decoration: BoxDecoration(
        border: Border.all(color: colors.borderSubtle),
        color: colors.surfaceContainer,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final title = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sample.name, style: RevericTheme.typographyOf(context).uiMedium),
                  const SizedBox(height: 2),
                  Text(
                    '${sample.genre.isEmpty ? '未标注题材' : sample.genre}　·　'
                    '势力 ${sample.manual.factionsActive.split(RegExp(r'[、，,]')).where((e) => e.trim().isNotEmpty).length} 项　·　'
                    '地点 ${sample.manual.locationsAvailable.split(RegExp(r'[、，,]')).where((e) => e.trim().isNotEmpty).length} 项',
                    style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textSubtle),
                  ),
                ],
              );
              final actions = Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: RevericSpacing.xs,
                runSpacing: RevericSpacing.xs,
                children: [
                  TextButton(
                    onPressed: () => _previewSample(context, sample),
                    child: const Text('预览'),
                  ),
                  FilledButton(
                    onPressed: () => _applySample(context, sample),
                    child: const Text('套用到本书'),
                  ),
                  if (deletable)
                    TextButton(
                      onPressed: () => _deleteSample(context, sample),
                      child: const Text('删除'),
                    ),
                ],
              );
              if (constraints.maxWidth < 620) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    const SizedBox(height: RevericSpacing.sm),
                    actions,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: title),
                  const SizedBox(width: RevericSpacing.md),
                  actions,
                ],
              );
            },
          ),
          if (sample.summary.trim().isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.sm),
            Text(
              sample.summary,
              style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _previewSample(BuildContext context, WorldSample sample) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(sample.name),
        content: SizedBox(
          width: 640,
          height: 460,
          child: SingleChildScrollView(
            child: SelectableText(
              sample.manual.composeText(),
              style: RevericTheme.typographyOf(context).bodySmall,
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _applySample(BuildContext context, WorldSample sample) async {
    final draftBlank = _draft().isBlank;
    if (!draftBlank) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('覆盖当前手册？'),
          content: const Text('套用会把整本手册换成这个样本的内容。当前内容会先存成一个版本，套用后也能在提示条上直接撤销。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('套用')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    // 不管手册空不空，都先留一份「套用前」的快照：即时撤销错过时，还能从版本里回。
    await snapshotWorldManual(db, _draft(), '套用样本前自动备份');
    final applied = await applyWorldSample(db, sample, widget.novelTitle);
    final next = applied.applied;
    _applyToControllers(next);
    final versions = await listWorldManualVersions(db);
    if (!mounted) return;
    setState(() {
      _manual = next;
      _versions = versions;
      _lastApplied = applied;
    });
    _showSampleApplied(applied);
  }

  void _showSampleApplied(WorldSampleApply applied) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 12),
        content: Text(
          applied.created == 0
              ? '已套用「${applied.sampleName}」，没有新建条目'
              : '已套用「${applied.sampleName}」，新建 ${applied.created} 个势力 / 地点',
        ),
        action: SnackBarAction(label: '撤销', onPressed: () => _revertSampleApply(applied)),
      ),
    );
  }

  Future<void> _revertSampleApply(WorldSampleApply applied) async {
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    await revertWorldSampleApply(db, applied, widget.novelTitle);
    await _load();
    if (!mounted) return;
    setState(() => _lastApplied = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          applied.created == 0
              ? '已撤销套用，手册回到套用前'
              : '已撤销套用，手册与这次新建的 ${applied.created} 个势力 / 地点都撤掉了',
        ),
      ),
    );
  }

  Future<void> _deleteSample(BuildContext context, WorldSample sample) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除样本？'),
        content: Text('「${sample.name}」将从我的样本里移除，书里的手册不受影响。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('删除')),
        ],
      ),
    );
    if (confirmed != true) return;
    final db = ref.read(novelContentDatabaseProvider(widget.databasePath!));
    await deleteUserWorldSample(db, sample.id);
    await _load();
  }

  // --- 通用小组件 -----------------------------------------------------------

  Widget _groupTitle(BuildContext context, RevericColors colors, String title, String hint) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: RevericSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: RevericTheme.typographyOf(context).heading2),
          const SizedBox(height: 3),
          Text(hint, style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textMuted)),
        ],
      ),
    );
  }

  Widget _card(RevericColors colors, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.x3l),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.borderSubtle),
      ),
      child: child,
    );
  }

  Widget _labeledField(
    BuildContext context,
    RevericColors colors,
    String label,
    TextEditingController controller,
    int minLines,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textMuted)),
        const SizedBox(height: 4),
        _inlineField(colors, controller, minLines: minLines),
      ],
    );
  }

  Widget _inlineField(
    RevericColors colors,
    TextEditingController controller, {
    String? hint,
    int minLines = 2,
    int maxLines = 8,
  }) {
    return TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      style: RevericTheme.typographyOf(context).bodySmall,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textSubtle),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.lg,
          vertical: RevericSpacing.md,
        ),
        border: OutlineInputBorder(borderSide: BorderSide(color: colors.borderSubtle)),
        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: colors.borderSubtle)),
        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: colors.accent)),
      ),
    );
  }

  Widget _kv(BuildContext context, RevericColors colors, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label, style: RevericTheme.typographyOf(context).uiTiny.copyWith(color: colors.textMuted)),
          ),
          Expanded(
            child: Text(value, style: RevericTheme.typographyOf(context).uiSmall.copyWith(color: colors.textSecondary)),
          ),
        ],
      ),
    );
  }
}
