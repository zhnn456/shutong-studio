// 职责: 管理单集剧本的版本快照持久化（基于 app_states）与行级 LCS 差异对比。
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/models/screenplay_document.dart
//   lib/shared/services/screenplay_format_codec.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md
//   .agents/rules/json.md

import 'dart:convert';
import 'dart:math' as math;

import '../database/app_database.dart';
import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';
import 'screenplay_format_codec.dart';
import 'screenplay_metrics.dart';
import 'screenplay_service.dart';

enum ScreenplayDiffKind { equal, added, removed }

class ScreenplayDiffLine {
  const ScreenplayDiffLine({required this.kind, required this.text});

  final ScreenplayDiffKind kind;
  final String text;
}

class ScreenplaySnapshotElement {
  const ScreenplaySnapshotElement({
    required this.sceneId,
    required this.type,
    this.text = '',
    this.characterId,
    this.extension = '',
  });

  final String sceneId;
  final String type;
  final String text;
  final String? characterId;
  final String extension;

  Map<String, dynamic> toJson() => {
    'sceneId': sceneId,
    'type': type,
    if (text.isNotEmpty) 'text': text,
    if (characterId != null) 'characterId': characterId,
    if (extension.isNotEmpty) 'extension': extension,
  };

  factory ScreenplaySnapshotElement.fromJson(Map<String, dynamic> json) {
    return ScreenplaySnapshotElement(
      sceneId: json['sceneId'] as String? ?? '',
      type: json['type'] as String? ?? 'action',
      text: json['text'] as String? ?? '',
      characterId: json['characterId'] as String?,
      extension: json['extension'] as String? ?? '',
    );
  }
}

class ScreenplaySnapshot {
  const ScreenplaySnapshot({
    required this.id,
    required this.episodeId,
    required this.label,
    required this.createdAtIso,
    required this.sceneCount,
    required this.wordCount,
    required this.lines,
    this.elements = const [],
  });

  final String id;
  final String episodeId;
  final String label;
  final String createdAtIso;
  final int sceneCount;
  final int wordCount;
  final List<String> lines;
  final List<ScreenplaySnapshotElement> elements;

  Map<String, dynamic> toJson() => {
    'id': id,
    'episodeId': episodeId,
    'label': label,
    'createdAtIso': createdAtIso,
    'sceneCount': sceneCount,
    'wordCount': wordCount,
    'lines': lines,
    if (elements.isNotEmpty)
      'elements': [for (final el in elements) el.toJson()],
  };

  factory ScreenplaySnapshot.fromJson(Map<String, dynamic> json) {
    return ScreenplaySnapshot(
      id: json['id'] as String? ?? '',
      episodeId: json['episodeId'] as String? ?? '',
      label: json['label'] as String? ?? '',
      createdAtIso: json['createdAtIso'] as String? ?? '',
      sceneCount: json['sceneCount'] as int? ?? 0,
      wordCount: json['wordCount'] as int? ?? 0,
      lines: (json['lines'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      elements: (json['elements'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ScreenplaySnapshotElement.fromJson)
          .toList(),
    );
  }
}

class ScreenplaySnapshotService {
  const ScreenplaySnapshotService(this.database);

  final AppDatabase database;

  static const int maxSnapshotsPerEpisode = 20;

  static String storageKey(String episodeId) => 'screenplay_rev:$episodeId';

  Future<List<ScreenplaySnapshot>> listSnapshots(String episodeId) async {
    final raw = await database.appStateDao.get(storageKey(episodeId));
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return const [];
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(ScreenplaySnapshot.fromJson)
        .toList();
  }

  Future<ScreenplaySnapshot> saveSnapshot({
    required ScreenplayDocument document,
    required String label,
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
  }) async {
    final text = ScreenplayFormatCodec.exportToPlainText(
      document,
      characterNames: characterNames,
      locationNames: locationNames,
    );
    final metrics = ScreenplayMetrics.calculate(document.elements);
    final now = DateTime.now();
    final snapshot = ScreenplaySnapshot(
      id: 'rev_${now.microsecondsSinceEpoch}',
      episodeId: document.episodeId,
      label: label.trim().isEmpty ? '快照' : label.trim(),
      createdAtIso: now.toIso8601String(),
      sceneCount: document.sceneOrder.length,
      wordCount: metrics.wordCount,
      lines: text.split('\n'),
      elements: [
        for (final raw in document.elements)
          if (!raw.isHeading && raw.sceneId != null)
            ScreenplaySnapshotElement(
              sceneId: raw.sceneId!,
              type: raw.type.name,
              text: raw.text,
              characterId: raw.characterId,
              extension: raw.extension,
            ),
      ],
    );
    final existing = await listSnapshots(document.episodeId);
    final updated = [snapshot, ...existing].take(maxSnapshotsPerEpisode).toList();
    await database.appStateDao.set(
      key: storageKey(document.episodeId),
      value: jsonEncode([for (final item in updated) item.toJson()]),
    );
    return snapshot;
  }

  Future<int> restoreSnapshot({
    required ScreenplayService screenplayService,
    required ScreenplayDocument currentDocument,
    required ScreenplaySnapshot snapshot,
  }) async {
    if (snapshot.elements.isEmpty) {
      return 0;
    }
    final byScene = <String, List<ScreenplayElement>>{};
    for (final item in snapshot.elements) {
      if (!currentDocument.scenes.containsKey(item.sceneId)) {
        continue;
      }
      byScene.putIfAbsent(item.sceneId, () => []).add(
        ScreenplayElement(
          type: screenplayElementTypeFromName(item.type),
          text: item.text,
          characterId: item.characterId,
          extension: item.extension,
        ),
      );
    }

    var restoredScenes = 0;
    for (final sceneId in currentDocument.sceneOrder) {
      final elements = byScene[sceneId];
      if (elements == null) {
        continue;
      }
      await screenplayService.writeElements(
        sceneId: sceneId,
        elements: elements,
        restoreHistory: true,
      );
      restoredScenes += 1;
    }
    return restoredScenes;
  }

  Future<void> deleteSnapshot(String episodeId, String snapshotId) async {
    final existing = await listSnapshots(episodeId);
    final updated = existing.where((s) => s.id != snapshotId).toList();
    await database.appStateDao.set(
      key: storageKey(episodeId),
      value: jsonEncode([for (final item in updated) item.toJson()]),
    );
  }

  static List<String> documentToLines(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
  }) {
    return ScreenplayFormatCodec.exportToPlainText(
      document,
      characterNames: characterNames,
      locationNames: locationNames,
    ).split('\n');
  }

  /// 计算旧行与新行之间的最小行级差异（基于 LCS）。
  static List<ScreenplayDiffLine> computeLineDiff(
    List<String> oldLines,
    List<String> newLines,
  ) {
    final m = oldLines.length;
    final n = newLines.length;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (oldLines[i] == newLines[j]) {
          dp[i][j] = 1 + dp[i + 1][j + 1];
        } else {
          dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1]);
        }
      }
    }

    final result = <ScreenplayDiffLine>[];
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (oldLines[i] == newLines[j]) {
        result.add(ScreenplayDiffLine(kind: ScreenplayDiffKind.equal, text: oldLines[i]));
        i += 1;
        j += 1;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        result.add(ScreenplayDiffLine(kind: ScreenplayDiffKind.removed, text: oldLines[i]));
        i += 1;
      } else {
        result.add(ScreenplayDiffLine(kind: ScreenplayDiffKind.added, text: newLines[j]));
        j += 1;
      }
    }
    while (i < m) {
      result.add(ScreenplayDiffLine(kind: ScreenplayDiffKind.removed, text: oldLines[i]));
      i += 1;
    }
    while (j < n) {
      result.add(ScreenplayDiffLine(kind: ScreenplayDiffKind.added, text: newLines[j]));
      j += 1;
    }
    return result;
  }
}
