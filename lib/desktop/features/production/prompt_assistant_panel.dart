// 职责: AI 提示词助手界面 — 5 模式优化（流式/采用/撤销）、图片反推、视频反推（抽帧+转写）与图层规划入口。
// 关联文件:
//   lib/shared/services/ai/prompt_assistant_service.dart
//   lib/shared/models/production/prompt_assistant.dart
//   lib/shared/models/production/reverse_prompt.dart
//   lib/shared/models/production/image_layers.dart
//   lib/shared/providers/production_prompt_assistant.dart
//   lib/desktop/features/production/node_bar.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/ai_provider.dart' show AiProvider;
import '../../../shared/models/production/image_layers.dart';
import '../../../shared/models/production/image_request.dart';
import '../../../shared/models/production/prompt_assistant.dart';
import '../../../shared/models/production/reverse_prompt.dart';
import '../../../shared/models/storyboard/prompt.dart';
import '../../../shared/agent/agent_tool_dispatcher.dart'
    show AgentCancellationController;
import '../../../shared/providers/production_images.dart';
import '../../../shared/providers/production_prompt_assistant.dart';
import '../../../shared/providers/settings_providers.dart';
import '../../../shared/providers/transcription.dart'
    show transcriptionServiceProvider;
import '../../../shared/providers/video_tasks.dart'
    show referenceStorageServiceProvider;
import '../../../shared/services/ai/prompt_assistant_service.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/image_generate_orchestrator.dart';
import '../../../shared/services/production/layer_generation_service.dart';
import '../../../shared/services/production/layer_orchestrator.dart';
import '../../../shared/theme/theme.dart';
import 'history_region.dart';
import 'image_edit/image_edit_dialog.dart';
import 'prompt_controller.dart';
import 'support.dart';

const Map<String, String> _modeKeys = {
  'expand': 'productionPromptModeExpand',
  'refine': 'productionPromptModeRefine',
  'style': 'productionPromptModeStyle',
  'model-adapt': 'productionPromptModeModel',
  'reference': 'productionPromptModeReference',
};

/// 提示词区域内的「AI 助手」按钮：点开选择 5 种模式之一。
class ProductionPromptAssistantChip extends ConsumerWidget {
  const ProductionPromptAssistantChip({
    super.key,
    required this.controller,
    required this.kind,
    required this.targetModel,
    required this.targetProtocol,
    this.enabled = true,
  });

  final ProductionPromptController controller;
  final PromptGenerationKind kind;
  final String? targetModel;
  final String? targetProtocol;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Builder(
      builder: (context) => RevericButton.text(
        icon: RevericIcons.auto_awesome,
        label: context.t(LocaleKeys.productionPromptAssistant),
        size: RevericButtonSize.compact,
        onPressed: enabled
            ? () {
                final box = context.findRenderObject()! as RenderBox;
                showRevericContextMenu(
                  context: context,
                  position: box.localToGlobal(
                    Offset(0, box.size.height + RevericSpacing.xs),
                  ),
                  entries: [
                    for (final mode in PromptOptimizeMode.values)
                      RevericMenuItem(
                        label: context.t(_modeKeys[mode.value]!),
                        onTap: () => showProductionPromptOptimizeDialog(
                          context,
                          controller: controller,
                          kind: kind,
                          mode: mode,
                          targetModel: targetModel,
                          targetProtocol: targetProtocol,
                        ),
                      ),
                  ],
                );
              }
            : null,
      ),
    );
  }
}

/// 打开 5 模式提示词优化对话框；只有点击「采用」才回填并支持撤销。
Future<void> showProductionPromptOptimizeDialog(
  BuildContext context, {
  required ProductionPromptController controller,
  required PromptGenerationKind kind,
  required PromptOptimizeMode mode,
  String? targetModel,
  String? targetProtocol,
  List<({String title, List<int> bytes, String mimeType})> referenceImages =
      const [],
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _PromptOptimizeDialog(
    controller: controller,
    kind: kind,
    mode: mode,
    targetModel: targetModel,
    targetProtocol: targetProtocol,
    referenceImages: referenceImages,
  ),
);

class _PromptOptimizeDialog extends ConsumerStatefulWidget {
  const _PromptOptimizeDialog({
    required this.controller,
    required this.kind,
    required this.mode,
    required this.targetModel,
    required this.targetProtocol,
    required this.referenceImages,
  });

  final ProductionPromptController controller;
  final PromptGenerationKind kind;
  final PromptOptimizeMode mode;
  final String? targetModel;
  final String? targetProtocol;
  final List<({String title, List<int> bytes, String mimeType})> referenceImages;

  @override
  ConsumerState<_PromptOptimizeDialog> createState() =>
      _PromptOptimizeDialogState();
}

class _PromptOptimizeDialogState extends ConsumerState<_PromptOptimizeDialog> {
  PromptOptimizationRun? _run;
  String _stage = 'idle';
  String _errorCode = '';
  String _streamed = '';
  PromptOptimizationResult? _result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _run?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final service = ref.read(promptAssistantServiceProvider);
    final source = widget.controller.source;
    final labels = StoryboardPrompt.parse(source)
        .parts
        .where((part) => part.isReference)
        .map((part) => part.label)
        .whereType<String>()
        .toList(growable: false);
    final input = PromptOptimizationInput(
      mode: widget.mode,
      kind: widget.kind,
      prompt: source,
      targetModel: widget.targetModel,
      targetProtocol: widget.targetProtocol,
      referenceLabels: labels,
      referenceImages: widget.referenceImages,
    );
    final run = service.optimize(input);
    setState(() {
      _run = run;
      _stage = 'running';
      _streamed = '';
      _result = null;
      _errorCode = '';
    });
    run.updates.listen((update) {
      if (!mounted) return;
      setState(() {
        if (update.delta != null) _streamed += update.delta!;
        if (update.result != null) {
          _result = update.result;
          _stage = 'done';
        }
        if (update.errorCode != null) {
          _errorCode = update.errorCode!;
          _stage = 'error';
        }
      });
    });
  }

  Future<void> _cancel() async {
    await _run?.cancel();
    if (mounted && _stage == 'running') {
      setState(() => _stage = 'cancelled');
    }
  }

  void _adopt(String prompt) {
    final controller = widget.controller;
    final messenger = ScaffoldMessenger.maybeOf(context);
    controller.applyAssistantPrompt(prompt);
    Navigator.of(context).pop();
    final undo = context.t(LocaleKeys.productionPromptUndo);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(context.t(LocaleKeys.productionPromptApplied)),
        action: SnackBarAction(
          label: undo,
          onPressed: controller.undoAssistantPrompt,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final result = _result;
    return RevericDialog(
      title: context.t(_modeKeys[widget.mode.value]!),
      width: 620,
      content: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 460),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.targetModel?.isNotEmpty == true)
                  Text(
                    context.t(
                      LocaleKeys.productionPromptTargetModel,
                      namedArgs: {'model': widget.targetModel!},
                    ),
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                const SizedBox(height: RevericSpacing.sm),
                if (_stage == 'running') ...[
                  Row(
                    children: [
                      const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      Text(
                        context.t(LocaleKeys.productionPromptOptimizing),
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      ),
                      const Spacer(),
                      RevericButton.text(
                        label: context.t(LocaleKeys.commonCancel),
                        size: RevericButtonSize.compact,
                        onPressed: _cancel,
                      ),
                    ],
                  ),
                  const SizedBox(height: RevericSpacing.sm),
                  SelectableText(
                    _streamed,
                    style: typo.uiSmall.copyWith(color: colors.textSecondary),
                  ),
                ] else if (_stage == 'error')
                  Text(
                    _errorText(context, _errorCode),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  )
                else if (_stage == 'cancelled')
                  Text(
                    context.t(LocaleKeys.productionPromptCancelled),
                    style: typo.uiSmall.copyWith(color: colors.textMuted),
                  )
                else if (result != null) ...[
                  if (result.plainTextFallback)
                    Padding(
                      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
                      child: Text(
                        context.t(LocaleKeys.productionPromptFallback),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ),
                  _section(context, LocaleKeys.productionPromptOptimized, result.optimizedPrompt),
                  if (result.negativePrompt.isNotEmpty)
                    _section(context, LocaleKeys.productionPromptNegative, result.negativePrompt),
                  if (result.changes.isNotEmpty)
                    _sectionList(context, LocaleKeys.productionPromptChanges, result.changes),
                  if (result.assumptions.isNotEmpty)
                    _sectionList(context, LocaleKeys.productionPromptAssumptions, result.assumptions),
                  if (result.variants.isNotEmpty) ...[
                    const SizedBox(height: RevericSpacing.sm),
                    Text(
                      context.t(LocaleKeys.productionPromptVariants),
                      style: typo.uiSmallSemibold,
                    ),
                    const SizedBox(height: RevericSpacing.xs),
                    for (final variant in result.variants)
                      Container(
                        margin: const EdgeInsets.only(bottom: RevericSpacing.xs),
                        padding: const EdgeInsets.all(RevericSpacing.sm),
                        decoration: BoxDecoration(
                          border: Border.all(color: colors.borderSubtle),
                          borderRadius: BorderRadius.circular(RevericRadius.medium),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(variant.label, style: typo.uiSmallSemibold),
                            const SizedBox(height: 2),
                            SelectableText(variant.prompt, style: typo.uiSmall),
                            Align(
                              alignment: Alignment.centerRight,
                              child: RevericButton.text(
                                label: context.t(LocaleKeys.productionPromptAdopt),
                                size: RevericButtonSize.compact,
                                onPressed: () => _adopt(variant.prompt),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (_stage == 'error')
          RevericButton.secondary(
            label: context.t(LocaleKeys.commonRetry),
            onPressed: _start,
          ),
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (result != null)
          RevericButton.primary(
            label: context.t(LocaleKeys.productionPromptAdopt),
            onPressed: () => _adopt(result.optimizedPrompt),
          ),
      ],
    );
  }

  Widget _section(BuildContext context, String label, String value) {
    final typo = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.t(label), style: typo.uiSmallSemibold),
          const SizedBox(height: 2),
          SelectableText(
            value,
            style: typo.uiSmall.copyWith(color: colors.textPrimary),
          ),
        ],
      ),
    );
  }

  Widget _sectionList(BuildContext context, String label, List<String> values) {
    final typo = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.t(label), style: typo.uiSmallSemibold),
          for (final value in values)
            Text(
              '· $value',
              style: typo.uiSmall.copyWith(color: colors.textSecondary),
            ),
        ],
      ),
    );
  }

  String _errorText(BuildContext context, String code) {
    if (code == 'not_configured') {
      return context.t(LocaleKeys.productionPromptNoModel);
    }
    if (code == 'no_vision_model') {
      return context.t(LocaleKeys.productionPromptNoVisionModel);
    }
    if (code == 'empty_response') {
      return context.t(LocaleKeys.productionPromptEmpty);
    }
    return context.t(
      LocaleKeys.productionPromptFailed,
      namedArgs: {'detail': code},
    );
  }
}

/// 图片反推：用多模态文本模型描述图片，结果可复制为提示词。
Future<void> showProductionReverseImageDialog(
  BuildContext context, {
  required ProviderContainer ref,
  required Uint8List bytes,
  required String mimeType,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _ReverseImageDialog(
    container: ref,
    bytes: bytes,
    mimeType: mimeType,
  ),
);

class _ReverseImageDialog extends StatefulWidget {
  const _ReverseImageDialog({
    required this.container,
    required this.bytes,
    required this.mimeType,
  });
  final ProviderContainer container;
  final Uint8List bytes;
  final String mimeType;
  @override
  State<_ReverseImageDialog> createState() => _ReverseImageDialogState();
}

class _ReverseImageDialogState extends State<_ReverseImageDialog> {
  String _stage = 'running';
  String _text = '';
  String _error = '';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _stage = 'running';
      _error = '';
    });
    try {
      final service = widget.container.read(promptAssistantServiceProvider);
      final text = await service.describeImage(
        bytes: widget.bytes,
        mimeType: widget.mimeType,
      );
      if (!mounted) return;
      setState(() {
        _text = text;
        _stage = 'done';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = promptAssistantErrorCode(error);
        _stage = 'error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return RevericDialog(
      title: context.t(LocaleKeys.productionReverseImage),
      width: 560,
      content: SizedBox(
        width: 500,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 400),
          child: SingleChildScrollView(
            child: switch (_stage) {
              'running' => Row(
                  children: [
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: RevericSpacing.sm),
                    Text(
                      context.t(LocaleKeys.productionReverseWorking),
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              'error' => Text(
                  _reverseError(context, _error),
                  style: typo.uiSmall.copyWith(color: colors.error),
                ),
              _ => SelectableText(_text, style: typo.uiSmall),
            },
          ),
        ),
      ),
      actions: [
        if (_stage == 'error')
          RevericButton.secondary(
            label: context.t(LocaleKeys.commonRetry),
            onPressed: _run,
          ),
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (_stage == 'done' && _text.isNotEmpty)
          RevericButton.primary(
            label: context.t(LocaleKeys.commonCopy),
            onPressed: () async {
              final messenger = ScaffoldMessenger.maybeOf(context);
              await Clipboard.setData(ClipboardData(text: _text));
              if (!context.mounted) return;
              final copied = context.t(LocaleKeys.commonCopied);
              Navigator.of(context).pop();
              messenger?.showSnackBar(SnackBar(content: Text(copied)));
            },
          ),
      ],
    );
  }
}

/// 视频反推：抽帧 + 可选转写，编译为提示词/分镜表/事实 JSON 并校验展示。
Future<void> showProductionReverseVideoDialog(
  BuildContext context, {
  required ProviderContainer ref,
  required ProductionCanvasService service,
  required AssetRow asset,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _ReverseVideoDialog(
    container: ref,
    service: service,
    asset: asset,
  ),
);

class _ReverseVideoDialog extends ConsumerStatefulWidget {
  const _ReverseVideoDialog({
    required this.container,
    required this.service,
    required this.asset,
  });
  final ProviderContainer container;
  final ProductionCanvasService service;
  final AssetRow asset;

  @override
  ConsumerState<_ReverseVideoDialog> createState() =>
      _ReverseVideoDialogState();
}

class _ReverseVideoDialogState extends ConsumerState<_ReverseVideoDialog> {
  ReversePromptKind _kind = ReversePromptKind.prompt;
  final TextEditingController _transcript = TextEditingController();
  bool _useTranscription = true;
  String _stage = 'idle';
  String _error = '';
  ReverseVideoResult? _result;
  AgentCancellationController? _operation;
  Future<void> _run() async {
    setState(() {
      _stage = 'running';
      _error = '';
      _result = null;
    });
    try {
      final library = widget.service.library;
      final path = library.resolve(widget.asset);
      final info = await library.media.probe(path);
      if (!info.hasVideo) throw Exception('invalid_media');
      var transcript = _transcript.text.trim();
      if (_useTranscription && transcript.isEmpty && info.hasAudio) {
        try {
          final transcription = ref.read(transcriptionServiceProvider);
          final selection = await transcription.selection();
          final operation = AgentCancellationController();
          _operation = operation;
          final output = await transcription.run(
            canvas: widget.service,
            assetId: widget.asset.id,
            selection: selection,
            cancellation: operation.token,
          );
          _operation = null;
          final file = File(library.resolvePath(output.path));
          if (await file.exists()) {
            final raw = await file.readAsString();
            final json = raw.startsWith('{') ? raw : '{}';
            final segments = (jsonDecodeSafe(json)['segments'] as List?) ?? [];
            transcript = segments
                .whereType<Map>()
                .map((item) => '${item['text'] ?? ''}'.trim())
                .where((item) => item.isNotEmpty)
                .join('\n');
          }
        } catch (_) {
          // 转写未配置/失败时仍可仅凭抽帧反推，界面下方会说明。
        }
      }
      final frames = <({Uint8List bytes, double timeSeconds})>[];
      final points = [0.0, 0.25, 0.5, 0.75];
      final durationMs = info.duration.inMilliseconds;
      for (final ratio in points) {
        if (durationMs <= 0) break;
        final frame = await library.media.extractFrame(
          path,
          at: Duration(milliseconds: (durationMs * ratio).round()),
        );
        try {
          frames.add((
            bytes: await frame.file.readAsBytes(),
            timeSeconds: durationMs * ratio / 1000,
          ));
        } finally {
          await frame.dispose();
        }
      }
      final service = ref.read(promptAssistantServiceProvider);
      final result = await service.reverseVideo(
        kind: _kind,
        frames: frames,
        transcript: transcript,
        durationSeconds: durationMs / 1000,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _stage = 'done';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = promptAssistantErrorCode(error);
        _stage = 'error';
      });
    }
  }

  @override
  void dispose() {
    _operation?.cancel();
    _transcript.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final result = _result;
    return RevericDialog(
      title: context.t(LocaleKeys.productionReverseVideo),
      width: 620,
      content: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    for (final kind in ReversePromptKind.values)
                      Padding(
                        padding: const EdgeInsets.only(right: RevericSpacing.xs),
                        child: ChoiceChip(
                          label: Text(
                            context.t(
                              switch (kind) {
                                ReversePromptKind.prompt =>
                                  LocaleKeys.productionReverseKindPrompt,
                                ReversePromptKind.storyboard =>
                                  LocaleKeys.productionReverseKindStoryboard,
                                ReversePromptKind.facts =>
                                  LocaleKeys.productionReverseKindFacts,
                              },
                            ),
                            style: typo.uiTiny,
                          ),
                          selected: _kind == kind,
                          onSelected: (_) => setState(() => _kind = kind),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.sm),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _useTranscription,
                  onChanged: _stage == 'running'
                      ? null
                      : (value) =>
                            setState(() => _useTranscription = value ?? false),
                  title: Text(
                    context.t(LocaleKeys.productionReverseUseTranscription),
                    style: typo.uiSmall,
                  ),
                ),
                TextField(
                  controller: _transcript,
                  enabled: _stage != 'running',
                  maxLines: 3,
                  style: typo.uiSmall,
                  decoration: InputDecoration(
                    hintText: context.t(LocaleKeys.productionReverseTranscriptHint),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: RevericSpacing.sm),
                if (_stage == 'running')
                  Row(
                    children: [
                      const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      Text(
                        context.t(LocaleKeys.productionReverseWorking),
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      ),
                    ],
                  )
                else if (_stage == 'error')
                  Text(
                    _reverseError(context, _error),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  )
                else if (result != null) ...[
                  if (result.summary.isNotEmpty) ...[
                    Text(context.t(LocaleKeys.productionReverseSummary), style: typo.uiSmallSemibold),
                    const SizedBox(height: 2),
                    SelectableText(result.summary, style: typo.uiSmall),
                    const SizedBox(height: RevericSpacing.sm),
                  ],
                  SelectableText(
                    const JsonEncoder.withIndent('  ').convert(result.toJson()),
                    style: typo.uiTiny.copyWith(color: colors.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (_stage == 'done' && result != null)
          RevericButton.secondary(
            label: context.t(LocaleKeys.commonCopy),
            onPressed: () async {
              final messenger = ScaffoldMessenger.maybeOf(context);
              await Clipboard.setData(
                ClipboardData(
                  text: const JsonEncoder.withIndent('  ').convert(result.toJson()),
                ),
              );
              if (!context.mounted) return;
              messenger?.showSnackBar(
                SnackBar(content: Text(context.t(LocaleKeys.commonCopied))),
              );
            },
          ),
        RevericButton.primary(
          label: context.t(
            _stage == 'running'
                ? LocaleKeys.productionReverseWorking
                : LocaleKeys.productionReverseStart,
          ),
          onPressed: _stage == 'running' ? null : _run,
        ),
      ],
    );
  }
}

/// 图层规划失败降级为蒙版重绘后的真实提交：先预检再入队图像任务，
/// 失败通过 [productionRun] 在宿主上下文展示错误提示。
Future<void> submitFallbackMaskRedraw({
  required BuildContext context,
  required ProviderContainer container,
  required ProductionCanvasService service,
  required CanvasNode node,
}) => productionRun(context, () async {
  final preview = await ProductionImageGenerateOrchestrator().preview(
    service,
    node.id,
  );
  final jobs = container.read(imageTaskServiceProvider);
  await jobs.submit(
    novelId: preview.novelId,
    sourceType: preview.sourceType,
    sourceId: preview.sourceId,
    request: preview.request,
  );
});

/// 图层拆分：识图模型给出 2–8 层规划，校验后本地提取为同尺寸图层组。
Future<void> showProductionLayerPlanDialog(
  BuildContext context, {
  required ProviderContainer ref,
  required ProductionCanvasService service,
  required CanvasNode node,
  required Uint8List bytes,
  required String mimeType,
  required String? sourceAssetId,
  ValueChanged<CanvasNode>? onCreated,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _LayerPlanDialog(
    container: ref,
    hostContext: context,
    service: service,
    node: node,
    bytes: bytes,
    mimeType: mimeType,
    sourceAssetId: sourceAssetId,
    onCreated: onCreated,
  ),
);

class _LayerPlanDialog extends ConsumerStatefulWidget {
  const _LayerPlanDialog({
    required this.container,
    required this.hostContext,
    required this.service,
    required this.node,
    required this.bytes,
    required this.mimeType,
    required this.sourceAssetId,
    this.onCreated,
  });
  final ProviderContainer container;
  final BuildContext hostContext;
  final ProductionCanvasService service;
  final CanvasNode node;
  final Uint8List bytes;
  final String mimeType;
  final String? sourceAssetId;
  final ValueChanged<CanvasNode>? onCreated;

  @override
  ConsumerState<_LayerPlanDialog> createState() => _LayerPlanDialogState();
}

class _LayerPlanDialogState extends ConsumerState<_LayerPlanDialog> {
  final TextEditingController _extra = TextEditingController();
  String _stage = 'idle';
  String _error = '';
  ImageLayerPlan? _plan;
  bool _busy = false;

  /// 找到当前图片节点已配置的生成模型；没有则 generate 图层在规划阶段就按降级处理。
  Future<({AiProvider provider, String modelId})?> _generationTarget() async {
    final clipId = widget.node.clipId;
    if (clipId == null) return null;
    final clip = await widget.service.shots.getShot(clipId);
    final providerId = clip?.providerId;
    final modelId = clip?.modelId;
    if (providerId == null || modelId == null || modelId.isEmpty) return null;
    final settings = ref
        .read(appSettingsNotifierProvider)
        .asData
        ?.value
        .aiSettings;
    final provider = settings?.findConfigById(providerId);
    if (provider == null) return null;
    if (!ProductionImageCapabilities(provider, modelId).isSupported) {
      return null;
    }
    return (provider: provider, modelId: modelId);
  }

  Future<void> _planLayers() async {
    setState(() {
      _stage = 'planning';
      _error = '';
      _plan = null;
    });
    try {
      final assistant = ref.read(promptAssistantServiceProvider);
      final target = await _generationTarget();
      final plan = await assistant.planImageLayers(
        bytes: widget.bytes,
        mimeType: widget.mimeType,
        extra: _extra.text.trim(),
        allowGenerate: target != null,
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _stage = 'planned';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = promptAssistantErrorCode(error);
        _stage = 'error';
      });
    }
  }

  Future<void> _create() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    _busy = true;
    try {
      final target = await _generationTarget();
      final storage = ref.read(referenceStorageServiceProvider);
      final LayerGenerationCallback? generator = target == null
          ? null
          : ({required item, required sourceBytes, required mimeType}) =>
                const LayerGenerationService().generate(
                  provider: target.provider,
                  modelId: target.modelId,
                  sourceAssetId: widget.sourceAssetId ?? widget.node.id,
                  sourceBytes: sourceBytes,
                  mimeType: mimeType,
                  item: item,
                  referenceStorage: storage,
                );
      await productionRun(context, () async {
        final result = await recordProductionChange<CanvasNode>(
          context,
          [widget.node.id],
          () => const LayerOrchestrator().createFromPlan(
            service: widget.service,
            source: widget.node,
            sourceBytes: widget.bytes,
            plan: plan,
            sourceAssetId: widget.sourceAssetId,
            mimeType: widget.mimeType,
            generateLayer: generator,
          ).then((value) => value.group),
        );
        if (mounted) {
          widget.onCreated?.call(result);
          Navigator.of(context).pop();
        }
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> _fallbackToMask() async {
    final host = widget.hostContext;
    Navigator.of(context).pop();
    if (!host.mounted) return;
    await showProductionImageEditDialog(
      host,
      service: widget.service,
      node: widget.node,
      onCreated: widget.onCreated,
      initialMask: true,
      onMaskSubmitted: () => submitFallbackMaskRedraw(
        context: host,
        container: widget.container,
        service: widget.service,
        node: widget.node,
      ),
    );
  }

  @override
  void dispose() {
    _extra.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final plan = _plan;
    return RevericDialog(
      title: context.t(LocaleKeys.productionLayerSplit),
      width: 620,
      content: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.t(LocaleKeys.productionLayerPlanHint),
                  style: typo.uiTiny.copyWith(color: colors.textMuted),
                ),
                const SizedBox(height: RevericSpacing.sm),
                TextField(
                  controller: _extra,
                  enabled: _stage != 'planning' && !_busy,
                  style: typo.uiSmall,
                  decoration: InputDecoration(
                    hintText: context.t(LocaleKeys.productionLayerExtraHint),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: RevericSpacing.sm),
                if (_stage == 'planning' || _busy)
                  Row(
                    children: [
                      const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: RevericSpacing.sm),
                      Text(
                        context.t(
                          _busy
                              ? LocaleKeys.productionLayerExtracting
                              : LocaleKeys.productionLayerPlanning,
                        ),
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      ),
                    ],
                  )
                else if (_stage == 'error')
                  Text(
                    _layerError(context, _error),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  )
                else if (plan != null) ...[
                  if (plan.degraded)
                    Padding(
                      padding: const EdgeInsets.only(bottom: RevericSpacing.xs),
                      child: Text(
                        context.t(LocaleKeys.productionLayerDegraded),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ),
                  for (final layer in plan.layers)
                    Container(
                      margin: const EdgeInsets.only(bottom: RevericSpacing.xs),
                      padding: const EdgeInsets.all(RevericSpacing.sm),
                      decoration: BoxDecoration(
                        border: Border.all(color: colors.borderSubtle),
                        borderRadius: BorderRadius.circular(RevericRadius.medium),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${layer.index + 1}. ${layer.name}'
                            ' · ${layer.extraction.value}',
                            style: typo.uiSmallSemibold,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            layer.description,
                            style: typo.uiTiny.copyWith(color: colors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (_stage == 'error')
          RevericButton.secondary(
            label: context.t(LocaleKeys.productionLayerFallbackMask),
            onPressed: _busy ? null : _fallbackToMask,
          ),
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonClose),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
        RevericButton.secondary(
          label: context.t(
            _stage == 'idle'
                ? LocaleKeys.productionLayerPlan
                : LocaleKeys.commonRetry,
          ),
          onPressed: _stage == 'planning' || _busy ? null : _planLayers,
        ),
        if (plan != null)
          RevericButton.primary(
            label: context.t(LocaleKeys.productionLayerCreate),
            onPressed: _busy ? null : _create,
          ),
      ],
    );
  }
}

String _reverseError(BuildContext context, String code) {
  if (code == 'not_configured') return context.t(LocaleKeys.productionPromptNoModel);
  if (code == 'no_vision_model') return context.t(LocaleKeys.productionPromptNoVisionModel);
  if (code == 'empty_response') return context.t(LocaleKeys.productionPromptEmpty);
  return context.t(LocaleKeys.productionPromptFailed, namedArgs: {'detail': code});
}

String _layerError(BuildContext context, String code) {
  if (code.startsWith('layer_plan:')) {
    final reason = code.substring('layer_plan:'.length);
    if (reason == 'cannot_plan') {
      return context.t(LocaleKeys.productionLayerCannotPlan);
    }
    if (reason == 'layer_count') {
      return context.t(LocaleKeys.productionLayerBadCount);
    }
    return context.t(LocaleKeys.productionLayerBadPlan);
  }
  return _reverseError(context, code);
}

Map<String, dynamic> jsonDecodeSafe(String raw) {
  try {
    final decoded = const JsonDecoder().convert(raw);
    return decoded is Map<String, dynamic> ? decoded : const {};
  } on FormatException {
    return const {};
  }
}
