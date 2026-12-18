// 职责: AI 批量生成进度弹窗 — 在弹窗内执行直调批量任务，展示进度、支持中途取消，
//       并在批次结束后停在结果态，等用户手动关闭才返回结果。
// 关联文件:
//   lib/shared/services/chapter_outline_fill.dart（补齐章纲）
//   lib/shared/services/novel_library_generation.dart（角色/伏笔/素材整批生成）
//   lib/desktop/widgets/workspace/novel_workspace_panel.dart（四个页面级入口）
//   lib/shared/agent/agent_tool_dispatcher.dart（AgentCancellationController）
// 遵循的 Rules:
//   .agents/rules/design-system.md（RevericDialog / RevericTheme token）
//   .agents/rules/error-handling.md（异常消费进结果对象，不以未处理异步错误逃逸）
//   .agents/rules/i18n.md（用户可见文案走 LocaleKeys）
import 'dart:async';

import 'package:flutter/material.dart';

import '../agent/agent_tool_dispatcher.dart';
import '../components/reveric_button.dart';
import '../components/reveric_dialog.dart';
import '../localization/app_localization.dart';
import '../localization/locale_keys.dart';
import '../logger/app_logger.dart';
import '../services/novel_library_generation.dart';
import '../theme/theme.dart';

final _log = AppLogger.forModule('AiBatchProgress');

/// 一次批量生成的结果：完成数 / 总数 / 失败明细 / 是否取消 / 整体异常。
class AiBatchOutcome {
  const AiBatchOutcome({
    required this.done,
    required this.total,
    this.failures = const <String>[],
    this.aborted = false,
    this.error,
  });

  final int done;
  final int total;
  final List<String> failures;
  final bool aborted;
  final Object? error;

  bool get hasFailures => failures.isNotEmpty || error != null;
}

/// 批量任务体：自己汇报进度、检查取消令牌，并把结果整理成 [AiBatchOutcome]。
typedef AiBatchRun =
    Future<AiBatchOutcome> Function(
      void Function(int done, int total) onProgress,
      AgentCancellationToken cancellation,
    );

/// 弹出可取消的批量生成进度弹窗，并在弹窗内执行 [run]。
///
/// 「取消」只置位令牌并进入等待态，真正的收尾交给 [run]（底层服务按令牌
/// 停止后续条目）；批次结束后弹窗切换到结果态显示完成/失败摘要，
/// **不自动关闭**，只有用户点「关闭」才带 [AiBatchOutcome] 返回。
Future<AiBatchOutcome> showAiBatchProgressDialog(
  BuildContext context, {
  required String title,
  required AiBatchRun run,
}) {
  return showRevericDialog<AiBatchOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AiBatchProgressDialog(title: title, run: run),
  ).then(
    (result) =>
        result ??
        const AiBatchOutcome(
          done: 0,
          total: 0,
          aborted: true,
        ),
  );
}

/// 单条失败明细里错误文本的展示上限：网关报错常带长报文，不截断就会把
/// 结果区撑成一大块，反而看不清到底错在哪。
const int _kAiBatchErrorTextLimit = 48;

/// 失败明细的聚合分组：同一错误文本合并成一行。
class _AiBatchFailureGroup {
  _AiBatchFailureGroup(this.error, this.order);

  /// 去掉「标题：」前缀并截断后的错误文本。
  final String error;

  /// 首次出现顺序，计数相同时用它保持稳定排序。
  final int order;

  int count = 1;
}

/// 从「标题：错误」形式的失败明细里取出错误部分，用于按同一错误聚合去重。
String _aiBatchErrorText(String failure) {
  final separator = failure.indexOf('：');
  final error = separator >= 0 ? failure.substring(separator + 1) : failure;
  return _aiBatchClip(error.trim());
}

String _aiBatchClip(String value) {
  if (value.length <= _kAiBatchErrorTextLimit) {
    return value;
  }
  var end = _kAiBatchErrorTextLimit;
  // 别把代理对（emoji 等增补平面字符）切成两半。
  final code = value.codeUnitAt(end - 1);
  if (code >= 0xD800 && code <= 0xDBFF) {
    end -= 1;
  }
  return '${value.substring(0, end)}…';
}

/// 把失败明细按错误文本聚合去重，返回最多 [maxLines] 行摘要。
///
/// 每行形如「错误文本 ×3」；分组数超限时只保留前 [maxLines - 1] 类，
/// 其余条目折成一行「另有 M 条同类错误」，保证整批同错时不会被重复刷屏。
List<String> summarizeAiBatchFailures(
  BuildContext context,
  List<String> failures, {
  int maxLines = 3,
}) {
  if (failures.isEmpty || maxLines <= 0) {
    return const <String>[];
  }
  final groups = <_AiBatchFailureGroup>[];
  final index = <String, _AiBatchFailureGroup>{};
  for (final failure in failures) {
    final error = _aiBatchErrorText(failure);
    final group = index[error];
    if (group == null) {
      final created = _AiBatchFailureGroup(error, groups.length);
      index[error] = created;
      groups.add(created);
    } else {
      group.count += 1;
    }
  }
  groups.sort((a, b) {
    final byCount = b.count.compareTo(a.count);
    return byCount != 0 ? byCount : a.order.compareTo(b.order);
  });
  String label(_AiBatchFailureGroup group) => group.count > 1
      ? '${group.error} ×${group.count}'
      : group.error;
  if (groups.length <= maxLines) {
    return groups.map(label).toList();
  }
  final lines = groups.take(maxLines - 1).map(label).toList();
  // 剩余分组折成一行，条目数按 count 累加，不让失败明细逐条刷屏。
  final rest = groups
      .skip(maxLines - 1)
      .fold<int>(0, (sum, group) => sum + group.count);
  lines.add(
    context.t(LocaleKeys.aiBatchFailedMore, namedArgs: {'count': '$rest'}),
  );
  return lines;
}

class _AiBatchProgressDialog extends StatefulWidget {
  const _AiBatchProgressDialog({required this.title, required this.run});

  final String title;
  final AiBatchRun run;

  @override
  State<_AiBatchProgressDialog> createState() => _AiBatchProgressDialogState();
}

class _AiBatchProgressDialogState extends State<_AiBatchProgressDialog> {
  final AgentCancellationController _controller = AgentCancellationController();

  int? _done;
  int? _total;
  bool _cancelling = false;

  /// 批次结束后的结果；非 null 即进入结果态。
  AiBatchOutcome? _outcome;

  @override
  void initState() {
    super.initState();
    unawaited(_execute());
  }

  @override
  void dispose() {
    _controller.cancel();
    super.dispose();
  }

  Future<void> _execute() async {
    AiBatchOutcome outcome;
    try {
      outcome = await widget.run((done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      }, _controller.token);
    } catch (error, stackTrace) {
      _log.error('AI batch task failed: $error', error: error, stackTrace: stackTrace);
      outcome = AiBatchOutcome(
        done: _done ?? 0,
        total: _total ?? 0,
        aborted: _cancelling,
        error: error,
      );
    }
    if (!mounted) {
      return;
    }
    // 成功 / 部分失败 / 全失败 / 取消都留在弹窗里展示结果，
    // 只剩几秒的 toast 会让用户错过就无从判断这批到底成没成。
    setState(() => _outcome = outcome);
  }

  void _onCancel() {
    if (_cancelling || _outcome != null) return;
    setState(() => _cancelling = true);
    _controller.cancel();
  }

  /// 关闭对话框并把结果回传给调用方。
  ///
  /// 这里刻意不检查 `Navigator.canPop()`：本路由挂着 `PopScope(canPop: false)`，
  /// 只有点「关闭」才允许真正 pop 掉。
  void _onClose() {
    final outcome = _outcome;
    if (outcome == null || !mounted) {
      return;
    }
    Navigator.of(context).pop(outcome);
  }

  /// 运行态：进度条 + 计数，底部只有「取消」。
  Widget _buildRunning(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final total = _total;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.t(LocaleKeys.aiBatchRunningHint),
          style: typo.ui.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: RevericSpacing.md),
        LinearProgressIndicator(
          value: _done != null && total != null && total > 0
              ? _done! / total
              : null,
          minHeight: 4,
          borderRadius: BorderRadius.circular(RevericRadius.small),
          color: colors.accent,
          backgroundColor: colors.surfaceDim,
        ),
        if (_done != null && total != null) ...[
          const SizedBox(height: RevericSpacing.sm),
          Text(
            '$_done / $total',
            textAlign: TextAlign.end,
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
        ],
      ],
    );
  }

  /// 结果态：完成/失败计数 + 聚合去重后的失败摘要 + 整体异常，等用户手动关闭。
  Widget _buildResult(BuildContext context, AiBatchOutcome outcome) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final error = outcome.error;
    final failed = outcome.failures.length + (error != null ? 1 : 0);
    final details = summarizeAiBatchFailures(
      context,
      outcome.failures,
      maxLines: 4,
    );

    return Column(
      key: const ValueKey<String>('ai-batch-result'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          outcome.aborted
              ? context.t(
                  LocaleKeys.aiBatchAbortedSummary,
                  namedArgs: {'done': '${outcome.done}'},
                )
              : context.t(
                  LocaleKeys.aiBatchDoneFailedSummary,
                  namedArgs: {
                    'done': '${outcome.done}',
                    'failed': '$failed',
                  },
                ),
          style: typo.ui.copyWith(color: colors.textPrimary),
        ),
        if (error != null) ...[
          const SizedBox(height: RevericSpacing.sm),
          Text(
            _aiBatchClip(describeGenerationError(error)),
            style: typo.ui.copyWith(color: colors.error),
          ),
        ],
        if (details.isNotEmpty) ...[
          const SizedBox(height: RevericSpacing.md),
          Text(
            context.t(
              LocaleKeys.aiBatchFailedDetail,
              namedArgs: {'detail': details.join('\n')},
            ),
            style: typo.ui.copyWith(color: colors.textSecondary),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final outcome = _outcome;

    return PopScope(
      canPop: false,
      // 结果态下 ESC / 返回键等价于点「关闭」；运行中照旧拦截。
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _outcome == null) {
          return;
        }
        _onClose();
      },
      child: RevericDialog(
        title: widget.title,
        content: outcome == null
            ? _buildRunning(context)
            : _buildResult(context, outcome),
        actions: [
          if (outcome == null)
            RevericButton.secondary(
              label: _cancelling
                  ? context.t(LocaleKeys.aiBatchCancelling)
                  : context.t(LocaleKeys.aiBatchCancel),
              onPressed: _cancelling ? null : _onCancel,
            )
          else
            RevericButton.primary(
              label: context.t(LocaleKeys.commonClose),
              onPressed: _onClose,
            ),
        ],
      ),
    );
  }
}
