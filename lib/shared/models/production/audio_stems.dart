// 职责: 人声/伴奏分离能力目录、输入限制与任务状态模型。
// 关联文件:
//   lib/shared/services/production/media_service.dart
//   lib/shared/services/production/stem_separation_orchestrator.dart
//   lib/desktop/features/production/stem_separation_card.dart
import 'package:flutter/foundation.dart';

import '../../localization/locale_keys.dart';
import '../../services/production/ffmpeg_runner.dart';
import 'media.dart';

/// 人声/伴奏分离实现目录条目。只声明真实可用且本地可验证的实现。
class StemSeparationCapability {
  const StemSeparationCapability({
    required this.id,
    required this.labelKey,
    required this.local,
    required this.maxDuration,
    required this.maxBytes,
    required this.requiresStereo,
    required this.supportsStemSeparation,
  });

  final String id;

  /// 展示文案的本地化 key；模型层不保存任何语言的可见文案。
  final String labelKey;
  final bool local;
  final Duration maxDuration;
  final int maxBytes;
  final bool requiresStereo;
  final bool supportsStemSeparation;
}

/// 内置本地实现：FFmpeg 立体声中置提取（人声=中置带通，伴奏=侧声道相位抵消）。
/// 这是真实可执行的本地 DSP 处理，非 Demucs 类神经网络分离；质量上限如实声明。
const StemSeparationCapability builtinCenterChannelStemCapability =
    StemSeparationCapability(
      id: 'builtin.center_channel',
      labelKey: LocaleKeys.productionStemCenterLabel,
      local: true,
      maxDuration: Duration(minutes: 10),
      maxBytes: 250 * 1024 * 1024,
      requiresStereo: true,
      supportsStemSeparation: true,
    );

/// 云端分轨渠道目录：当前没有已接入且确认支持分轨的供应商，保持为空，
/// UI 按能力目录禁用并提示，不伪造云端能力。
const List<StemSeparationCapability> declaredCloudStemCapabilities = [];

/// 当前可用分离能力：需要本机 FFmpeg 可用（本地实现）与已声明云端能力。
List<StemSeparationCapability> availableStemSeparationCapabilities({
  required bool ffmpegAvailable,
}) => [
  if (ffmpegAvailable) builtinCenterChannelStemCapability,
  ...declaredCloudStemCapabilities.where((item) => item.supportsStemSeparation),
];

/// 输入是否可用；返回错误码（`stem_duration_limit` / `stem_size_limit` /
/// `stem_mono_unsupported` / `stem_no_audio`），null 表示通过。
String? validateStemSeparationInput({
  required MediaInfo info,
  required int fileBytes,
  required StemSeparationCapability capability,
}) {
  if (!info.hasAudio) return 'stem_no_audio';
  if (info.duration > capability.maxDuration) return 'stem_duration_limit';
  if (fileBytes > capability.maxBytes) return 'stem_size_limit';
  if (capability.requiresStereo &&
      info.audioChannels != null &&
      info.audioChannels! < 2) {
    return 'stem_mono_unsupported';
  }
  return null;
}

enum StemTaskState { running, done, failed, cancelled }

class StemSeparationTaskResult {
  const StemSeparationTaskResult({
    required this.vocalNodeId,
    required this.accompanimentNodeId,
    required this.vocalAssetId,
    required this.accompanimentAssetId,
  });

  final String vocalNodeId;
  final String accompanimentNodeId;
  final String vocalAssetId;
  final String accompanimentAssetId;
}

/// 非阻塞任务卡控制器：收起/取消/重试/查看结果，不抢输入焦点。
class StemSeparationTaskController extends ChangeNotifier {
  StemSeparationTaskController({
    required this.id,
    required this.sourceNodeId,
    required this.title,
  });

  final String id;
  final String sourceNodeId;
  final String title;

  StemTaskState state = StemTaskState.running;
  String? errorCode;
  String? errorMessage;
  bool collapsed = false;
  StemSeparationTaskResult? result;
  MediaCancellation? _cancellation;
  Future<StemSeparationTaskResult> Function(
    StemSeparationTaskController task,
    MediaCancellation cancellation,
  )?
  _runner;
  bool _disposed = false;

  bool get isRunning => state == StemTaskState.running;
  bool get canRetry =>
      state == StemTaskState.failed || state == StemTaskState.cancelled;

  void toggleCollapsed() {
    collapsed = !collapsed;
    _notify();
  }

  /// 绑定当前执行能力并运行；取消后再次调用 retry 可重新执行。
  Future<void> start(
    Future<StemSeparationTaskResult> Function(
      StemSeparationTaskController task,
      MediaCancellation cancellation,
    ) runner,
  ) async {
    _runner = runner;
    await _run();
  }

  Future<void> retry() async {
    if (_runner == null || isRunning) return;
    await _run();
  }

  Future<void> _run() async {
    state = StemTaskState.running;
    errorCode = null;
    errorMessage = null;
    result = null;
    _notify();
    try {
      final runner = _runner;
      if (runner == null) return;
      final cancellation = MediaCancellation();
      _cancellation = cancellation;
      final value = await runner(this, cancellation);
      if (state == StemTaskState.cancelled) return;
      result = value;
      state = StemTaskState.done;
    } on MediaException catch (error) {
      if (state == StemTaskState.cancelled ||
          error.reason == MediaFailure.cancelled) {
        state = StemTaskState.cancelled;
        errorCode = 'cancelled';
      } else {
        state = StemTaskState.failed;
        errorCode = error.message ?? error.reason.name;
        errorMessage = error.toString();
      }
    } catch (error) {
      if (state == StemTaskState.cancelled) return;
      state = StemTaskState.failed;
      errorCode = 'stem_failed';
      errorMessage = '$error';
    }
    _notify();
  }

  Future<void> cancel() async {
    if (!isRunning) return;
    state = StemTaskState.cancelled;
    errorCode = 'cancelled';
    final cancellation = _cancellation;
    if (cancellation != null) {
      try {
        await cancellation.cancel();
      } catch (_) {
        // 取消失败仍保持已取消状态，原生任务结束时会清理临时文件。
      }
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 任务中心：保存最近的任务列表，供画布浮层任务卡展示。
class StemSeparationTaskHub extends ChangeNotifier {
  final List<StemSeparationTaskController> tasks = [];
  static const int maxTasks = 5;

  StemSeparationTaskController create({
    required String sourceNodeId,
    required String title,
  }) {
    final task = StemSeparationTaskController(
      id: 'stem_${DateTime.now().microsecondsSinceEpoch}',
      sourceNodeId: sourceNodeId,
      title: title,
    );
    tasks.insert(0, task);
    while (tasks.length > maxTasks) {
      tasks.removeLast().dispose();
    }
    notifyListeners();
    return task;
  }

  void remove(StemSeparationTaskController task) {
    if (!tasks.remove(task)) return;
    task.dispose();
    notifyListeners();
  }
}
