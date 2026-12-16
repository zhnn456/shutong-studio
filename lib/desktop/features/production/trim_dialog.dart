// 职责: 视频节点「裁剪时长」弹窗：边看画面边拖入点和出点，确认后返回要保留的区间。
// 关联文件:
//   lib/desktop/features/production/node_bar.dart
//   lib/desktop/features/production/inline_media.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:video_player/video_player.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/database/novel_content_database.dart' show CanvasNode;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/production/video_shot_detection.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/services/production/video_tool_orchestrator.dart';
import '../../../shared/theme/theme.dart';
import 'history_region.dart';
import 'popover.dart';
import 'support.dart';

final _log = AppLogger.forModule('ProductionTrim');

/// 保留区间至少这么长。
const _minLength = Duration(milliseconds: 100);

/// 返回要保留的 [start, end)；取消为 null。[path] 是资产库内的存储路径。
Future<({Duration start, Duration end})?> showProductionTrimDialog(
  BuildContext context, {
  required String path,
}) => showRevericDialog(
  context: context,
  builder: (_) => _TrimDialog(path: path),
);

class _TrimDialog extends HookConsumerWidget {
  const _TrimDialog({required this.path});
  final String path;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final library = ref.watch(mediaLibraryServiceProvider);
    final playback = ref.watch(playbackServiceProvider);
    const owner = 'production-trim';
    final ready = useValueListenable(playback.active) == owner;
    final failed = useState(false);
    final range = useState<RangeValues?>(null);
    useEffect(() {
      var alive = true;
      Future<void>(() async {
        try {
          await playback.open(owner: owner, path: library.resolvePath(path));
        } catch (error, stack) {
          _log.error('open failed', error: error, stackTrace: stack);
          if (alive) {
            failed.value = true;
          }
        }
      });
      return () {
        alive = false;
        unawaited(playback.release(owner));
      };
    }, [playback, library, path]);

    final player = ready ? playback.player : null;
    final total = player?.value.duration ?? Duration.zero;
    final values =
        range.value ?? RangeValues(0, total.inMilliseconds.toDouble());
    final start = Duration(milliseconds: values.start.round());
    final end = Duration(milliseconds: values.end.round());
    final changed = start > Duration.zero || end < total;

    return RevericDialog(
      title: context.t(LocaleKeys.productionTrim),
      width: RevericSizes.productionTrimDialogWidth,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(RevericRadius.medium),
            child: ColoredBox(
              color: colors.surfaceDim,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: failed.value
                    ? Center(
                        child: Text(
                          context.t(LocaleKeys.mediaPreviewFailed),
                          style: typo.uiSmall.copyWith(color: colors.error),
                        ),
                      )
                    : player == null
                    ? const Center(child: CircularProgressIndicator())
                    : Center(
                        child: AspectRatio(
                          aspectRatio: player.value.aspectRatio,
                          child: GestureDetector(
                            onTap: playback.playOrPause,
                            child: VideoPlayer(player),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: RevericSpacing.lg),
          RangeSlider(
            values: values,
            max: total > Duration.zero ? total.inMilliseconds.toDouble() : 1,
            activeColor: colors.accent,
            inactiveColor: colors.border,
            onChanged: player == null || total <= _minLength
                ? null
                : (next) {
                    if (next.end - next.start < _minLength.inMilliseconds) {
                      return;
                    }
                    // 拖哪一端就把画面定到哪一端，方便对准切点。
                    final moved = next.start != values.start
                        ? next.start
                        : next.end;
                    range.value = next;
                    unawaited(player.pause());
                    unawaited(
                      player.seekTo(Duration(milliseconds: moved.round())),
                    );
                  },
          ),
          Text(
            context.t(
              LocaleKeys.productionTrimRange,
              namedArgs: {
                'start': _clock(start),
                'end': _clock(end),
                'duration': _clock(end - start),
              },
            ),
            textAlign: TextAlign.center,
            style: typo.uiSmall.copyWith(
              color: colors.textMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.commonConfirm),
          onPressed: changed
              ? () => Navigator.of(context).pop((start: start, end: end))
              : null,
        ),
      ],
    );
  }
}

/// 「分:秒.十分位」，切点要精确到零点一秒。
String _clock(Duration value) {
  final tenths = (value.inMilliseconds % 1000) ~/ 100;
  return '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}.$tenths';
}

/// 节点内非模态裁剪/拆分面板：缩略图时间轴、拖切点、±0.1s 微调、切点上限、拆分/重拍。
class ProductionVideoTrimPanel extends HookConsumerWidget {
  const ProductionVideoTrimPanel({
    super.key,
    required this.service,
    required this.node,
    required this.source,
    this.place,
    this.onCreated,
    this.onRetake,
  });

  final ProductionCanvasService service;
  final CanvasNode node;
  final AssetRow source;
  final ProductionNodePlacement? Function()? place;
  final ValueChanged<CanvasNode>? onCreated;
  final Future<void> Function(Duration start, Duration end)? onRetake;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final library = ref.watch(mediaLibraryServiceProvider);
    final playback = ref.watch(playbackServiceProvider);
    const owner = 'production-trim-panel';
    final ready = useValueListenable(playback.active) == owner;
    final failed = useState(false);
    final start = useState(Duration.zero);
    final end = useState<Duration?>(null);
    final cuts = useState<List<Duration>>([]);
    final busy = useState(false);
    useEffect(() {
      var alive = true;
      Future<void>(() async {
        try {
          await playback.open(
            owner: owner,
            path: library.resolvePath(source.path!),
          );
        } catch (error, stack) {
          _log.error('open failed', error: error, stackTrace: stack);
          if (alive) failed.value = true;
        }
      });
      return () {
        alive = false;
        unawaited(playback.release(owner));
      };
    }, [playback, library, source.path]);
    final player = ready ? playback.player : null;
    final total = player?.value.duration ?? Duration.zero;
    final rangeEnd = end.value ?? total;
    final resolvedPath = library.resolvePath(source.path!);
    final thumbnails = useFuture(
      useMemoized(() async {
        if (total <= Duration.zero) return const <Uint8List>[];
        final result = <Uint8List>[];
        for (var i = 0; i < 6; i++) {
          final at = Duration(
            milliseconds: ((total.inMilliseconds - 1) * i / 5).round(),
          );
          final frame = await library.media.extractFrame(resolvedPath, at: at);
          try {
            result.add(await frame.file.readAsBytes());
          } finally {
            await frame.dispose();
          }
        }
        return result;
      }, [resolvedPath, total.inMilliseconds]),
      preserveState: false,
    );
    final rangeValues = RangeValues(
      start.value.inMilliseconds.clamp(0, total.inMilliseconds).toDouble(),
      rangeEnd.inMilliseconds.clamp(0, total.inMilliseconds).toDouble(),
    );

    void nudgeStart(Duration delta) {
      final next = start.value + delta;
      if (next < Duration.zero || next + _minLength > rangeEnd) return;
      start.value = next;
    }

    void nudgeEnd(Duration delta) {
      final next = rangeEnd + delta;
      if (next <= start.value + _minLength || next > total) return;
      end.value = next;
    }

    void addCut() {
      if (player == null || total <= _minLength * 2) return;
      if (cuts.value.length >= maxVideoCutPoints) return;
      final at = player.value.position;
      if (at < autoShotMinSegment || at > total - autoShotMinSegment) return;
      if (cuts.value.any((cut) => (cut - at).abs() < autoShotMinSegment)) {
        return;
      }
      cuts.value = [...cuts.value, at]..sort();
    }

    Future<void> trimRange() => productionRun(context, () async {
      busy.value = true;
      try {
        final created = await recordProductionChange<CanvasNode?>(
          context,
          [node.id],
          () => VideoToolOrchestrator().trim(
            service,
            node.id,
            start.value,
            rangeEnd,
            place: place,
            source: (asset: source, path: resolvedPath, onImported: (_) {}),
          ),
        );
        if (created != null) onCreated?.call(created);
      } finally {
        if (context.mounted) busy.value = false;
      }
    });

    Future<void> split() => productionRun(context, () async {
      if (cuts.value.isEmpty) return;
      busy.value = true;
      try {
        final created = await recordProductionChange<List<
          ({Duration start, Duration end, CanvasNode node})
        >>(
          context,
          [node.id],
          () => VideoToolOrchestrator().split(
            service,
            node.id,
            cuts.value,
            place: place,
            source: (asset: source, path: resolvedPath, onImported: (_) {}),
          ),
        );
        for (final item in created) {
          onCreated?.call(item.node);
        }
        if (context.mounted) cuts.value = [];
      } finally {
        if (context.mounted) busy.value = false;
      }
    });

    final retake = onRetake;
    return ProductionPopoverPanel(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProductionPopoverHead(
            title: context.t(LocaleKeys.productionTrim),
            detail: _clock(total),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(RevericRadius.medium),
            child: ColoredBox(
              color: colors.surfaceDim,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: failed.value
                    ? Center(
                        child: Text(
                          context.t(LocaleKeys.mediaPreviewFailed),
                          style: typo.uiSmall.copyWith(color: colors.error),
                        ),
                      )
                    : player == null
                    ? const Center(child: CircularProgressIndicator())
                    : Center(
                        child: AspectRatio(
                          aspectRatio: player.value.aspectRatio,
                          child: GestureDetector(
                            onTap: playback.playOrPause,
                            child: VideoPlayer(player),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: RevericSpacing.sm),
          SizedBox(
            height: 44,
            child: Stack(
              children: [
                Positioned.fill(
                  child: thumbnails.data == null ||
                          thumbnails.data!.isEmpty
                      ? ColoredBox(
                          color: colors.surfaceDim,
                          child: Center(
                            child: Text(
                              context.t(LocaleKeys.productionTrimThumbs),
                              style: typo.uiTiny.copyWith(
                                color: colors.textSubtle,
                              ),
                            ),
                          ),
                        )
                      : Row(
                          children: [
                            for (final bytes in thumbnails.data!)
                              Expanded(
                                child: Image.memory(
                                  bytes,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                ),
                              ),
                          ],
                        ),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TrimMarkersPainter(
                      totalMs: total.inMilliseconds,
                      startMs: rangeValues.start,
                      endMs: rangeValues.end,
                      cuts: cuts.value,
                      accent: colors.accent,
                      border: colors.border,
                    ),
                  ),
                ),
              ],
            ),
          ),
          RangeSlider(
            values: rangeValues,
            max: total > Duration.zero
                ? total.inMilliseconds.toDouble()
                : 1,
            activeColor: colors.accent,
            inactiveColor: colors.border,
            onChanged: player == null || total <= _minLength
                ? null
                : (next) {
                    if (next.end - next.start < _minLength.inMilliseconds) {
                      return;
                    }
                    start.value = Duration(milliseconds: next.start.round());
                    end.value = Duration(milliseconds: next.end.round());
                    unawaited(player.pause());
                  },
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(
                    LocaleKeys.productionTrimRange,
                    namedArgs: {
                      'start': _clock(start.value),
                      'end': _clock(rangeEnd),
                      'duration': _clock(rangeEnd - start.value),
                    },
                  ),
                  style: typo.uiSmall.copyWith(
                    color: colors.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton(
                tooltip: context.t(LocaleKeys.productionTrimStartMinus),
                icon: const Icon(Icons.chevron_left, size: 18),
                onPressed: () => nudgeStart(const Duration(milliseconds: -100)),
              ),
              IconButton(
                tooltip: context.t(LocaleKeys.productionTrimStartPlus),
                icon: const Icon(Icons.chevron_right, size: 18),
                onPressed: () => nudgeStart(const Duration(milliseconds: 100)),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(child: SizedBox()),
              IconButton(
                tooltip: context.t(LocaleKeys.productionTrimEndMinus),
                icon: const Icon(Icons.chevron_left, size: 18),
                onPressed: () => nudgeEnd(const Duration(milliseconds: -100)),
              ),
              IconButton(
                tooltip: context.t(LocaleKeys.productionTrimEndPlus),
                icon: const Icon(Icons.chevron_right, size: 18),
                onPressed: () => nudgeEnd(const Duration(milliseconds: 100)),
              ),
            ],
          ),
          const Divider(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t(
                    LocaleKeys.productionSplitPoints,
                    namedArgs: {
                      'count': '${cuts.value.length}',
                      'max': '$maxVideoCutPoints',
                    },
                  ),
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ),
              RevericButton.text(
                label: context.t(LocaleKeys.productionSplitAdd),
                size: RevericButtonSize.compact,
                onPressed:
                    player == null || total <= _minLength * 2 ||
                        busy.value ||
                        cuts.value.length >= maxVideoCutPoints
                    ? null
                    : addCut,
              ),
              if (cuts.value.isNotEmpty)
                RevericButton.text(
                  label: context.t(LocaleKeys.commonClear),
                  size: RevericButtonSize.compact,
                  onPressed: busy.value ? null : () => cuts.value = [],
                ),
            ],
          ),
          if (cuts.value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: RevericSpacing.xxs),
              child: Wrap(
                spacing: RevericSpacing.xs,
                children: [
                  for (final cut in cuts.value)
                    InputChip(
                      label: Text(_clock(cut), style: typo.uiTiny),
                      onDeleted: busy.value
                          ? null
                          : () => cuts.value = cuts.value
                                .where((item) => item != cut)
                                .toList(),
                    ),
                ],
              ),
            ),
          const SizedBox(height: RevericSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (retake != null)
                RevericButton.text(
                  label: context.t(LocaleKeys.productionSegmentRetake),
                  size: RevericButtonSize.compact,
                  onPressed: busy.value || total <= _minLength
                      ? null
                      : () => retake(start.value, rangeEnd),
                ),
              const SizedBox(width: RevericSpacing.xs),
              RevericButton.secondary(
                label: context.t(LocaleKeys.productionTrim),
                onPressed: busy.value || rangeEnd <= start.value + _minLength
                    ? null
                    : trimRange,
              ),
              const SizedBox(width: RevericSpacing.xs),
              RevericButton.primary(
                label: context.t(LocaleKeys.productionSplitApply),
                onPressed: busy.value || cuts.value.isEmpty ? null : split,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TrimMarkersPainter extends CustomPainter {
  _TrimMarkersPainter({
    required this.totalMs,
    required this.startMs,
    required this.endMs,
    required this.cuts,
    required this.accent,
    required this.border,
  });

  final int totalMs;
  final double startMs;
  final double endMs;
  final List<Duration> cuts;
  final Color accent;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    if (totalMs <= 0) return;
    double x(num ms) => (ms / totalMs).clamp(0.0, 1.0) * size.width;
    final outside = Paint()..color = const Color(0x88000000);
    final startX = x(startMs);
    final endX = x(endMs);
    canvas.drawRect(Rect.fromLTRB(0, 0, startX, size.height), outside);
    canvas.drawRect(
      Rect.fromLTRB(endX, 0, size.width, size.height),
      outside,
    );
    final handle = Paint()
      ..color = accent
      ..strokeWidth = 2;
    canvas.drawLine(Offset(startX, 0), Offset(startX, size.height), handle);
    canvas.drawLine(Offset(endX, 0), Offset(endX, size.height), handle);
    final cutPaint = Paint()
      ..color = border
      ..strokeWidth = 1.5;
    for (final cut in cuts) {
      final cutX = x(cut.inMilliseconds);
      canvas.drawLine(Offset(cutX, 0), Offset(cutX, size.height), cutPaint);
    }
  }

  @override
  bool shouldRepaint(_TrimMarkersPainter oldDelegate) =>
      oldDelegate.startMs != startMs ||
      oldDelegate.endMs != endMs ||
      oldDelegate.totalMs != totalMs ||
      oldDelegate.cuts.length != cuts.length;
}

/// 画面裁切：按百分比选择保留区域，返回源像素矩形（宽高偶数）。
Future<({int x, int y, int width, int height})?>
showProductionVideoCropDialog(
  BuildContext context, {
  required int width,
  required int height,
}) => showRevericDialog<({int x, int y, int width, int height})>(
  context: context,
  builder: (_) => _VideoCropDialog(width: width, height: height),
);

class _VideoCropDialog extends HookWidget {
  const _VideoCropDialog({required this.width, required this.height});
  final int width;
  final int height;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final left = useState(0.0);
    final top = useState(0.0);
    final right = useState(1.0);
    final bottom = useState(1.0);
    final valid = width >= 2 &&
        height >= 2 &&
        right.value > left.value &&
        bottom.value > top.value;
    ({int x, int y, int width, int height})? rect() {
      if (!valid) return null;
      var x = (left.value * width).floor();
      var y = (top.value * height).floor();
      var w = ((right.value - left.value) * width).floor();
      var h = ((bottom.value - top.value) * height).floor();
      x = x.clamp(0, width - 2);
      y = y.clamp(0, height - 2);
      w = w.clamp(2, width - x);
      h = h.clamp(2, height - y);
      w -= w.isOdd ? 1 : 0;
      h -= h.isOdd ? 1 : 0;
      if (w < 2 || h < 2) return null;
      return (x: x, y: y, width: w, height: h);
    }

    Widget slider(String label, double value, ValueChanged<double> onChanged) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$label ${(value * 100).round()}%',
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
            Slider(value: value, onChanged: onChanged),
          ],
        );
    final result = rect();
    return RevericDialog(
      title: context.t(LocaleKeys.productionVideoCrop),
      width: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.t(LocaleKeys.productionVideoCropHint),
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: RevericSpacing.sm),
          slider(
            context.t(LocaleKeys.productionImageCropLeft),
            left.value,
            (next) => left.value = next.clamp(0.0, right.value - 0.05),
          ),
          slider(
            context.t(LocaleKeys.productionImageCropTop),
            top.value,
            (next) => top.value = next.clamp(0.0, bottom.value - 0.05),
          ),
          slider(
            context.t(LocaleKeys.productionImageCropRight),
            right.value,
            (next) => right.value = next.clamp(left.value + 0.05, 1.0),
          ),
          slider(
            context.t(LocaleKeys.productionImageCropBottom),
            bottom.value,
            (next) => bottom.value = next.clamp(top.value + 0.05, 1.0),
          ),
          if (result != null)
            Text(
              '${result.x}, ${result.y} · ${result.width}×${result.height}',
              style: typo.uiTiny.copyWith(color: colors.textSecondary),
            ),
        ],
      ),
      actions: [
        RevericButton.secondary(
          label: context.t(LocaleKeys.commonCancel),
          onPressed: () => Navigator.of(context).pop(),
        ),
        RevericButton.primary(
          label: context.t(LocaleKeys.productionVideoCropApply),
          onPressed: result == null
              ? null
              : () => Navigator.of(context).pop(result),
        ),
      ],
    );
  }
}
