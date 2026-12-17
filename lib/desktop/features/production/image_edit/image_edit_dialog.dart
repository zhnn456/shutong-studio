// 职责: 图片节点本地编辑器 — 裁切、标注（画笔/矩形/箭头/文字）、本地调色（预设+实时预览+按住对比）
//       与局部重绘蒙版编辑；不依赖模型配置，产物保存为新节点或无损调色节点。
// 关联文件:
//   lib/shared/services/production/image_edit_service.dart
//   lib/shared/services/production/image_edit_orchestrator.dart
//   lib/shared/models/production/image_edit.dart
//   lib/desktop/features/production/node_bar.dart
//   lib/desktop/features/production/history_region.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/i18n.md
//   .agents/rules/widget-decomposition.md

import 'dart:async';
import 'dart:typed_data';

import 'dart:isolate';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../shared/components/reveric_button.dart';
import '../../../../shared/components/reveric_dialog.dart';
import '../../../../shared/database/novel_content_database.dart' show CanvasNode;
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/models/production/image_edit.dart';
import '../../../../shared/services/production/canvas_service.dart';
import '../../../../shared/services/production/image_edit_orchestrator.dart';
import '../../../../shared/services/production/image_edit_service.dart';
import '../../../../shared/theme/theme.dart';
import '../history_region.dart';
import '../support.dart';

const List<int> _annotationColors = [
  0xFFFF3B30,
  0xFFFF9500,
  0xFFFFCC00,
  0xFF34C759,
  0xFF007AFF,
  0xFFFFFFFF,
  0xFF000000,
];

enum _EditTab { crop, annotate, grade, mask }

Future<void> showProductionImageEditDialog(
  BuildContext context, {
  required ProductionCanvasService service,
  required CanvasNode node,
  ValueChanged<CanvasNode>? onCreated,
  bool initialMask = false,
  Future<void> Function()? onMaskSubmitted,
}) => showRevericDialog<void>(
  context: context,
  builder: (_) => _ImageEditDialog(
    service: service,
    node: node,
    onCreated: onCreated,
    initialMask: initialMask,
    onMaskSubmitted: onMaskSubmitted,
  ),
);

class _ImageEditDialog extends HookConsumerWidget {
  const _ImageEditDialog({
    required this.service,
    required this.node,
    this.onCreated,
    this.initialMask = false,
    this.onMaskSubmitted,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final ValueChanged<CanvasNode>? onCreated;
  final bool initialMask;
  final Future<void> Function()? onMaskSubmitted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    const orchestrator = ImageEditOrchestrator();
    const pixel = ImageEditService();
    final existingGrade = ColorGradeSource.tryParse(
      node.metadata?[imageEditMetadataKey],
    );
    final loaded = useFuture(
      useMemoized(() async {
        if (existingGrade != null) {
          return orchestrator.loadAsset(service, existingGrade.sourceAssetId);
        }
        return orchestrator.load(service, node);
      }, [service, node.id, existingGrade?.sourceAssetId]),
      preserveState: false,
    );
    final sourceBytes = loaded.data?.bytes;
    final sourceAssetId =
        existingGrade?.sourceAssetId ?? loaded.data?.asset.id ?? '';
    final size = useMemoized(
      () => sourceBytes == null ? null : pixel.readSize(sourceBytes),
      [sourceBytes],
    );

    final tab = useState(initialMask ? _EditTab.mask : _EditTab.grade);
    final busy = useState(false);
    // 裁切：归一化边界。
    final cropLeft = useState(0.0);
    final cropTop = useState(0.0);
    final cropRight = useState(1.0);
    final cropBottom = useState(1.0);
    // 标注。
    final annotations = useState<List<ImageAnnotation>>([]);
    final tool = useState(ImageAnnotationKind.brush);
    final color = useState(_annotationColors.first);
    final strokeWidth = useState(6.0);
    final text = useState('');
    final draftPoints = useRef(<({double x, double y})>[]);
    // 调色：预览字节异步生成；按住时显示原图。
    final grade = useState(existingGrade?.grade ?? ColorGrade.neutral);
    final previewBytes = useState<Uint8List?>(null);
    final previewing = useState(false);
    final comparing = useState(false);
    useEffect(() {
      if (sourceBytes == null) return null;
      if (grade.value.isNeutral) {
        previewBytes.value = sourceBytes;
        previewing.value = false;
        return null;
      }
      var alive = true;
      previewing.value = true;
      final bytes = sourceBytes;
      final target = grade.value;
      Future<void>(() async {
        try {
          final result = await Isolate.run(
            () => const ImageEditService().colorGrade(bytes, target),
          );
          if (alive) {
            previewBytes.value = result;
            previewing.value = false;
          }
        } catch (_) {
          if (alive) previewing.value = false;
        }
      });
      return () => alive = false;
    }, [sourceBytes, grade.value.brightness, grade.value.contrast,
        grade.value.saturation, grade.value.hue]);
    // 蒙版。
    final maskStrokes = useState<List<MaskStroke>>([]);
    final maskErase = useState(false);
    final maskBrush = useState(40.0);

    final preview = comparing.value ? sourceBytes : previewBytes.value ?? sourceBytes;

    Future<void> save() async {
      if (sourceBytes == null || size == null || busy.value) return;
      busy.value = true;
      try {
        await productionRun(context, () async {
          CanvasNode? created;
          switch (tab.value) {
            case _EditTab.crop:
              final rect = normalizedCropRect(
                left: cropLeft.value,
                top: cropTop.value,
                right: cropRight.value,
                bottom: cropBottom.value,
                width: size.width,
                height: size.height,
              );
              final bytes = await Isolate.run(
                () => const ImageEditService().crop(
                  sourceBytes,
                  x: rect.left.round(),
                  y: rect.top.round(),
                  width: rect.width.round(),
                  height: rect.height.round(),
                ),
              );
              created = await recordProductionChange<CanvasNode>(
                context,
                [node.id],
                () => orchestrator.saveAsNewNode(
                  service,
                  source: node,
                  bytes: bytes,
                  name: context.t(
                    LocaleKeys.productionImageNameCrop,
                    namedArgs: {'title': node.title},
                  ),
                ),
              );
              break;
            case _EditTab.annotate:
              if (annotations.value.isEmpty) return;
              final items = annotations.value;
              final bytes = await Isolate.run(
                () => const ImageEditService().annotate(sourceBytes, items),
              );
              created = await recordProductionChange<CanvasNode>(
                context,
                [node.id],
                () => orchestrator.saveAsNewNode(
                  service,
                  source: node,
                  bytes: bytes,
                  name: context.t(
                    LocaleKeys.productionImageNameAnnotate,
                    namedArgs: {'title': node.title},
                  ),
                ),
              );
              break;
            case _EditTab.grade:
              final target = grade.value;
              final bytes = target.isNeutral
                  ? sourceBytes
                  : await Isolate.run(
                      () => const ImageEditService().colorGrade(
                        sourceBytes,
                        target,
                      ),
                    );
              created = await recordProductionChange<CanvasNode>(
                context,
                [node.id],
                () => orchestrator.saveColorGrade(
                  service: service,
                  source: node,
                  sourceAssetId: sourceAssetId,
                  grade: target,
                  gradedBytes: bytes,
                  name: existingGrade != null
                      ? node.title
                      : context.t(
                          LocaleKeys.productionImageNameGrade,
                          namedArgs: {'title': node.title},
                        ),
                ),
              );
              break;
            case _EditTab.mask:
              final maskBytes = await Isolate.run(
                () => const ImageEditService().renderMask(
                  width: size.width,
                  height: size.height,
                  strokes: maskStrokes.value,
                ),
              );
              final providerMask = await Isolate.run(
                () => const ImageEditService().toProviderMask(maskBytes),
              );
              final asset = await orchestrator.importBytes(
                service,
                providerMask,
                name: '${node.title}_mask',
              );
              created = await recordProductionChange<CanvasNode>(
                context,
                [node.id],
                () => service.updateNodeMetadata(
                  node.id,
                  (metadata) => {
                    ...?metadata,
                    'inpaintMask': {
                      'assetId': asset.id,
                      'createdAt': DateTime.now().toUtc().toIso8601String(),
                    },
                  },
                ),
              );
              await onMaskSubmitted?.call();
              break;
          }
          if (context.mounted) {
            onCreated?.call(created);
            Navigator.of(context).pop();
          }
        });
      } finally {
        busy.value = false;
      }
    }

    return RevericDialog(
      title: existingGrade != null
          ? context.t(LocaleKeys.productionImageGradeNode)
          : context.t(LocaleKeys.productionImageEdit),
      width: 860,
      content: SizedBox(
        height: 520,
        child: loaded.hasError
            ? Center(
                child: Text(
                  context.t(LocaleKeys.mediaPreviewFailed),
                  style: typo.uiSmall.copyWith(color: colors.error),
                ),
              )
            : sourceBytes == null || size == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      for (final item in _EditTab.values)
                        Padding(
                          padding: const EdgeInsets.only(
                            right: RevericSpacing.xs,
                          ),
                          child: RevericButton.text(
                            label: context.t(_tabLabel(item)),
                            size: RevericButtonSize.compact,
                            onPressed: () => tab.value = item,
                          ),
                        ),
                      const Spacer(),
                      if (tab.value == _EditTab.grade)
                        GestureDetector(
                          onLongPressStart: (_) => comparing.value = true,
                          onLongPressEnd: (_) => comparing.value = false,
                          onLongPressCancel: () => comparing.value = false,
                          child: RevericButton.text(
                            icon: RevericIcons.lock_open_outlined,
                            label: context.t(LocaleKeys.productionImageCompareHold),
                            size: RevericButtonSize.compact,
                            onPressed: () {},
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: RevericSpacing.sm),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _EditorPreview(
                            bytes: preview ?? sourceBytes,
                            size: size,
                            tab: tab.value,
                            annotations: annotations.value,
                            draftPoints: draftPoints.value,
                            tool: tool.value,
                            color: color.value,
                            strokeWidth: strokeWidth.value,
                            text: text.value,
                            crop: (
                              left: cropLeft.value,
                              top: cropTop.value,
                              right: cropRight.value,
                              bottom: cropBottom.value,
                            ),
                            maskStrokes: maskStrokes.value,
                            maskErase: maskErase.value,
                            maskBrush: maskBrush.value,
                            busy: previewing.value || busy.value,
                            onPanStart: (point) {
                              if (tab.value == _EditTab.annotate) {
                                draftPoints.value = [point];
                              } else if (tab.value == _EditTab.mask) {
                                maskStrokes.value = [
                                  ...maskStrokes.value,
                                  MaskStroke(
                                    points: [point],
                                    brushSize: maskBrush.value,
                                    erase: maskErase.value,
                                  ),
                                ];
                              }
                            },
                            onPanUpdate: (point) {
                              if (tab.value == _EditTab.annotate) {
                                draftPoints.value = [...draftPoints.value, point];
                              } else if (tab.value == _EditTab.mask &&
                                  maskStrokes.value.isNotEmpty) {
                                final strokes = [...maskStrokes.value];
                                final last = strokes.removeLast();
                                strokes.add(
                                  MaskStroke(
                                    points: [...last.points, point],
                                    brushSize: last.brushSize,
                                    erase: last.erase,
                                  ),
                                );
                                maskStrokes.value = strokes;
                              }
                            },
                            onPanEnd: () {
                              if (tab.value == _EditTab.annotate &&
                                  draftPoints.value.isNotEmpty &&
                                  tool.value != ImageAnnotationKind.text) {
                                annotations.value = [
                                  ...annotations.value,
                                  ImageAnnotation(
                                    kind: tool.value,
                                    color: color.value,
                                    strokeWidth: strokeWidth.value,
                                    points: draftPoints.value,
                                  ),
                                ];
                              }
                              draftPoints.value = [];
                            },
                            onTap: (point) {
                              if (tab.value == _EditTab.annotate &&
                                  tool.value == ImageAnnotationKind.text &&
                                  text.value.trim().isNotEmpty) {
                                annotations.value = [
                                  ...annotations.value,
                                  ImageAnnotation(
                                    kind: ImageAnnotationKind.text,
                                    color: color.value,
                                    strokeWidth: strokeWidth.value,
                                    points: [point],
                                    text: text.value.trim(),
                                    fontSize: strokeWidth.value * 6,
                                  ),
                                ];
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: RevericSpacing.md),
                        SizedBox(
                          width: 220,
                          child: _buildInspector(
                            context,
                            tab: tab,
                            cropLeft: cropLeft,
                            cropTop: cropTop,
                            cropRight: cropRight,
                            cropBottom: cropBottom,
                            annotations: annotations,
                            tool: tool,
                            color: color,
                            strokeWidth: strokeWidth,
                            text: text,
                            grade: grade,
                            maskStrokes: maskStrokes,
                            maskErase: maskErase,
                            maskBrush: maskBrush,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: tab.value == _EditTab.grade && existingGrade != null
              ? context.t(LocaleKeys.productionImageGradeUpdate)
              : context.t(LocaleKeys.productionImageSaveAsNode),
          onPressed: sourceBytes == null || busy.value ? null : save,
        ),
      ],
    );
  }

  String _tabLabel(_EditTab item) => switch (item) {
    _EditTab.crop => LocaleKeys.productionImageCrop,
    _EditTab.annotate => LocaleKeys.productionImageAnnotate,
    _EditTab.grade => LocaleKeys.productionImageGrade,
    _EditTab.mask => LocaleKeys.productionImageMask,
  };

  Widget _buildInspector(
    BuildContext context, {
    required ValueNotifier<_EditTab> tab,
    required ValueNotifier<double> cropLeft,
    required ValueNotifier<double> cropTop,
    required ValueNotifier<double> cropRight,
    required ValueNotifier<double> cropBottom,
    required ValueNotifier<List<ImageAnnotation>> annotations,
    required ValueNotifier<ImageAnnotationKind> tool,
    required ValueNotifier<int> color,
    required ValueNotifier<double> strokeWidth,
    required ValueNotifier<String> text,
    required ValueNotifier<ColorGrade> grade,
    required ValueNotifier<List<MaskStroke>> maskStrokes,
    required ValueNotifier<bool> maskErase,
    required ValueNotifier<double> maskBrush,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.xxs),
      child: Text(
        text,
        style: typo.uiTiny.copyWith(color: colors.textMuted),
      ),
    );
    switch (tab.value) {
      case _EditTab.crop:
        final values = (
          left: cropLeft,
          top: cropTop,
          right: cropRight,
          bottom: cropBottom,
        );
        Widget row(String text, ValueNotifier<double> state) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label('$text ${(state.value * 100).round()}%'),
            Slider(
              value: state.value,
              onChanged: (next) => state.value = next,
            ),
          ],
        );
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(context.t(LocaleKeys.productionImageCropLeft), values.left),
              row(context.t(LocaleKeys.productionImageCropTop), values.top),
              row(context.t(LocaleKeys.productionImageCropRight), values.right),
              row(context.t(LocaleKeys.productionImageCropBottom), values.bottom),
            ],
          ),
        );
      case _EditTab.annotate:
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label(context.t(LocaleKeys.productionImageTool)),
              Wrap(
                spacing: RevericSpacing.xs,
                runSpacing: RevericSpacing.xs,
                children: [
                  for (final item in ImageAnnotationKind.values)
                    ChoiceChip(
                      label: Text(
                        context.t(_annotationLabel(item)),
                        style: typo.uiTiny,
                      ),
                      selected: tool.value == item,
                      onSelected: (_) => tool.value = item,
                    ),
                ],
              ),
              if (tool.value == ImageAnnotationKind.text) ...[
                const SizedBox(height: RevericSpacing.sm),
                label(context.t(LocaleKeys.productionImageText)),
                TextField(
                  onChanged: (value) => text.value = value,
                  style: typo.uiSmall,
                  decoration: const InputDecoration(isDense: true),
                ),
              ],
              const SizedBox(height: RevericSpacing.sm),
              label(context.t(LocaleKeys.productionImageLineWidth)),
              Slider(
                value: strokeWidth.value,
                min: 1,
                max: 30,
                onChanged: (next) => strokeWidth.value = next,
              ),
              label(context.t(LocaleKeys.productionImageColor)),
              Wrap(
                spacing: RevericSpacing.xs,
                children: [
                  for (final item in _annotationColors)
                    GestureDetector(
                      onTap: () => color.value = item,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Color(item),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: color.value == item
                                ? colors.accent
                                : colors.border,
                            width: color.value == item ? 2 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: RevericButton.text(
                      label: context.t(LocaleKeys.commonUndo),
                      size: RevericButtonSize.compact,
                      onPressed: annotations.value.isEmpty
                          ? null
                          : () => annotations.value = annotations.value
                              .sublist(0, annotations.value.length - 1),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      case _EditTab.grade:
        Widget slider(String text, double value, double min, double max,
            ValueChanged<double> onChanged, {String suffix = ''}) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label('$text ${value.round()}$suffix'),
            Slider(
              value: value,
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ],
        );
        final current = grade.value;
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label(context.t(LocaleKeys.productionImageGradePresets)),
              Wrap(
                spacing: RevericSpacing.xs,
                runSpacing: RevericSpacing.xs,
                children: [
                  for (final preset in colorGradePresets)
                    ChoiceChip(
                      label: Text(
                        context.t(
                          _presetLabel(preset.id),
                          namedArgs: const {},
                        ),
                        style: typo.uiTiny,
                      ),
                      selected: current == preset.grade,
                      onSelected: (_) => grade.value = preset.grade,
                    ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              slider(
                context.t(LocaleKeys.productionImageBrightness),
                current.brightness,
                0,
                200,
                (next) => grade.value = current.copyWith(brightness: next),
              ),
              slider(
                context.t(LocaleKeys.productionImageContrast),
                current.contrast,
                0,
                200,
                (next) => grade.value = current.copyWith(contrast: next),
              ),
              slider(
                context.t(LocaleKeys.productionImageSaturation),
                current.saturation,
                0,
                200,
                (next) => grade.value = current.copyWith(saturation: next),
              ),
              slider(
                context.t(LocaleKeys.productionImageHue),
                current.hue,
                -180,
                180,
                (next) => grade.value = current.copyWith(hue: next),
                suffix: '°',
              ),
            ],
          ),
        );
      case _EditTab.mask:
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.t(LocaleKeys.productionImageMaskHint),
                style: typo.uiTiny.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: RevericSpacing.sm),
              ChoiceChip(
                label: Text(
                  context.t(LocaleKeys.productionImageMaskErase),
                  style: typo.uiTiny,
                ),
                selected: maskErase.value,
                onSelected: (value) => maskErase.value = value,
              ),
              const SizedBox(height: RevericSpacing.sm),
              label(
                '${context.t(LocaleKeys.productionImageBrushSize)} ${maskBrush.value.round()}',
              ),
              Slider(
                value: maskBrush.value,
                min: 8,
                max: 160,
                onChanged: (next) => maskBrush.value = next,
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.commonUndo),
                size: RevericButtonSize.compact,
                onPressed: maskStrokes.value.isEmpty
                    ? null
                    : () => maskStrokes.value = maskStrokes.value
                        .sublist(0, maskStrokes.value.length - 1),
              ),
            ],
          ),
        );
    }
  }

  String _annotationLabel(ImageAnnotationKind item) => switch (item) {
    ImageAnnotationKind.brush => LocaleKeys.productionImageToolBrush,
    ImageAnnotationKind.rectangle => LocaleKeys.productionImageToolRect,
    ImageAnnotationKind.arrow => LocaleKeys.productionImageToolArrow,
    ImageAnnotationKind.text => LocaleKeys.productionImageToolText,
  };

  String _presetLabel(String id) => switch (id) {
    'original' => LocaleKeys.productionColorPresetOriginal,
    'warmSun' => LocaleKeys.productionColorPresetWarmSun,
    'coolBlue' => LocaleKeys.productionColorPresetCoolBlue,
    'vintage' => LocaleKeys.productionColorPresetVintage,
    'vivid' => LocaleKeys.productionColorPresetVivid,
    'mono' => LocaleKeys.productionColorPresetMono,
    'night' => LocaleKeys.productionColorPresetNight,
    _ => LocaleKeys.productionColorPresetSoft,
  };
}

typedef _CropEdges = ({double left, double top, double right, double bottom});

class _EditorPreview extends StatelessWidget {
  const _EditorPreview({
    required this.bytes,
    required this.size,
    required this.tab,
    required this.annotations,
    required this.draftPoints,
    required this.tool,
    required this.color,
    required this.strokeWidth,
    required this.text,
    required this.crop,
    required this.maskStrokes,
    required this.maskErase,
    required this.maskBrush,
    required this.busy,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
    required this.onTap,
  });

  final Uint8List bytes;
  final ({int width, int height}) size;
  final _EditTab tab;
  final List<ImageAnnotation> annotations;
  final List<({double x, double y})> draftPoints;
  final ImageAnnotationKind tool;
  final int color;
  final double strokeWidth;
  final String text;
  final _CropEdges crop;
  final List<MaskStroke> maskStrokes;
  final bool maskErase;
  final double maskBrush;
  final bool busy;
  final ValueChanged<({double x, double y})> onPanStart;
  final ValueChanged<({double x, double y})> onPanUpdate;
  final VoidCallback onPanEnd;
  final ValueChanged<({double x, double y})> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return ColoredBox(
      color: colors.surfaceDim,
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = [
            box.maxWidth / size.width,
            box.maxHeight / size.height,
          ].reduce((a, b) => a < b ? a : b);
          final displayWidth = size.width * scale;
          final displayHeight = size.height * scale;
          ({double x, double y}) toSource(Offset local) => (
            x: (local.dx / scale).clamp(0, size.width.toDouble()),
            y: (local.dy / scale).clamp(0, size.height.toDouble()),
          );
          return Center(
            child: SizedBox(
              width: displayWidth,
              height: displayHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) => onTap(toSource(details.localPosition)),
                    onPanStart: (details) =>
                        onPanStart(toSource(details.localPosition)),
                    onPanUpdate: (details) =>
                        onPanUpdate(toSource(details.localPosition)),
                    onPanEnd: (_) => onPanEnd(),
                    child: CustomPaint(
                      painter: _EditorOverlayPainter(
                        scale: scale,
                        tab: tab,
                        annotations: annotations,
                        draftPoints: draftPoints,
                        tool: tool,
                        color: color,
                        strokeWidth: strokeWidth,
                        crop: crop,
                        maskStrokes: maskStrokes,
                        maskErase: maskErase,
                        maskBrush: maskBrush,
                      ),
                    ),
                  ),
                  if (busy)
                    const Center(
                      child: SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EditorOverlayPainter extends CustomPainter {
  _EditorOverlayPainter({
    required this.scale,
    required this.tab,
    required this.annotations,
    required this.draftPoints,
    required this.tool,
    required this.color,
    required this.strokeWidth,
    required this.crop,
    required this.maskStrokes,
    required this.maskErase,
    required this.maskBrush,
  });

  final double scale;
  final _EditTab tab;
  final List<ImageAnnotation> annotations;
  final List<({double x, double y})> draftPoints;
  final ImageAnnotationKind tool;
  final int color;
  final double strokeWidth;
  final _CropEdges crop;
  final List<MaskStroke> maskStrokes;
  final bool maskErase;
  final double maskBrush;

  Offset _toDisplay(({double x, double y}) point) =>
      Offset(point.x * scale, point.y * scale);

  @override
  void paint(Canvas canvas, Size size) {
    if (tab == _EditTab.crop) {
      final rect = Rect.fromLTRB(
        crop.left * size.width,
        crop.top * size.height,
        crop.right * size.width,
        crop.bottom * size.height,
      );
      final shade = Paint()..color = const Color(0x88000000);
      canvas.drawRect(Rect.fromLTRB(0, 0, size.width, rect.top), shade);
      canvas.drawRect(
        Rect.fromLTRB(0, rect.bottom, size.width, size.height),
        shade,
      );
      canvas.drawRect(Rect.fromLTRB(0, rect.top, rect.left, rect.bottom), shade);
      canvas.drawRect(
        Rect.fromLTRB(rect.right, rect.top, size.width, rect.bottom),
        shade,
      );
      canvas.drawRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFFFFFFF),
      );
      return;
    }
    if (tab == _EditTab.annotate) {
      for (final annotation in annotations) {
        _paintAnnotation(canvas, annotation);
      }
      if (draftPoints.isNotEmpty) {
        _paintAnnotation(
          canvas,
          ImageAnnotation(
            kind: tool,
            color: color,
            strokeWidth: strokeWidth,
            points: draftPoints,
            text: '',
            fontSize: strokeWidth * 6,
          ),
        );
      }
      return;
    }
    if (tab == _EditTab.mask) {
      for (final stroke in maskStrokes) {
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = stroke.brushSize * scale
          ..color = stroke.erase
              ? const Color(0x33FFFFFF)
              : const Color(0x99FF4D4F);
        if (stroke.points.isEmpty) continue;
        if (stroke.points.length == 1) {
          canvas.drawCircle(
            _toDisplay(stroke.points.first),
            stroke.brushSize * scale / 2,
            paint,
          );
          continue;
        }
        final path = Path()
          ..moveTo(
            stroke.points.first.x * scale,
            stroke.points.first.y * scale,
          );
        for (final point in stroke.points.skip(1)) {
          path.lineTo(point.x * scale, point.y * scale);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  void _paintAnnotation(Canvas canvas, ImageAnnotation annotation) {
    final paint = Paint()
      ..color = Color(annotation.color)
      ..strokeWidth = annotation.strokeWidth * scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = annotation.kind == ImageAnnotationKind.text
          ? PaintingStyle.fill
          : PaintingStyle.stroke;
    if (annotation.points.isEmpty) return;
    switch (annotation.kind) {
      case ImageAnnotationKind.brush:
        if (annotation.points.length == 1) {
          canvas.drawCircle(
            _toDisplay(annotation.points.first),
            annotation.strokeWidth * scale / 2,
            paint..style = PaintingStyle.fill,
          );
          return;
        }
        final path = Path()
          ..moveTo(
            annotation.points.first.x * scale,
            annotation.points.first.y * scale,
          );
        for (final point in annotation.points.skip(1)) {
          path.lineTo(point.x * scale, point.y * scale);
        }
        canvas.drawPath(path, paint);
      case ImageAnnotationKind.rectangle:
        if (annotation.points.length < 2) return;
        canvas.drawRect(
          Rect.fromPoints(
            _toDisplay(annotation.points.first),
            _toDisplay(annotation.points.last),
          ),
          paint,
        );
      case ImageAnnotationKind.arrow:
        if (annotation.points.length < 2) return;
        final from = _toDisplay(annotation.points.first);
        final to = _toDisplay(annotation.points.last);
        canvas.drawLine(from, to, paint);
        final angle = (to - from).direction;
        final head = (annotation.strokeWidth * 3).clamp(10, 60).toDouble();
        for (final offset in [2.6, -2.6]) {
          canvas.drawLine(
            to,
            to + Offset.fromDirection(angle + offset, head * scale / 2),
            paint,
          );
        }
      case ImageAnnotationKind.text:
        final painter = TextPainter(
          text: TextSpan(
            text: annotation.text,
            style: TextStyle(
              color: Color(annotation.color),
              fontSize: annotation.fontSize * scale,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(canvas, _toDisplay(annotation.points.first));
    }
  }

  @override
  bool shouldRepaint(_EditorOverlayPainter oldDelegate) => true;
}
