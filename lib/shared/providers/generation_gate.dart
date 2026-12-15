// 职责: 全局生成并发闸门 provider — 图片/音频等生成任务共用同一个"同时跑几个"上限
// 关联文件:
//   lib/shared/services/ai/concurrency/generation_gate.dart
//   lib/shared/providers/production_images.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../services/ai/concurrency/generation_gate.dart';

/// 全应用一个闸门。
///
/// 默认上限 2：单张生成完全无感（1 < 2 直接放行），批量时把"二十张一起打同一个
/// key"压成两条流水线，避免上游 429 与额度风控。用户在设置里调上限走
/// [GenerationGate.setMaxActive]。
final generationGateProvider = Provider<GenerationGate>((ref) {
  final gate = GenerationGate();
  ref.onDispose(gate.dispose);
  return gate;
});
