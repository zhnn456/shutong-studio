// 职责: 生成前按当前模型能力检查参考素材，给出「哪一项不对、实际多少、上限多少」。
// 关联文件:
//   lib/shared/models/video/config.dart（VideoReferenceLimits 是唯一口径来源）
//   lib/shared/models/video/capabilities.dart（提交时用同一套限制做硬校验）
//   lib/desktop/features/production/composer.dart（把问题显示在输入格下面）
// 设计约束:
//   * 只读：不写库、不改输入，检查失败也不阻止用户配置。
//   * 与 capabilities.dart 的 validateLocal 同口径，避免「这里说没问题、提交被拒」。

import 'dart:io';

import 'package:meta/meta.dart';

import '../../database/app_database.dart' show AssetRow;
import '../../models/ai_provider.dart';
import '../../models/production/media.dart';
import '../../models/provider_model.dart';
import '../../models/video/config.dart';
import '../../models/video/request.dart';
import 'canvas_service.dart';
import 'generate_orchestrator.dart' show productionRoles;

/// 参考素材的问题分类，界面据此选文案。
enum ReferenceIssueKind {
  /// 该模型完全不接受这类素材（图 / 视频 / 音频）。
  unsupportedKind,

  /// 数量超过模型的 maxCount / maxReferences。
  count,

  /// 体积超过上限。
  size,

  /// 编码格式不在白名单。
  mimeType,

  /// 分辨率或像素量不合规。
  dimensions,

  /// 宽高比不合规。
  ratio,

  /// 时长不合规；短于下限只能换素材，长于上限可以裁。
  duration,

  /// 帧率不合规。
  frameRate,
}

/// 一条待处理的参考素材问题。
class ReferenceIssue {
  const ReferenceIssue({
    required this.inputId,
    required this.role,
    required this.kind,
    this.actual,
    this.limit,
    this.limitIsMinimum = false,
    this.trimToMs,
  });

  final String inputId;
  final VideoInputRole role;
  final ReferenceIssueKind kind;

  /// 实际值，已经格式化成能直接显示的文本（秒 / MB / px / fps）。
  final String? actual;

  /// 模型的允许值，同样已格式化。
  final String? limit;

  /// [limit] 是下限（「至少」）而不是上限（「最多」）。
  final bool limitIsMinimum;

  /// 能靠裁剪修好时给出目标时长：裁到这里就一定过。
  final int? trimToMs;

  bool get fixable => trimToMs != null;
}

/// 按模型能力检查一个镜头当前的参考素材。
///
/// 模型未登记时返回空列表 —— 未知限制不猜，交给提交时的服务端判断。
Future<List<ReferenceIssue>> checkProductionReferences(
  ProductionCanvasService service, {
  required String nodeId,
  required AiProvider provider,
  required String? modelId,
  required VideoMode mode,
}) async {
  final spec = resolveVideoModel(provider, modelId);
  if (spec == null) {
    return const [];
  }
  final caps = spec.capabilities;
  final allowed = productionRoles(mode);
  final inputs = await service.inputs(nodeId);
  final entries = inputs
      .where((input) => !input.isPrompt && allowed.contains(input.role))
      .toList();
  if (entries.isEmpty) {
    return const [];
  }

  final issues = <ReferenceIssue>[];
  final counts = <VideoMediaKind, int>{};
  for (final input in entries) {
    final kind = input.role.kind;
    counts[kind] = (counts[kind] ?? 0) + 1;
    final limits = caps.references[kind];
    if (limits == null) {
      issues.add(
        ReferenceIssue(
          inputId: input.id,
          role: input.role,
          kind: ReferenceIssueKind.unsupportedKind,
        ),
      );
      continue;
    }
    final AssetRow asset;
    final MediaInfo info;
    try {
      asset = await service.inputAsset(input);
      final stored = asset.path;
      if (stored == null || stored.isEmpty) {
        continue;
      }
      info = await service.library.probePath(stored);
    } catch (_) {
      // 读不到文件的情况由原有的「素材缺失」提示负责，这里不重复报。
      continue;
    }
    final bytes = await _fileSize(service, asset);
    issues.addAll(
      compareReferenceLimits(
        inputId: input.id,
        role: input.role,
        limits: limits,
        info: info,
        bytes: bytes,
      ),
    );
  }

  for (final entry in counts.entries) {
    final limits = caps.references[entry.key];
    if (limits != null && entry.value > limits.maxCount) {
      issues.add(
        ReferenceIssue(
          inputId: entries
              .firstWhere((input) => input.role.kind == entry.key)
              .id,
          role: entries
              .firstWhere((input) => input.role.kind == entry.key)
              .role,
          kind: ReferenceIssueKind.count,
          actual: '${entry.value}',
          limit: '${limits.maxCount}',
        ),
      );
    }
  }
  if (caps.maxReferences > 0 && entries.length > caps.maxReferences) {
    issues.add(
      ReferenceIssue(
        inputId: entries.first.id,
        role: entries.first.role,
        kind: ReferenceIssueKind.count,
        actual: '${entries.length}',
        limit: '${caps.maxReferences}',
      ),
    );
  }
  return issues;
}

/// 单条素材与模型限制的比对。纯函数：给定探测结果就能算出「哪项不对、差多少」。
@visibleForTesting
List<ReferenceIssue> compareReferenceLimits({
  required String inputId,
  required VideoInputRole role,
  required VideoReferenceLimits limits,
  required MediaInfo info,
  required int bytes,
}) {
  final issues = <ReferenceIssue>[];
  void report(
    ReferenceIssueKind kind,
    String? actual,
    String? limit, {
    bool limitIsMinimum = false,
    int? trimToMs,
  }) {
    if (issues.any((issue) => issue.kind == kind)) {
      return;
    }
    issues.add(
      ReferenceIssue(
        inputId: inputId,
        role: role,
        kind: kind,
        actual: actual,
        limit: limit,
        limitIsMinimum: limitIsMinimum,
        trimToMs: trimToMs,
      ),
    );
  }

  final maxMb = limits.maxSizeMb;
  if (maxMb != null && bytes > 0) {
    final maxBytes = maxMb * 1024 * 1024;
    if (limits.exclusiveMaxSize ? bytes >= maxBytes : bytes > maxBytes) {
      report(
        ReferenceIssueKind.size,
        _megabytes(bytes),
        _megabytes(maxBytes.round()),
      );
    }
  }

  final mimeTypes = limits.mimeTypes;
  if (mimeTypes != null && mimeTypes.isNotEmpty) {
    // 探测报告里没有格式名时不做判断，避免误报；有格式名但识别不出来，按不支持处理。
    final format = info.formatName?.toLowerCase();
    if (format != null && format.isNotEmpty) {
      final mime = _mimeOf(format);
      if (mime == null) {
        report(ReferenceIssueKind.mimeType, format, null);
      } else if (!mimeTypes.contains(mime)) {
        report(ReferenceIssueKind.mimeType, mime, null);
      }
    }
  }

  if (role.kind != VideoMediaKind.audio) {
    final width = info.width ?? 0;
    final height = info.height ?? 0;
    _check(
      _within(width, limits.minDimension, limits.maxDimension) &&
          _within(height, limits.minDimension, limits.maxDimension),
      () => report(
        ReferenceIssueKind.dimensions,
        '$width×$height',
        _range(limits.minDimension, limits.maxDimension, 'px'),
      ),
    );
    if (height > 0) {
      final ratio = (width / height).toStringAsFixed(2);
      _check(
        _within(width / height, limits.minRatio, limits.maxRatio),
        () => report(
          ReferenceIssueKind.ratio,
          ratio,
          _range(limits.minRatio, limits.maxRatio, ''),
        ),
      );
    }
  }

  if (role.kind != VideoMediaKind.image && info.duration > Duration.zero) {
    final ms = info.duration.inMilliseconds;
    final min = limits.minDurationMs;
    final max = limits.maxDurationMs;
    final actualSeconds = (ms / 1000).toStringAsFixed(2);
    // 只比上限长：裁掉尾巴就能过。短于下限只能换素材。
    if (max != null && ms > max) {
      report(
        ReferenceIssueKind.duration,
        actualSeconds,
        (max / 1000).toStringAsFixed(2),
        trimToMs: max,
      );
    } else if (min != null && ms < min) {
      report(
        ReferenceIssueKind.duration,
        actualSeconds,
        (min / 1000).toStringAsFixed(2),
        limitIsMinimum: true,
      );
    }
    if (role.kind == VideoMediaKind.video) {
      final fps = info.frameRate ?? 0;
      _check(
        fps.isFinite && _within(fps, limits.minFrameRate, limits.maxFrameRate),
        () => report(
          ReferenceIssueKind.frameRate,
          fps.isFinite ? fps.toStringAsFixed(1) : '—',
          _range(limits.minFrameRate, limits.maxFrameRate, 'fps'),
        ),
      );
    }
  }
  return issues;
}

Future<int> _fileSize(ProductionCanvasService service, AssetRow asset) async {
  try {
    final file = File(service.library.resolvePath(asset.path!));
    return await file.length();
  } catch (_) {
    return 0;
  }
}

/// 容器 mime 由探测到的 formatName 推；ffmpeg 对 mp4 / png / jpg 的 formatName 稳定。
/// 返回 null 表示识别不出这类格式（调用方按「不支持」处理）。
String? _mimeOf(String format) {
  // mp4 家族的 formatName 形如 mov,mp4,m4a,3gp,3g2,mj2。
  if (format.contains('mp4') ||
      format.contains('mov') ||
      format.contains('quicktime') ||
      format.contains('mj2')) {
    return 'video/mp4';
  }
  if (format.contains('webm')) return 'video/webm';
  if (format.contains('matroska') || format.contains('mkv')) {
    return 'video/x-matroska';
  }
  if (format.contains('png')) return 'image/png';
  if (format.contains('jpeg') || format.contains('jpg') || format.contains('mjpeg')) {
    return 'image/jpeg';
  }
  if (format.contains('webp')) return 'image/webp';
  if (format.contains('heic') || format.contains('heif')) return 'image/heic';
  if (format.contains('mp3')) return 'audio/mpeg';
  if (format.contains('wav') || format.contains('wave')) return 'audio/wav';
  if (format.contains('aac')) return 'audio/aac';
  if (format.contains('m4a')) return 'audio/mp4';
  return null;
}

bool _within(num value, num? min, num? max) =>
    (min == null || value >= min) && (max == null || value <= max);

void _check(bool condition, void Function() report) {
  if (!condition) {
    report();
  }
}

String _megabytes(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1);

String _range(num? min, num? max, String unit) {
  final suffix = unit.isEmpty ? '' : unit;
  if (min != null && max != null) {
    return '${_trim(min)}$suffix–${_trim(max)}$suffix';
  }
  if (max != null) {
    return '≤${_trim(max)}$suffix';
  }
  if (min != null) {
    return '≥${_trim(min)}$suffix';
  }
  return '—';
}

/// 插入引用前的通用校验结果：与提交校验（capabilities）同口径，先挡住明显不合法的插入。
enum ReferenceInsertionBlock { locked, typeMismatch, cycle, unsupported }

/// 校验向节点插入一个引用（素材 / 节点引用）是否合法并生成边。
///
/// * [targetLocked]：目标节点被锁定（只读或分镜成员）时禁止改输入。
/// * [sourceType] 与 [expectedKind]：素材类型必须匹配目标输入角色需要的类型。
/// * [createsCycle]：插入节点引用会让依赖图成环时拒绝（素材引用不会成环）。
/// * [supported]：当前模型支持该角色时才能自动生成边。
ReferenceInsertionBlock? validateReferenceInsertion({
  required bool targetLocked,
  required String sourceType,
  required String expectedKind,
  required bool createsCycle,
  bool supported = true,
}) {
  if (targetLocked) return ReferenceInsertionBlock.locked;
  if (!supported) return ReferenceInsertionBlock.unsupported;
  if (sourceType.isNotEmpty &&
      expectedKind.isNotEmpty &&
      sourceType != expectedKind) {
    return ReferenceInsertionBlock.typeMismatch;
  }
  if (createsCycle) return ReferenceInsertionBlock.cycle;
  return null;
}

String _trim(num value) {
  final text = value == value.roundToDouble()
      ? value.round().toString()
      : value.toStringAsFixed(2);
  return text;
}
