// 职责: 文风样文、AI 深度画像与章节自动体检记录的读取入口 — plain Riverpod，避免新增 codegen。
// 关联文件:
//   lib/shared/services/novel_style.dart
//   lib/shared/services/novel_style_ai_profile.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/novel_style.dart';
import '../services/novel_style_ai_profile.dart';
import 'novel_providers.dart';

final novelStyleProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, novelId) async {
    final database = ref.watch(appDatabaseProvider);
    return readNovelStyle(database, novelId);
  },
);

/// 已采纳的 AI 深度画像；没生成过或存档损坏都是 null。
final novelStyleProfileProvider =
    FutureProvider.autoDispose.family<StyleAiProfile?, String>((
      ref,
      novelId,
    ) async {
      final database = ref.watch(appDatabaseProvider);
      return decodeStyleAiProfile(await readNovelStyleProfile(database, novelId));
    });

/// 章节自动体检记录的最小键。record 类型自带结构相等，适合当 family 参数。
typedef ChapterStyleCheckTarget = ({String novelId, String chapterId});

/// 某一章上次自动体检的分数；读不到就当没有记录，不猜。
final chapterStyleCheckRecordProvider =
    FutureProvider.autoDispose
        .family<ChapterStyleCheckRecord?, ChapterStyleCheckTarget>(
          (ref, target) async {
            final database = ref.watch(appDatabaseProvider);
            return readChapterStyleCheckRecord(
              database,
              target.novelId,
              target.chapterId,
            );
          },
        );
