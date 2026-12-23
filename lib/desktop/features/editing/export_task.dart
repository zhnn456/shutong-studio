// 职责: 成片导出任务的状态容器——让渲染脱离导出弹窗的生命周期，
//       弹窗关掉（收到后台）后仍然继续渲染，页面底部进度条与弹窗共享同一份状态。
// 关联文件:
//   lib/desktop/features/editing/export_dialog.dart
//   lib/desktop/features/editing/region.dart
//   lib/shared/services/editing/render_service.dart
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/editing/document.dart';
import '../../../shared/services/editing/render_service.dart';
import '../../../shared/services/production/ffmpeg_runner.dart';
import '../../../shared/services/production/media_service.dart';

final _log = AppLogger.forModule('EditingExport');

/// 导出任务所处阶段。
enum EditingExportStage { idle, running, ready, failed }

/// 全局唯一的导出任务：同一时刻只允许一个导出在跑，避免多个编码互相抢资源。
class EditingExportTask extends ChangeNotifier {
  EditingExportTask();

  /// 应用内共享实例；弹窗、底部进度条、通知都读它。
  static final EditingExportTask instance = EditingExportTask();

  EditingExportStage _stage = EditingExportStage.idle;
  double _progress = 0;
  String _step = 'verify';
  Object? _error;
  EncodedMedia? _output;
  String _title = '';
  String _resolution = '720p';
  String _subtitles = 'burn';
  MediaCancellation _cancellation = MediaCancellation();
  Future<void>? _running;

  EditingExportStage get stage => _stage;
  double get progress => _progress;
  String get step => _step;
  Object? get error => _error;
  EncodedMedia? get output => _output;
  String get title => _title;

  /// 本次导出实际用的分辨率与字幕方式：弹窗关掉再打开要按同一套参数交付。
  String get resolution => _resolution;
  String get subtitles => _subtitles;
  MediaCancellation get cancellation => _cancellation;
  bool get running => _stage == EditingExportStage.running;

  /// 开始导出。重复调用会被忽略（一次只跑一个）。
  Future<void> start({
    required EditingRenderService renderer,
    required EditingDocument document,
    required String resolution,
    required String subtitles,
    required EditingWatermarkCorner? watermark,
    required String title,
  }) {
    final current = _running;
    if (current != null) {
      return current;
    }
    _title = title;
    _resolution = resolution;
    _subtitles = subtitles;
    _error = null;
    _progress = 0;
    _step = 'verify';
    _stage = EditingExportStage.running;
    _cancellation = MediaCancellation();
    notifyListeners();
    final future = _render(
      renderer: renderer,
      document: document,
      resolution: resolution,
      subtitles: subtitles,
      watermark: watermark,
    );
    _running = future;
    return future;
  }

  Future<void> _render({
    required EditingRenderService renderer,
    required EditingDocument document,
    required String resolution,
    required String subtitles,
    required EditingWatermarkCorner? watermark,
  }) async {
    try {
      final result = await renderer.render(
        document,
        cancellation: _cancellation,
        resolution: resolution,
        subtitles: subtitles,
        watermark: watermark,
        progress: (step, value) {
          _step = step;
          _progress = value;
          notifyListeners();
        },
      );
      await _disposeOutput();
      _output = result;
      _stage = EditingExportStage.ready;
    } on Object catch (error, stack) {
      _log.error('failed', error: error, stackTrace: stack);
      _error = error;
      _stage = EditingExportStage.failed;
    } finally {
      _running = null;
      notifyListeners();
    }
  }

  /// 用户主动取消进行中的导出。
  Future<void> cancel() => _cancellation.cancel();

  /// 清空任务与临时产物；导出成功并被用户取走后调用。
  Future<void> reset() async {
    if (running) {
      await cancel();
      await _running;
    }
    await _disposeOutput();
    _stage = EditingExportStage.idle;
    _progress = 0;
    _step = 'verify';
    _error = null;
    _title = '';
    notifyListeners();
  }

  Future<void> _disposeOutput() async {
    final previous = _output;
    _output = null;
    if (previous != null) {
      try {
        await previous.dispose();
      } on Object catch (error) {
        _log.warning('dispose output failed: $error');
      }
    }
  }
}