// 职责: 画布工作流模板的解析、列表与内置骨架完整性
// 关联文件:
//   lib/shared/models/production/canvas_template.dart
//   lib/shared/models/production/canvas_template_presets.dart
//   lib/shared/services/production/canvas_template_service.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/production/canvas_template.dart';
import 'package:reveric/shared/models/production/canvas_template_presets.dart';
import 'package:reveric/shared/services/production/canvas_template_service.dart';

void main() {
  group('内置骨架', () {
    test('三张骨架都非空且 id 唯一', () {
      expect(canvasTemplatePresets, hasLength(3));
      final ids = canvasTemplatePresets.map((preset) => preset.id).toSet();
      expect(ids, hasLength(canvasTemplatePresets.length));
    });

    test('竖屏短剧骨架刚好 20 个镜头，全部是生成镜头', () {
      expect(verticalDramaTemplate.nodes, hasLength(20));
      expect(
        verticalDramaTemplate.nodes.every((node) => node.type == 'video'),
        isTrue,
      );
      expect(
        verticalDramaTemplate.nodes.every((node) => node.prompt.isNotEmpty),
        isTrue,
      );
    });

    test('每个节点都有景别与运镜，且取值在枚举范围内', () {
      const sizes = {
        'extreme_close',
        'close',
        'medium_close',
        'medium',
        'medium_full',
        'full',
        'wide',
        'extreme_wide',
      };
      const moves = {
        'static',
        'dolly_in',
        'dolly_out',
        'pan',
        'truck',
        'follow',
        'crane',
        'arc',
        'handheld',
      };
      for (final node in verticalDramaTemplate.nodes) {
        expect(sizes, contains(node.shotSize));
        expect(moves, contains(node.cameraMove));
        expect(node.durationMs, greaterThanOrEqualTo(3000));
      }
    });

    test('节点位置互不重叠', () {
      for (final preset in canvasTemplatePresets) {
        final seen = <String>{};
        for (final node in preset.nodes) {
          final key = '${node.x}x${node.y}';
          expect(seen.add(key), isTrue, reason: '${preset.id} 位置重复: $key');
        }
      }
    });

    test('定妆与场景骨架含说明条和图片节点', () {
      final types = characterSheetTemplate.nodes.map((node) => node.type);
      expect(types, contains('text'));
      expect(types.where((type) => type == 'image'), hasLength(4));

      final sceneTypes = scenePropsTemplate.nodes.map((node) => node.type);
      expect(sceneTypes.where((type) => type == 'text'), hasLength(2));
      expect(sceneTypes.where((type) => type == 'image'), hasLength(4));
    });

    test('四套题材话术各自有说明与提示词后缀', () {
      expect(canvasTemplateStyleGuides, hasLength(4));
      for (final guide in canvasTemplateStyleGuides) {
        expect(guide.instruction.isNotEmpty, isTrue);
        expect(guide.promptSuffix.isNotEmpty, isTrue);
        expect(styleGuideFor(guide.genre), same(guide));
      }
      expect(styleGuideFor(CanvasTemplateGenre.general), isNull);
    });

    test('内置条目与骨架一一对应', () {
      final entries = builtInTemplateEntries();
      expect(entries, hasLength(canvasTemplatePresets.length));
      expect(entries.every((entry) => entry.builtIn), isTrue);
      expect(
        entries.every((entry) => entry.nodeCount == entry.preset!.nodeCount),
        isTrue,
      );
    });
  });

  group('模板 JSON 解析', () {
    Map<String, Object?> validDocument() => {
      'format': canvasTemplateFormat,
      'id': 'user.demo',
      'name': '演示模板',
      'description': '两镜',
      'genre': 'wuxia',
      'nodes': [
        {
          'type': 'video',
          'title': '镜头 01',
          'prompt': '{主角}出现',
          'shotSize': 'medium',
          'cameraMove': 'static',
          'durationMs': 3000,
          'ratio': '9:16',
          'resolution': '720p',
          'x': 0,
          'y': 0,
        },
        {'type': 'text', 'title': '说明', 'content': '正文', 'x': 340, 'y': 0},
      ],
    };

    test('合法文档解析出全部字段', () {
      final preset = CanvasTemplateService.parsePreset(validDocument());
      expect(preset, isNotNull);
      expect(preset!.name, '演示模板');
      expect(preset.genre, CanvasTemplateGenre.wuxia);
      expect(preset.nodes, hasLength(2));
      expect(preset.nodes.first.shotSize, 'medium');
      expect(preset.nodes.last.content, '正文');
    });

    test('格式版本不符直接丢弃', () {
      final raw = validDocument()..['format'] = 'other/9';
      expect(CanvasTemplateService.parsePreset(raw), isNull);
    });

    test('空节点列表丢弃', () {
      final raw = validDocument()..['nodes'] = <Object?>[];
      expect(CanvasTemplateService.parsePreset(raw), isNull);
    });

    test('不支持类型的节点被单独丢弃，其余保留', () {
      final raw = validDocument();
      (raw['nodes']! as List).add({'type': 'media', 'title': 'x', 'x': 0, 'y': 0});
      final preset = CanvasTemplateService.parsePreset(raw);
      expect(preset, isNotNull);
      expect(preset!.nodes, hasLength(2));
    });

    test('坐标缺失的节点被丢弃', () {
      final raw = validDocument();
      (raw['nodes']! as List).add({'type': 'video', 'title': '无坐标'});
      final preset = CanvasTemplateService.parsePreset(raw);
      expect(preset!.nodes, hasLength(2));
    });

    test('全部节点都不合法时整条丢弃', () {
      final raw = validDocument()
        ..['nodes'] = [
          {'type': 'media', 'x': 0, 'y': 0},
        ];
      expect(CanvasTemplateService.parsePreset(raw), isNull);
    });
  });

  group('模板目录', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('reveric_template_');
    });

    tearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    test('目录不存在时只返回内置骨架', () async {
      final service = CanvasTemplateService(
        directory: Directory(p.join(directory.path, 'missing')),
      );
      final entries = await service.list();
      expect(entries, hasLength(canvasTemplatePresets.length));
      expect(entries.every((entry) => entry.builtIn), isTrue);
    });

    test('读取自存模板并排在内置之后', () async {
      final document = {
        'format': canvasTemplateFormat,
        'id': 'user.abc',
        'name': '我的模板',
        'description': '',
        'genre': 'suspense',
        'createdAt': '2026-12-15T10:00:00.000',
        'nodes': [
          {'type': 'video', 'title': '镜头', 'prompt': 'p', 'x': 0, 'y': 0},
        ],
      };
      await File(
        p.join(directory.path, 'user.abc.json'),
      ).writeAsString(jsonEncode(document));

      final entries = await CanvasTemplateService(directory: directory).list();
      expect(entries, hasLength(canvasTemplatePresets.length + 1));
      final last = entries.last;
      expect(last.builtIn, isFalse);
      expect(last.name, '我的模板');
      expect(last.genre, CanvasTemplateGenre.suspense);
      expect(last.nodeCount, 1);
      expect(last.createdAt, DateTime.parse('2026-12-15T10:00:00.000'));
    });

    test('坏文件被跳过且不影响其他条目', () async {
      await File(p.join(directory.path, 'broken.json')).writeAsString('{oops');
      final document = {
        'format': canvasTemplateFormat,
        'id': 'user.ok',
        'name': '好的',
        'nodes': [
          {'type': 'text', 'title': 't', 'content': 'c', 'x': 0, 'y': 0},
        ],
      };
      await File(
        p.join(directory.path, 'user.ok.json'),
      ).writeAsString(jsonEncode(document));

      final entries = await CanvasTemplateService(directory: directory).list();
      expect(entries, hasLength(canvasTemplatePresets.length + 1));
      expect(entries.last.id, 'user.ok');
    });

    test('内置模板不可删除', () async {
      final service = CanvasTemplateService(directory: directory);
      final builtIn = builtInTemplateEntries().first;
      expect(await service.delete(builtIn), isFalse);
    });
  });
}
