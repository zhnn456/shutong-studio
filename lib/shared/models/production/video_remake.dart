// 职责: 视频复刻与视频二创一键预设的纯逻辑：草稿模型、参考图按角色/场景/道具/画风分工、
//       分镜时间码/景别/运镜带入、按模型能力筛选参考视频/时长/画幅，只产出草稿不发起请求。
// 关联文件:
//   lib/shared/services/production/video_tool_orchestrator.dart
//   lib/desktop/features/production/video_remake_dialog.dart
//   lib/shared/models/video/config.dart
//   lib/shared/models/provider_model.dart
// 遵循的 Rules:
//   .agents/rules/directory-structure.md
//   .agents/rules/testing.md
/// 视频复刻 / 二创预设。
enum VideoRemakePreset { remake, elementReplace, styleTransfer }

extension VideoRemakePresetLabel on VideoRemakePreset {
  String get value => name;
}

/// 参考图分工：角色 / 场景 / 道具 / 画风。
enum VideoRemakeReferenceRole { character, scene, prop, style }

VideoRemakeReferenceRole? videoRemakeRoleOf({
  String? type,
  String? name,
  List<String> tags = const [],
}) {
  final text = [name ?? '', type ?? '', ...tags].join(' ').toLowerCase();
  bool any(List<String> keys) => keys.any(text.contains);
  if (any(['画风', '风格', 'style', '画质', 'art'])) {
    return VideoRemakeReferenceRole.style;
  }
  if (any(['道具', 'prop', 'item', '物件'])) {
    return VideoRemakeReferenceRole.prop;
  }
  if (any(['场景', '环境', '背景', 'scene', 'location', 'bg'])) {
    return VideoRemakeReferenceRole.scene;
  }
  if (any(['角色', '人物', '主角', 'character', 'person', 'actor'])) {
    return VideoRemakeReferenceRole.character;
  }
  return null;
}

class VideoRemakeReference {
  const VideoRemakeReference({
    required this.assetId,
    required this.name,
    this.role,
    this.tags = const [],
  });
  final String assetId;
  final String name;
  final VideoRemakeReferenceRole? role;
  final List<String> tags;

  VideoRemakeReferenceRole? get resolvedRole =>
      role ?? videoRemakeRoleOf(name: name, tags: tags);
}

/// 分镜/剪辑带入的镜头提示（时间码、景别、运镜、描述）。
class VideoRemakeCue {
  const VideoRemakeCue({
    required this.startMs,
    required this.endMs,
    this.shotSize = '',
    this.cameraMove = '',
    this.description = '',
  });
  final int startMs;
  final int endMs;
  final String shotSize;
  final String cameraMove;
  final String description;
}

/// 可选的参考视频模型能力（由 provider 能力目录解析后传入）。
class VideoRemakeModelOption {
  const VideoRemakeModelOption({
    required this.providerId,
    required this.modelId,
    this.label = '',
    required this.supportsReferenceVideo,
    this.durations = const {},
    this.ratios = const {},
    this.resolutions = const {},
    this.maxReferenceImages = 0,
  });

  final String providerId;
  final String modelId;
  final String label;
  final bool supportsReferenceVideo;
  final Set<int> durations;
  final Set<String> ratios;
  final Set<String> resolutions;
  final int maxReferenceImages;
}

class VideoRemakeDraft {
  const VideoRemakeDraft({
    required this.preset,
    required this.sourceVideoAssetId,
    required this.prompt,
    required this.canSubmit,
    this.model,
    this.durationSeconds,
    this.ratio,
    this.resolution,
    this.assignments = const {},
    this.warnings = const [],
    this.usedReferenceAssetIds = const [],
  });

  final VideoRemakePreset preset;
  final String sourceVideoAssetId;
  final String prompt;
  final VideoRemakeModelOption? model;
  final int? durationSeconds;
  final String? ratio;
  final String? resolution;

  /// 角色分工结果（角色/场景/道具/画风 → 素材名列表）。
  final Map<VideoRemakeReferenceRole, List<String>> assignments;
  final List<String> warnings;
  final List<String> usedReferenceAssetIds;

  /// 能力不足时不可提交，界面据此禁用入口/按钮并提示。
  final bool canSubmit;
}

/// 按能力筛选支持参考视频的模型选项；不支持的直接剔除。
List<VideoRemakeModelOption> videoRemakeModels(
  Iterable<VideoRemakeModelOption> models,
) =>
    (models.where((model) => model.supportsReferenceVideo).toList())
      ..sort((a, b) {
        final byProvider = a.providerId.compareTo(b.providerId);
        if (byProvider != 0) return byProvider;
        return a.modelId.compareTo(b.modelId);
      });

/// 构建复刻/二创草稿：只计算提示词、时长、画幅与参考图分工，不发送任何请求。
VideoRemakeDraft buildVideoRemakeDraft({
  required VideoRemakePreset preset,
  required String sourceVideoAssetId,
  required List<VideoRemakeReference> references,
  List<VideoRemakeCue> cues = const [],
  VideoRemakeModelOption? model,
  int? sourceDurationMs,
  String? preferredRatio,
  String? preferredResolution,
}) {
  final warnings = <String>[];
  if (sourceVideoAssetId.isEmpty) {
    return VideoRemakeDraft(
      preset: preset,
      sourceVideoAssetId: sourceVideoAssetId,
      prompt: '',
      canSubmit: false,
      warnings: const ['missing_source_video'],
    );
  }
  if (model == null) {
    return VideoRemakeDraft(
      preset: preset,
      sourceVideoAssetId: sourceVideoAssetId,
      prompt: '',
      canSubmit: false,
      warnings: const ['no_reference_video_model'],
    );
  }
  if (!model.supportsReferenceVideo) {
    return VideoRemakeDraft(
      preset: preset,
      sourceVideoAssetId: sourceVideoAssetId,
      prompt: '',
      canSubmit: false,
      model: model,
      warnings: const ['reference_video_unsupported'],
    );
  }

  final assignments = <VideoRemakeReferenceRole, List<String>>{};
  final genericReferences = <String>[];
  final used = <String>{};
  var usable = 0;
  for (final reference in references) {
    if (model.maxReferenceImages > 0 && usable >= model.maxReferenceImages) {
      warnings.add('reference_image_limit:${reference.name}');
      continue;
    }
    final role = reference.resolvedRole;
    if (role == null) {
      warnings.add('unassigned_reference:${reference.name}');
      if (!genericReferences.contains(reference.name)) {
        genericReferences.add(reference.name);
      }
    } else {
      final bucket = assignments[role] ??= [];
      if (!bucket.contains(reference.name)) bucket.add(reference.name);
    }
    used.add(reference.assetId);
    usable++;
  }
  if (references.isNotEmpty && assignments.isEmpty) {
    warnings.add('no_role_assigned_references');
  }

  final sortedCues = [...cues]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final prompt = StringBuffer();
  switch (preset) {
    case VideoRemakePreset.remake:
      prompt.writeln('以参考视频的动作、机位与切点为准进行复刻。');
      break;
    case VideoRemakePreset.elementReplace:
      prompt.writeln('保留参考视频的动作、镜头节奏与构图，替换以下元素：');
      break;
    case VideoRemakePreset.styleTransfer:
      prompt.writeln('保留参考视频的动作与构图，画风与质感参考以下素材：');
      break;
  }
  _writeAssignments(prompt, assignments);
  if (genericReferences.isNotEmpty) {
    prompt.writeln('参考图：${genericReferences.join('、')}');
  }
  if (sortedCues.isNotEmpty) {
    final parts = <String>[];
    for (final cue in sortedCues) {
      final timecode =
          '${_formatMs(cue.startMs)}-${_formatMs(cue.endMs)}';
      final details = [
        if (cue.shotSize.isNotEmpty) '景别：${cue.shotSize}',
        if (cue.cameraMove.isNotEmpty) '运镜：${cue.cameraMove}',
        if (cue.description.isNotEmpty) cue.description,
      ];
      parts.add(
        details.isEmpty ? timecode : '$timecode ${details.join('，')}',
      );
    }
    prompt.writeln('分镜节奏：${parts.join('；')}。');
  }

  final duration = _pickDuration(
    model: model,
    sourceDurationMs: sourceDurationMs,
    cues: sortedCues,
  );
  final ratio = _pickOption(preferredRatio, model.ratios);
  final resolution = _pickOption(preferredResolution, model.resolutions);
  return VideoRemakeDraft(
    preset: preset,
    sourceVideoAssetId: sourceVideoAssetId,
    prompt: prompt.toString().trim(),
    canSubmit: true,
    model: model,
    durationSeconds: duration,
    ratio: ratio,
    resolution: resolution,
    assignments: {
      for (final entry in assignments.entries)
        entry.key: List.unmodifiable(entry.value),
    },
    warnings: List.unmodifiable(warnings),
    usedReferenceAssetIds: List.unmodifiable(used.toList()..sort()),
  );
}

void _writeAssignments(
  StringBuffer buffer,
  Map<VideoRemakeReferenceRole, List<String>> assignments,
) {
  for (final role in VideoRemakeReferenceRole.values) {
    final names = assignments[role];
    if (names == null || names.isEmpty) continue;
    buffer.writeln('${_roleLabel(role)}：${names.join('、')}');
  }
}

String _roleLabel(VideoRemakeReferenceRole role) => switch (role) {
  VideoRemakeReferenceRole.character => '角色',
  VideoRemakeReferenceRole.scene => '场景',
  VideoRemakeReferenceRole.prop => '道具',
  VideoRemakeReferenceRole.style => '画风',
};

int _pickDuration({
  required VideoRemakeModelOption model,
  required int? sourceDurationMs,
  required List<VideoRemakeCue> cues,
}) {
  var targetSeconds = sourceDurationMs != null && sourceDurationMs > 0
      ? (sourceDurationMs / 1000).ceil()
      : 0;
  if (targetSeconds <= 0 && cues.isNotEmpty) {
    final last = cues.map((cue) => cue.endMs).reduce((a, b) => a > b ? a : b);
    if (last > 0) targetSeconds = (last / 1000).ceil();
  }
  final allowed = model.durations.toList()..sort();
  if (allowed.isEmpty) return targetSeconds > 0 ? targetSeconds : 5;
  if (targetSeconds <= 0) return allowed.first;
  final notGreater = allowed.where((value) => value <= targetSeconds).toList();
  return notGreater.isNotEmpty ? notGreater.last : allowed.first;
}

String? _pickOption(String? preferred, Set<String> options) {
  if (options.isEmpty) return preferred;
  if (preferred != null && options.contains(preferred)) return preferred;
  final sorted = options.toList()..sort();
  return sorted.first;
}

String _formatMs(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final seconds = clamped ~/ 1000;
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  final tenths = ((clamped % 1000) / 100).floor();
  final mm = minutes.toString().padLeft(2, '0');
  final ss = rest.toString().padLeft(2, '0');
  return '$mm:$ss.$tenths';
}
