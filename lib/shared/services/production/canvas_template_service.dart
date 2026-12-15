// 职责: 画布工作流模板的存取与实例化（存为模板 / 套用模板）。
// 模板是纯结构的 JSON：节点类型、位置、提示词、景别运镜、时长与画幅；
// 不含任何素材文件，所以体积很小、可读、可手工改、可随安装包内置。
// 关联文件:
//   lib/shared/models/production/canvas_template.dart
//   lib/shared/models/production/canvas_template_presets.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/desktop/features/canvas/widgets/canvas_template_picker.dart
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../database/novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/production/canvas_template.dart';
import '../../models/production/canvas_template_presets.dart';
import '../../utils/storage_paths.dart';
import 'canvas_service.dart';

final _log = AppLogger.forModule('CanvasTemplate');

/// 模板格式版本。读到不认识的版本就当无效模板跳过，不抛异常打断列表。
const canvasTemplateFormat = 'reveric.canvas-template/1';

/// 模板文件目录名（在 Application Support 根下）。
const canvasTemplateFolder = 'canvas_templates';

/// 实例化结果。
typedef CanvasTemplateApplied = ({int nodeCount, int dropped});

/// 题材说明条占用的一格高度：骨架整体下移这么多，给说明条让位。
const _guideOffset = 320.0;

/// 画布工作流模板服务。
///
/// 两个动作：
/// * [capture] 把当前画布的结构存成模板；
/// * [instantiate] 把模板的节点灌进当前画布。
///
/// 模板只带结构不带素材，所以套用后在画布上得到的是"配好参数的空镜头"，
/// 提示词里的 `{主角}` `{场景}` 等占位符由调用方传入的值一次替换。
class CanvasTemplateService {
  CanvasTemplateService({Directory? directory})
    : _directoryOverride = directory;

  final Directory? _directoryOverride;

  /// 占位符键，顺序即 UI 上的填写顺序。
  static const placeholderKeys = ['主角', '配角', '场景', '道具', '情绪'];

  Directory get _directory {
    final override = _directoryOverride;
    if (override != null) {
      return override;
    }
    return Directory(p.join(RevericPaths.supportRoot, canvasTemplateFolder));
  }

  /// 内置骨架 + 用户自存模板。用户模板读失败只记日志，不影响内置项。
  Future<List<CanvasTemplateEntry>> list() async {
    final entries = builtInTemplateEntries();
    final directory = _directory;
    if (!await directory.exists()) {
      return entries;
    }
    final files = await directory
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.json'))
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final entry = await _readEntry(file);
      if (entry != null) {
        entries.add(entry);
      }
    }
    return entries;
  }

  /// 把画布结构存成模板。返回落盘后的条目。
  ///
  /// 分组、场景节点不参与模板（前者是排版容器，后者由剧集结构自己维护），
  /// 跳过的数量通过 [CanvasTemplateEntry.nodeCount] 与画布实际节点数之差体现。
  Future<CanvasTemplateEntry> capture({
    required ProductionCanvasService canvas,
    required String canvasId,
    required String name,
    required String description,
    required CanvasTemplateGenre genre,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const CanvasTemplateException('name_required');
    }
    final content = await canvas.content(canvasId);
    final specs = <Map<String, Object?>>[];
    for (final node in content.nodes) {
      final spec = await _captureNode(canvas, node);
      if (spec != null) {
        specs.add(spec);
      }
    }
    if (specs.isEmpty) {
      throw const CanvasTemplateException('empty_canvas');
    }
    final id =
        'user.${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final now = DateTime.now();
    final document = <String, Object?>{
      'format': canvasTemplateFormat,
      'id': id,
      'name': trimmed,
      'description': description.trim(),
      'genre': genre.name,
      'createdAt': now.toIso8601String(),
      'nodes': specs,
    };
    final directory = _directory;
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final file = File(p.join(directory.path, '$id.json'));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(document),
      flush: true,
    );
    _log.info('capture result=success id=$id nodes=${specs.length}');
    return CanvasTemplateEntry(
      id: id,
      name: trimmed,
      description: description.trim(),
      genre: genre,
      nodeCount: specs.length,
      createdAt: now,
    );
  }

  /// 删除用户模板。内置模板不可删，直接返回 false。
  Future<bool> delete(CanvasTemplateEntry entry) async {
    if (entry.builtIn) {
      return false;
    }
    final file = File(p.join(_directory.path, '${entry.id}.json'));
    if (!await file.exists()) {
      return false;
    }
    await file.delete();
    _log.info('delete result=success id=${entry.id}');
    return true;
  }

  /// 把模板灌进当前画布。
  ///
  /// [placeholders] 的键是占位符名（不含花括号），值为空表示保留占位符不动。
  /// 题材不为 [CanvasTemplateGenre.general] 时，会在最上方补一条题材设定说明，
  /// 并给每条镜头提示词追加该题材的画面话术。
  Future<CanvasTemplateApplied> instantiate({
    required CanvasTemplateEntry entry,
    required ProductionCanvasService canvas,
    required String canvasId,
    Map<String, String> placeholders = const {},
  }) async {
    final preset = entry.preset ?? await _requirePreset(entry);
    final episodeId = await canvas.episodeForCanvas(canvasId);
    final guide = styleGuideFor(entry.genre);
    var dropped = 0;

    // 题材说明条占最上方一格，骨架整体下移，避免两者叠在一起或出现负坐标。
    var offset = 0.0;
    if (guide != null) {
      final top = preset.nodes.isEmpty
          ? 0.0
          : preset.nodes.map((node) => node.y).reduce((a, b) => a < b ? a : b);
      final banner = await canvas.addText(
        canvasId,
        title: guide.title,
        content: _substitute(guide.instruction, placeholders),
      );
      await canvas.move(banner.id, 0, top);
      offset = _guideOffset;
    }

    for (final spec in preset.nodes) {
      final prompt = _substitute(
        guide == null ? spec.prompt : '${spec.prompt}${guide.promptSuffix}',
        placeholders,
      );
      final node = await _createNode(
        canvas: canvas,
        canvasId: canvasId,
        episodeId: episodeId,
        spec: spec,
        prompt: prompt,
        placeholders: placeholders,
      );
      if (node == null) {
        dropped += 1;
        continue;
      }
      await canvas.move(node, spec.x, spec.y + offset);
    }
    _log.info(
      'instantiate result=success id=${entry.id} canvas=$canvasId '
      'nodes=${preset.nodes.length} dropped=$dropped',
    );
    return (nodeCount: preset.nodes.length - dropped, dropped: dropped);
  }

  Future<String?> _createNode({
    required ProductionCanvasService canvas,
    required String canvasId,
    required String episodeId,
    required CanvasTemplateNodeSpec spec,
    required String prompt,
    required Map<String, String> placeholders,
  }) async {
    switch (spec.type) {
      case 'text':
        final node = await canvas.addText(
          canvasId,
          title: _substitute(spec.title, placeholders),
          content: _substitute(spec.content, placeholders),
        );
        return node.id;
      case 'video':
        final clip = await canvas.shots.createVideo(
          episodeId,
          values: {
            'title': _substitute(spec.title, placeholders),
            'prompt': prompt,
            if (spec.shotSize != null) 'shot_size': spec.shotSize,
            if (spec.cameraMove != null) 'camera_move': spec.cameraMove,
            if (spec.durationMs != null) 'duration_ms': spec.durationMs,
            if (spec.ratio != null) 'ratio': spec.ratio,
            if (spec.resolution != null) 'resolution': spec.resolution,
          },
        );
        final node = await canvas.shots.ensureClipNode(clip.id);
        return node.id;
      case 'image':
        final clip = await canvas.shots.createImage(
          episodeId,
          values: {
            'title': _substitute(spec.title, placeholders),
            'prompt': prompt,
            if (spec.ratio != null) 'ratio': spec.ratio,
            if (spec.resolution != null) 'resolution': spec.resolution,
          },
        );
        final node = await canvas.shots.ensureClipNode(clip.id);
        return node.id;
      case 'audio':
        final clip = await canvas.shots.createAudio(
          episodeId,
          values: {
            'title': _substitute(spec.title, placeholders),
            'prompt': prompt,
          },
        );
        final node = await canvas.shots.ensureClipNode(clip.id);
        return node.id;
      default:
        return null;
    }
  }

  /// 读一个画布节点转成模板规格；不支持的类型返回 null。
  Future<Map<String, Object?>?> _captureNode(
    ProductionCanvasService canvas,
    CanvasNode node,
  ) async {
    final clip = node.clipId == null
        ? null
        : await canvas.shots.getShot(node.clipId!);
    final base = <String, Object?>{
      'type': node.type,
      'title': node.title,
      'x': node.x,
      'y': node.y,
    };
    if (node.type == canvasNodeTypeText) {
      return {...base, 'content': node.content};
    }
    if (clip == null) {
      return null;
    }
    return {
      ...base,
      'title': clip.title.isEmpty ? node.title : clip.title,
      'prompt': clip.prompt,
      if (clip.shotSize != null) 'shotSize': clip.shotSize,
      if (clip.cameraMove != null) 'cameraMove': clip.cameraMove,
      if (clip.durationMs != null) 'durationMs': clip.durationMs,
      'ratio': clip.ratio,
      'resolution': clip.resolution,
    };
  }

  Future<CanvasTemplateEntry?> _readEntry(File file) async {
    final preset = await _parsePreset(file);
    if (preset == null) {
      return null;
    }
    return CanvasTemplateEntry(
      id: preset.id,
      name: preset.name,
      description: preset.description,
      genre: preset.genre,
      nodeCount: preset.nodeCount,
      preset: preset,
      createdAt: await _createdAt(file),
    );
  }

  Future<DateTime?> _createdAt(File file) async {
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map) {
        final value = raw['createdAt'];
        if (value is String) {
          return DateTime.tryParse(value);
        }
      }
    } catch (_) {
      // 元信息读不出来不影响使用。
    }
    return null;
  }

  Future<CanvasTemplatePreset> _requirePreset(CanvasTemplateEntry entry) async {
    final preset = await _parsePreset(
      File(p.join(_directory.path, '${entry.id}.json')),
    );
    if (preset == null) {
      throw const CanvasTemplateException('template_unreadable');
    }
    return preset;
  }

  /// 解析模板文件。任何一项不合法都返回 null（整条丢弃），不做半截模板。
  Future<CanvasTemplatePreset?> _parsePreset(File file) async {
    try {
      if (!await file.exists()) {
        return null;
      }
      final raw = jsonDecode(await file.readAsString());
      return parsePreset(raw);
    } catch (error) {
      _log.warning(
        'parse result=failed file=${p.basename(file.path)} error=$error',
      );
      return null;
    }
  }

  /// JSON → 预设。格式不对返回 null。
  static CanvasTemplatePreset? parsePreset(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    if (raw['format'] != canvasTemplateFormat) {
      return null;
    }
    final id = raw['id'];
    final name = raw['name'];
    final rawNodes = raw['nodes'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      return null;
    }
    if (rawNodes is! List || rawNodes.isEmpty) {
      return null;
    }
    final nodes = <CanvasTemplateNodeSpec>[];
    for (final item in rawNodes) {
      final spec = _parseNode(item);
      if (spec != null) {
        nodes.add(spec);
      }
    }
    if (nodes.isEmpty) {
      return null;
    }
    return CanvasTemplatePreset(
      id: id,
      name: name,
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
      genre: CanvasTemplateGenre.parse(raw['genre']),
      nodes: nodes,
    );
  }

  static CanvasTemplateNodeSpec? _parseNode(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final type = raw['type'];
    if (type is! String) {
      return null;
    }
    const supported = {'video', 'image', 'audio', 'text'};
    if (!supported.contains(type)) {
      return null;
    }
    final rawX = raw['x'];
    final rawY = raw['y'];
    if (rawX is! num || rawY is! num) {
      return null;
    }
    final rawDuration = raw['durationMs'];
    return CanvasTemplateNodeSpec(
      type: type,
      title: raw['title'] is String ? raw['title'] as String : '',
      prompt: raw['prompt'] is String ? raw['prompt'] as String : '',
      content: raw['content'] is String ? raw['content'] as String : '',
      shotSize: raw['shotSize'] is String ? raw['shotSize'] as String : null,
      cameraMove: raw['cameraMove'] is String
          ? raw['cameraMove'] as String
          : null,
      durationMs: rawDuration is int ? rawDuration : null,
      ratio: raw['ratio'] is String ? raw['ratio'] as String : null,
      resolution: raw['resolution'] is String
          ? raw['resolution'] as String
          : null,
      x: rawX.toDouble(),
      y: rawY.toDouble(),
    );
  }

  /// 把 `{键}` 换成实际值；值为空保持原样，让用户之后自己填。
  static String _substitute(String text, Map<String, String> values) {
    if (text.isEmpty || values.isEmpty) {
      return text;
    }
    var result = text;
    for (final entry in values.entries) {
      final value = entry.value.trim();
      if (value.isEmpty) {
        continue;
      }
      result = result.replaceAll('{${entry.key}}', value);
    }
    return result;
  }
}

/// 模板操作失败。
class CanvasTemplateException implements Exception {
  const CanvasTemplateException(this.code, {this.message});

  final String code;
  final String? message;

  @override
  String toString() => 'CanvasTemplateException($code${message == null ? '' : ': $message'})';
}
