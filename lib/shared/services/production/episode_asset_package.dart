// 职责: 按剧集打包媒体、提示词、字幕与分镜元数据，输出可复现目录与 zip 资产包。
// 关联文件:
//   lib/shared/services/production/canvas_package.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/storyboard/continuity_service.dart
//   lib/shared/models/production/continuity.dart
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../../database/novel_content_database.dart';
import '../../models/production/continuity.dart';
import '../storyboard/service.dart';
import 'library_service.dart';

const String episodeAssetPackageFormat = 'production.episode';
const int episodeAssetPackageVersion = 1;

class EpisodeAssetPackageException implements Exception {
  const EpisodeAssetPackageException(this.code, {this.message});
  final String code;
  final String? message;
  @override
  String toString() => 'EpisodeAssetPackageException($code): ${message ?? ''}';
}

class EpisodeAssetPackageResult {
  const EpisodeAssetPackageResult({
    required this.directory,
    required this.zipFile,
    required this.files,
    required this.missingAssets,
    required this.clipCount,
  });

  final Directory directory;
  final File zipFile;

  /// 资产包内相对路径（排序后，保证可复现）。
  final List<String> files;
  final List<Map<String, dynamic>> missingAssets;
  final int clipCount;
}

class EpisodeAssetPackageExporter {
  const EpisodeAssetPackageExporter();

  /// 导出剧集资产包到 [parentDirectory]/[directoryName]；目标存在时拒绝覆盖。
  Future<EpisodeAssetPackageResult> export({
    required StoryboardService shots,
    required MediaLibraryService library,
    required String episodeId,
    required Directory parentDirectory,
    String? directoryName,
  }) async {
    final db = shots.database;
    final episode = await db.screenplayDao.getEpisode(episodeId);
    if (episode == null) {
      throw const EpisodeAssetPackageException('source_missing');
    }
    final scenes =
        await (db.select(db.screenplayScenes)
              ..where(
                (t) =>
                    t.episodeId.equals(episodeId) &
                    t.deletedAt.equals(notDeletedSentinel),
              ))
            .get();
    if (scenes.isNotEmpty) {
      // 场序按场头元素的 sort_order 排队，与分镜/对白审稿口径一致。
      final sceneIds = scenes.map((scene) => scene.id).toList();
      final headings =
          await (db.select(db.screenplaySceneElements)..where(
                (t) =>
                    t.sceneId.isIn(sceneIds) &
                    t.deletedAt.equals(notDeletedSentinel) &
                    t.type.equals('scene_heading'),
              ))
              .get();
      final headingOrder = {
        for (final heading in headings) heading.sceneId: heading.sortOrder,
      };
      scenes.sort((a, b) {
        final byOrder = (headingOrder[a.id] ?? 0).compareTo(
          headingOrder[b.id] ?? 0,
        );
        return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
      });
    }
    final clips = await shots.episodeClips(episodeId);
    final safeTitle = _safeFileName(
      episode.title.trim().isEmpty
          ? 'episode-${episode.episodeNumber}'
          : episode.title.trim(),
    );
    final name = directoryName ?? 'episode-${episode.episodeNumber}-$safeTitle';
    final directory = Directory(p.join(parentDirectory.path, name));
    if (await directory.exists()) {
      throw EpisodeAssetPackageException(
        'package_exists',
        message: directory.path,
      );
    }
    await parentDirectory.create(recursive: true);
    await directory.create(recursive: true);

    final missingAssets = <Map<String, dynamic>>[];
    final clipsJson = <Map<String, dynamic>>[];
    final subtitleCues = <String>[];
    var subtitleIndex = 1;
    var timelineMs = 0;
    ContinuityOut? previousOut;
    String? previousSceneId;

    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      final order = (i + 1).toString().padLeft(3, '0');
      // 跨场不继承上一场的连续性出口。
      if (clip.sceneId != previousSceneId) {
        previousOut = null;
      }
      previousSceneId = clip.sceneId;
      final continuity = ContinuityOut.tryParse(previousOut?.toJson());
      final promptParts = <String>[
        clip.prompt,
        if (continuity != null && continuity.isNotEmpty)
          continuity.formatForPrompt(),
      ];
      final promptText = promptParts
          .where((part) => part.trim().isNotEmpty)
          .join('\n\n');
      final promptFile = 'prompts/$order-${_safeFileName(clip.title.isEmpty ? clip.kind : clip.title)}.txt';
      await _writeText(directory, promptFile, promptText);

      String? mediaFile;
      final adopted = clip.adoptedAssetId;
      if (adopted != null && adopted.isNotEmpty) {
        final asset = await library.database.assetDao.getAsset(adopted);
        if (asset == null) {
          missingAssets.add({
            'clip_id': clip.id,
            'asset_id': adopted,
            'reason': 'asset_missing',
          });
        } else {
          final source = File(library.resolve(asset));
          if (!await source.exists()) {
            missingAssets.add({
              'clip_id': clip.id,
              'asset_id': adopted,
              'reason': 'file_missing',
            });
          } else {
            final ext = p.extension(source.path).isEmpty
                ? '.bin'
                : p.extension(source.path).toLowerCase();
            mediaFile = 'media/$order-$adopted$ext';
            final target = File(p.join(directory.path, mediaFile));
            await target.parent.create(recursive: true);
            await source.copy(target.path);
          }
        }
      }

      final durationMs = clip.durationMs ?? 4000;
      final clipIn = clip.clipInMs ?? 0;
      final clipOut = clip.clipOutMs ?? durationMs;
      final effectiveStart = timelineMs + clipIn;
      final effectiveEnd = timelineMs + clipOut.clamp(clipIn, durationMs);
      final dialogue = extractScriptDialogue(clip.prompt);
      for (var lineIndex = 0; lineIndex < dialogue.length; lineIndex++) {
        final span = effectiveEnd - effectiveStart;
        final lineStart = effectiveStart +
            (dialogue.isEmpty
                ? 0
                : (span * lineIndex / dialogue.length).round());
        final lineEnd = effectiveStart +
            (dialogue.isEmpty
                ? span
                : (span * (lineIndex + 1) / dialogue.length).round());
        subtitleCues.add(
          _srtEntry(
            subtitleIndex++,
            lineStart,
            lineEnd > lineStart ? lineEnd : lineStart + 1,
            '${dialogue[lineIndex].character}：${dialogue[lineIndex].text}',
          ),
        );
      }
      timelineMs += durationMs;
      clipsJson.add({
        'id': clip.id,
        'scene_id': clip.sceneId,
        'kind': clip.kind,
        'title': clip.title,
        'sort_order': clip.sortOrder,
        'duration_ms': clip.durationMs,
        'clip_in_ms': clip.clipInMs,
        'clip_out_ms': clip.clipOutMs,
        'adopted_asset_id': clip.adoptedAssetId,
        'provider_id': clip.providerId,
        'model_id': clip.modelId,
        'ratio': clip.ratio,
        'resolution': clip.resolution,
        'prompt': clip.prompt,
        'prompt_file': promptFile,
        'media_file': mediaFile,
        'inputs': clip.inputs.map((input) => input.toJson()).toList(),
        if (clip.continuityOut != null) 'continuity_out': clip.continuityOut,
        if (clip.continuityStale) 'continuity_stale': true,
      });
      if (clip.sceneId != null) {
        previousOut = ContinuityOut.tryParse(clip.continuityOut) ?? previousOut;
      }
    }

    final srtFile = 'subtitles/episode.srt';
    await _writeText(directory, srtFile, subtitleCues.join('\n'));
    final storyboard = {
      'episode_id': episodeId,
      'title': episode.title,
      'scenes': [
        for (final scene in scenes)
          {
            'id': scene.id,
            'title': scene.title,
            'clip_ids': [
              for (final clip in clips)
                if (clip.sceneId == scene.id) clip.id,
            ],
          },
      ],
      'clips': clipsJson,
    };
    await _writeText(
      directory,
      'storyboard.json',
      const JsonEncoder.withIndent('  ').convert(storyboard),
    );
    await _writeText(
      directory,
      'episode.json',
      const JsonEncoder.withIndent('  ').convert({
        'format': episodeAssetPackageFormat,
        'version': episodeAssetPackageVersion,
        'episode': {
          'id': episode.id,
          'episode_number': episode.episodeNumber,
          'title': episode.title,
          'outline': episode.outline,
          'hook': episode.hook,
          'cliff': episode.cliff,
          'target_seconds': episode.targetSeconds,
        },
        'clips': clipsJson,
      }),
    );

    // 汇总文件清单（含 sha256），确保目录内容可校验、可复现。
    final allFiles = <File>[];
    await for (final entity in directory.list(recursive: true)) {
      if (entity is File && p.basename(entity.path) != 'manifest.json') {
        allFiles.add(entity);
      }
    }
    allFiles.sort((a, b) => a.path.compareTo(b.path));
    final entries = <Map<String, dynamic>>[];
    for (final file in allFiles) {
      final bytes = await file.readAsBytes();
      entries.add({
        'path': p.relative(file.path, from: directory.path).replaceAll('\\', '/'),
        'bytes': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      });
    }
    final manifest = {
      'format': episodeAssetPackageFormat,
      'version': episodeAssetPackageVersion,
      'episode_id': episodeId,
      'title': episode.title,
      'clip_count': clips.length,
      'scene_count': scenes.length,
      'files': entries,
      'missing_assets': missingAssets,
    };
    await _writeText(
      directory,
      'manifest.json',
      const JsonEncoder.withIndent('  ').convert(manifest),
    );

    final zipPath = p.join(parentDirectory.path, '$name.zip');
    final zipFile = File(zipPath);
    if (await zipFile.exists()) {
      throw EpisodeAssetPackageException('package_exists', message: zipPath);
    }
    final encoder = ZipFileEncoder();
    encoder.create(zipPath);
    try {
      final sortedEntities = await directory
          .list(recursive: true)
          .where((entity) => entity is File)
          .cast<File>()
          .toList();
      sortedEntities.sort((a, b) => a.path.compareTo(b.path));
      for (final entity in sortedEntities) {
        final relative = p
            .relative(entity.path, from: directory.path)
            .replaceAll('\\', '/');
        await encoder.addFile(entity, '$name/$relative');
      }
    } finally {
      encoder.close();
    }
    final files = [
      for (final entry in entries) entry['path'] as String,
      'manifest.json',
    ]..sort();
    return EpisodeAssetPackageResult(
      directory: directory,
      zipFile: zipFile,
      files: files,
      missingAssets: missingAssets,
      clipCount: clips.length,
    );
  }

  Future<void> _writeText(
    Directory root,
    String relativePath,
    String content,
  ) async {
    final file = File(p.join(root.path, relativePath));
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  String _safeFileName(String value) {
    final cleaned = value.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
    final trimmed = cleaned.replaceAll(RegExp(r'_+'), '_').replaceAll(
      RegExp(r'^_+|_+$'),
      '',
    );
    return trimmed.isEmpty ? 'item' : trimmed;
  }

  String _srtEntry(int index, int startMs, int endMs, String text) =>
      '$index\n${_srtTime(startMs)} --> ${_srtTime(endMs)}\n$text\n';

  String _srtTime(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final hours = clamped ~/ 3600000;
    final minutes = (clamped % 3600000) ~/ 60000;
    final seconds = (clamped % 60000) ~/ 1000;
    final millis = clamped % 1000;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(hours)}:${two(minutes)}:${two(seconds)},${millis.toString().padLeft(3, '0')}';
  }
}
