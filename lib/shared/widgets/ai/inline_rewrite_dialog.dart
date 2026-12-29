// 职责: 原地 AI 改写预览弹窗 — 复用 BYOK 一次性模型连接流式生成，支持预览微调后直接替换/插入或转入对话。
// 关联文件:
//   lib/shared/providers/production_prompt_assistant.dart
//   lib/shared/services/ai/prompt_assistant_service.dart
//   lib/desktop/widgets/workspace/chapter_editor.dart
//   lib/shared/widgets/screenplay/document_rows.dart
//   lib/desktop/features/screenplay/script.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/agent_config.dart';
import '../../agent/client.dart';
import '../../agent/message.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_dialog.dart';
import '../../providers/production_prompt_assistant.dart';
import '../../services/ai/prompt_assistant_service.dart';
import '../../theme/theme.dart';

enum InlineRewriteAction { replace, insertBelow }

class InlineRewriteResult {
  const InlineRewriteResult({required this.action, required this.text});

  final InlineRewriteAction action;
  final String text;
}

/// 打开原地 AI 改写预览弹窗。
///
/// 返回用户确认的 [InlineRewriteResult]；取消或转入对话时返回 `null`。
Future<InlineRewriteResult?> showInlineRewriteDialog(
  BuildContext context, {
  required String title,
  required String originalText,
  required String instruction,
  String systemPrompt =
      '你是专业的中文小说与短剧编辑。请严格按用户指令改写或修复提供的片段，'
          '只输出改写后的正文，不要添加任何解释、前缀、标题或 Markdown 代码块。',
  bool allowInsertBelow = true,
  VoidCallback? onEscalateToChat,
}) {
  return showRevericDialog<InlineRewriteResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _InlineRewriteDialog(
      title: title,
      originalText: originalText,
      instruction: instruction,
      systemPrompt: systemPrompt,
      allowInsertBelow: allowInsertBelow,
      onEscalateToChat: onEscalateToChat,
    ),
  );
}

class _InlineRewriteDialog extends ConsumerStatefulWidget {
  const _InlineRewriteDialog({
    required this.title,
    required this.originalText,
    required this.instruction,
    required this.systemPrompt,
    required this.allowInsertBelow,
    this.onEscalateToChat,
  });

  final String title;
  final String originalText;
  final String instruction;
  final String systemPrompt;
  final bool allowInsertBelow;
  final VoidCallback? onEscalateToChat;

  @override
  ConsumerState<_InlineRewriteDialog> createState() =>
      _InlineRewriteDialogState();
}

class _InlineRewriteDialogState extends ConsumerState<_InlineRewriteDialog> {
  final TextEditingController _resultController = TextEditingController();
  PromptAssistantConnection? _activeConnection;
  bool _generating = false;
  bool _disposed = false;
  int _runToken = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_generate());
  }

  @override
  void dispose() {
    _disposed = true;
    _runToken++;
    final conn = _activeConnection;
    _activeConnection = null;
    if (conn != null) {
      unawaited(conn.close());
    }
    _resultController.dispose();
    super.dispose();
  }

  Future<void> _stopGeneration() async {
    _runToken++;
    final conn = _activeConnection;
    _activeConnection = null;
    if (conn != null) {
      await conn.close();
    }
    if (mounted && _generating) {
      setState(() => _generating = false);
    }
  }

  Future<void> _generate() async {
    final token = ++_runToken;
    final prevConn = _activeConnection;
    _activeConnection = null;
    if (prevConn != null) {
      await prevConn.close();
    }
    if (!mounted || _disposed || token != _runToken) {
      return;
    }
    setState(() {
      _generating = true;
      _error = null;
      _resultController.clear();
    });

    final opener = ref.read(promptAssistantClientOpenerProvider);
    final opened = await opener(vision: false);
    if (!mounted || _disposed || token != _runToken) {
      await opened.connection?.close();
      return;
    }
    final conn = opened.connection;
    if (conn == null) {
      setState(() {
        _generating = false;
        _error = opened.unavailableReason == 'not_configured'
            ? '尚未配置对话模型，请先在设置中配置 AI 模型（也可点击下方「转入对话」）。'
            : '当前模型暂不可用，请稍后重试。';
      });
      return;
    }
    _activeConnection = conn;

    final userPrompt =
        '${widget.instruction}\n\n【原文】\n${widget.originalText}';
    final messages = <AgentMessage>[
      AgentMessage.system(
        id: 'inline_rewrite_system',
        content: widget.systemPrompt,
      ),
      AgentMessage.user(
        id: 'inline_rewrite_user',
        content: userPrompt,
      ),
    ];
    final buffer = StringBuffer();
    try {
      final stream = conn.client.chatStream(
        messages: messages,
        options: AgentConfig(
          temperature: 0.5,
          enableTemperature: true,
          maxTokens: 2048,
        ),
      );
      await for (final event in stream) {
        if (_disposed || token != _runToken) {
          break;
        }
        switch (event) {
          case TextDelta(:final text):
            if (text.isEmpty) continue;
            buffer.write(text);
            if (mounted) {
              _resultController.text = buffer.toString();
            }
          case StreamError(:final message):
            if (mounted && token == _runToken) {
              setState(() => _error = '生成失败：$message');
            }
          case StreamComplete():
          case StreamCancelled():
            break;
          default:
            break;
        }
      }
      if (mounted &&
          token == _runToken &&
          _error == null &&
          _resultController.text.trim().isEmpty) {
        setState(() => _error = '模型未返回内容，请重试。');
      }
    } catch (error) {
      if (mounted && token == _runToken) {
        setState(() => _error = '生成失败：$error');
      }
    } finally {
      if (identical(_activeConnection, conn)) {
        _activeConnection = null;
      }
      await conn.close();
      if (mounted && !_disposed && token == _runToken) {
        setState(() => _generating = false);
      }
    }
  }

  void _finish(InlineRewriteAction action) {
    final text = _resultController.text.trim();
    if (text.isEmpty) {
      return;
    }
    Navigator.of(context).pop(InlineRewriteResult(action: action, text: text));
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final hasResult = _resultController.text.trim().isNotEmpty;

    return RevericDialog(
      width: 640,
      title: widget.title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '原文',
            style: typo.uiSmallSemibold.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.xs),
          Container(
            constraints: const BoxConstraints(maxHeight: 120),
            padding: const EdgeInsets.all(RevericSpacing.md),
            decoration: BoxDecoration(
              color: colors.surfaceDim,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                widget.originalText,
                style: typo.bodySmall.copyWith(color: colors.textSecondary),
              ),
            ),
          ),
          const SizedBox(height: RevericSpacing.lg),
          Row(
            children: [
              Text(
                _generating ? 'AI 改写中…' : '改写结果（可微调）',
                style: typo.uiSmallSemibold.copyWith(color: colors.textMuted),
              ),
              const SizedBox(width: RevericSpacing.sm),
              if (_generating)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                ),
              const Spacer(),
              if (_generating)
                RevericButton.text(
                  size: RevericButtonSize.compact,
                  label: '停止',
                  onPressed: () => unawaited(_stopGeneration()),
                )
              else
                RevericButton.text(
                  size: RevericButtonSize.compact,
                  label: '重新生成',
                  icon: RevericIcons.auto_awesome,
                  onPressed: () => unawaited(_generate()),
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.xs),
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(RevericSpacing.sm),
              decoration: BoxDecoration(
                color: colors.error.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(RevericRadius.small),
              ),
              child: Text(
                _error!,
                style: typo.uiTiny.copyWith(color: colors.error),
              ),
            ),
            const SizedBox(height: RevericSpacing.xs),
          ],
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _resultController,
            builder: (context, _, _) => TextField(
              controller: _resultController,
              minLines: 4,
              maxLines: 10,
              readOnly: _generating,
              style: typo.bodySmall.copyWith(color: colors.textPrimary),
              decoration: InputDecoration(
                hintText: _generating ? '正在生成建议…' : '改写结果将显示在这里',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(RevericRadius.medium),
                  borderSide: BorderSide(color: colors.borderInput),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        if (widget.onEscalateToChat != null)
          RevericButton.text(
            size: RevericButtonSize.compact,
            label: '转入对话',
            onPressed: () {
              unawaited(_stopGeneration());
              Navigator.of(context).pop();
              widget.onEscalateToChat!();
            },
          ),
        RevericButton.secondary(
          size: RevericButtonSize.compact,
          label: '取消',
          onPressed: () {
            unawaited(_stopGeneration());
            Navigator.of(context).pop();
          },
        ),
        if (widget.allowInsertBelow)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _resultController,
            builder: (context, value, _) => RevericButton.secondary(
              size: RevericButtonSize.compact,
              label: '插入下方',
              onPressed: !_generating && value.text.trim().isNotEmpty
                  ? () => _finish(InlineRewriteAction.insertBelow)
                  : null,
            ),
          ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _resultController,
          builder: (context, value, _) => RevericButton.primary(
            size: RevericButtonSize.compact,
            label: '替换原文',
            onPressed: !_generating && (value.text.trim().isNotEmpty || hasResult)
                ? () => _finish(InlineRewriteAction.replace)
                : null,
          ),
        ),
      ],
    );
  }
}
