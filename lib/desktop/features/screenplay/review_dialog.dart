// 职责: 剧本体检 —— 把大纲 14 门与剧本 10 门的判定结果显示成一个可滚动的清单。
//
// 说明: 门规则与判定在 lib/shared/services/review/ 下（纯函数 + 装载器），
//       这里只负责跑一次、分组、着色。诊断只出清单，不改任何正文。
//
// 关联文件:
//   lib/shared/services/review/outline_gates.dart
//   lib/shared/services/review/outline_gate_loader.dart
//   lib/shared/services/review/script_gates.dart
//   lib/shared/services/review/script_gate_loader.dart
//   lib/shared/providers/novel_providers.dart
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/screenplay.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/review/continuity_gates.dart';
import '../../../shared/services/review/outline_gate_loader.dart';
import '../../../shared/services/review/outline_gates.dart';
import '../../../shared/services/review/script_gate_loader.dart';
import '../../../shared/services/review/script_gates.dart';
import '../../../shared/services/review/storyboard_gate_loader.dart';
import '../../../shared/services/review/storyboard_gates.dart';
import '../../../shared/theme/theme.dart';

Future<void> showScreenplayReviewDialog(
  BuildContext context, {
  required String databasePath,
  ValueChanged<OutlineGateResult>? onFixGate,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog(
    child: SizedBox(
      width: 640,
      height: 560,
      child: ScreenplayReviewPanel(
        databasePath: databasePath,
        onFixGate: onFixGate,
      ),
    ),
  ),
);

/// 体检结果：四组门 + 统计。
class ScreenplayReviewResult {
  const ScreenplayReviewResult({
    required this.outline,
    required this.script,
    required this.storyboard,
    this.continuity = const [],
  });

  final List<OutlineGateResult> outline;
  final List<OutlineGateResult> script;
  final List<OutlineGateResult> storyboard;
  final List<OutlineGateResult> continuity;

  List<OutlineGateResult> get all => [
    ...outline,
    ...script,
    ...storyboard,
    ...continuity,
  ];

  int get total => all.length;
  int get failures => all.where((gate) => gate.failed).length;
  int get skipped => all.where((gate) => gate.skipped).length;
  int get passed => total - failures - skipped;
}

class ScreenplayReviewPanel extends ConsumerStatefulWidget {
  const ScreenplayReviewPanel({
    super.key,
    required this.databasePath,
    this.onFixGate,
  });

  final String databasePath;
  final ValueChanged<OutlineGateResult>? onFixGate;

  @override
  ConsumerState<ScreenplayReviewPanel> createState() =>
      _ScreenplayReviewPanelState();
}

class _ScreenplayReviewPanelState extends ConsumerState<ScreenplayReviewPanel> {
  late final Future<ScreenplayReviewResult?> _future = _load();

  Future<ScreenplayReviewResult?> _load() async {
    final database = ref.read(novelContentDatabaseProvider(widget.databasePath));
    final root = await database.screenplayDao.getRoot();
    if (root == null) {
      return null;
    }
    final outline = evaluateOutlineGates(
      await OutlineGateSource(database).load(root.id),
    );
    final script = evaluateScriptGates(
      await ScriptGateSource(database).load(root.id),
    );
    final storyboard = evaluateStoryboardGates(
      await StoryboardGateSource(database).load(root.id),
    );
    final continuity = evaluateContinuityGates(
      await ContinuityGateSource(database).load(root.id),
    );
    return ScreenplayReviewResult(
      outline: outline,
      script: script,
      storyboard: storyboard,
      continuity: continuity,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return FutureBuilder<ScreenplayReviewResult?>(
      future: _future,
      builder: (context, snapshot) {
        final result = snapshot.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RevericSpacing.x3l,
                RevericSpacing.xl,
                RevericSpacing.md,
                RevericSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t(LocaleKeys.screenplayReviewTitle),
                      style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                    ),
                  ),
                  if (result != null)
                    Text(
                      context.t(
                        LocaleKeys.screenplayReviewSummary,
                        namedArgs: {
                          'passed': '${result.passed}',
                          'failed': '${result.failures}',
                          'skipped': '${result.skipped}',
                        },
                      ),
                      style: typo.uiSmall.copyWith(color: colors.textSecondary),
                    ),
                  const SizedBox(width: RevericSpacing.sm),
                  IconButton(
                    tooltip: context.t(LocaleKeys.screenplayReviewClose),
                    icon: Icon(
                      Icons.close,
                      size: 18,
                      color: colors.textSecondary,
                    ),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.borderSubtle),
            Expanded(child: _buildBody(context, snapshot, result)),
          ],
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    AsyncSnapshot<ScreenplayReviewResult?> snapshot,
    ScreenplayReviewResult? result,
  ) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    if (snapshot.connectionState != ConnectionState.done) {
      return const Center(child: CircularProgressIndicator());
    }
    if (snapshot.hasError) {
      return Center(
        child: Text(
          '${snapshot.error}',
          style: typo.bodySmall.copyWith(color: colors.error),
        ),
      );
    }
    if (result == null) {
      return Center(
        child: Text(
          context.t(LocaleKeys.screenplayReviewEmpty),
          style: typo.bodySmall.copyWith(color: colors.textMuted),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        RevericSpacing.md,
        RevericSpacing.x3l,
        RevericSpacing.xl,
      ),
      children: [
        _buildGroup(
          context,
          context.t(LocaleKeys.screenplayReviewGroupOutline),
          result.outline,
        ),
        const SizedBox(height: RevericSpacing.xl),
        _buildGroup(
          context,
          context.t(LocaleKeys.screenplayReviewGroupScript),
          result.script,
        ),
        const SizedBox(height: RevericSpacing.xl),
        _buildGroup(
          context,
          context.t(LocaleKeys.screenplayReviewGroupStoryboard),
          result.storyboard,
        ),
        if (result.continuity.isNotEmpty) ...[
          const SizedBox(height: RevericSpacing.xl),
          _buildGroup(
            context,
            context.t(LocaleKeys.screenplayReviewGroupContinuity),
            result.continuity,
          ),
        ],
      ],
    );
  }

  Widget _buildGroup(
    BuildContext context,
    String title,
    List<OutlineGateResult> gates,
  ) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: typo.uiSmallSemibold.copyWith(color: colors.textMuted)),
        const SizedBox(height: RevericSpacing.xs),
        for (final gate in gates) _buildRow(context, gate),
      ],
    );
  }

  Widget _buildRow(BuildContext context, OutlineGateResult gate) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final (icon, color) = switch (gate.status) {
      OutlineGateStatus.pass => (Icons.check_circle_outline, colors.success),
      OutlineGateStatus.fail => (Icons.error_outline, colors.error),
      OutlineGateStatus.skipped => (
        Icons.remove_circle_outline,
        colors.textMuted,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: RevericSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  gate.label,
                  style: typo.uiSmall.copyWith(
                    color: gate.failed ? colors.textPrimary : colors.textSecondary,
                  ),
                ),
                if (gate.detail.isNotEmpty)
                  Text(
                    gate.detail,
                    style: typo.uiTiny.copyWith(
                      color: gate.failed ? colors.error : colors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          if (gate.failed && widget.onFixGate != null) ...[
            const SizedBox(width: RevericSpacing.sm),
            TextButton(
              onPressed: () {
                Navigator.of(context).maybePop();
                widget.onFixGate!(gate);
              },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.sm,
                  vertical: 2,
                ),
                minimumSize: Size.zero,
              ),
              child: Text(
                context.t(LocaleKeys.screenplayReviewFixAction),
                style: typo.uiTiny.copyWith(color: colors.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }
}