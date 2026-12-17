// 职责: 将 AI 艺术评审记录保存在节点 metadata.artCritiques（不新增表、不自动改图）。
// 关联文件:
//   lib/shared/models/production/art_critique.dart
//   lib/desktop/features/production/art_critique_dialog.dart
import '../../database/novel_content_database.dart';
import '../../models/production/art_critique.dart';
import '../storyboard/service.dart';
import 'canvas_history.dart';
import 'canvas_service.dart';

const String artCritiqueMetadataKey = 'artCritiques';
const int artCritiqueRecordLimit = 10;

class ArtCritiqueRecords {
  const ArtCritiqueRecords(this.service);

  final ProductionCanvasService service;

  List<ArtCritiqueReport> records(CanvasNode node) {
    final raw = node.metadata?[artCritiqueMetadataKey];
    if (raw is! List) return const [];
    final result = <ArtCritiqueReport>[];
    for (final item in raw) {
      if (item is Map) {
        result.add(
          ArtCritiqueReport.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    return result;
  }

  Future<CanvasNode> save(
    String nodeId,
    ArtCritiqueReport report, {
    CanvasHistory? history,
  }) async {
    final node = await service.requireNode(nodeId);
    if (node.type != canvasNodeTypeImage &&
        node.type != canvasNodeTypeVideo) {
      throw const StoryboardException('invalid_config');
    }
    final existing = records(node);
    final updated = [report, ...existing].take(artCritiqueRecordLimit).toList();
    return service.updateNodeMetadata(
      nodeId,
      (metadata) => {
        ...?metadata,
        artCritiqueMetadataKey: [for (final item in updated) item.toJson()],
      },
      history: history,
    );
  }
}
