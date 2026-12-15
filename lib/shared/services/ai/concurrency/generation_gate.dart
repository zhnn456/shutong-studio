// 职责: 生成任务的并发闸门 — 限制同时在跑的 provider 请求数，超出的排队等待，避免批量生成把上游限流打穿
// 关联文件:
//   lib/shared/services/ai/codemode/scheduler.dart（同一套准入模式，那边管 codemode 实例）
//   lib/shared/services/production/image_service.dart
//   lib/shared/services/production/audio_service.dart
//   lib/shared/providers/production_images.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

/// 闸门拒绝：队列已满，或等待超时。
class GenerationGateException implements Exception {
  const GenerationGateException(this.code);

  /// `gate_busy`（队列满）/ `gate_closed`（服务已释放）/ `gate_timeout`。
  final String code;

  @override
  String toString() => 'GenerationGateException($code)';
}

/// 一次准入租约。归还在 [release]，重复归还是安全的。
class GenerationLease {
  GenerationLease._(this._gate);

  final GenerationGate _gate;
  bool _released = false;

  /// 归还名额；之前排队的第一位会立刻被放行。
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _gate._release();
  }
}

/// 生成并发闸门。
///
/// 为什么不是简单的"串行"：用户点第二张图时不该等第一张跑完才开始准备参数，
/// 但也不该二十张一起打到同一个 key 上触发 429。这里只卡"同时在跑"的数量，
/// 排队的人按先来后到，任一任务结束立刻补位。
///
/// 为什么不用 [Semaphore] 之流的现成包：本仓库已有 codemode 的准入实现，
/// 保持一致的模式（租约 + 超时 + 可观测计数）比多引一个依赖更容易维护。
class GenerationGate {
  GenerationGate({
    int maxActive = 2,
    this.maxQueued = 32,
    this.waitTimeout = const Duration(minutes: 10),
  }) : assert(maxActive > 0),
       assert(maxQueued >= 0),
       _maxActive = maxActive;

  /// 同时在跑的上限；批量场景按 key 的限流档位调整。
  int _maxActive;
  int get maxActive => _maxActive;

  /// 排队上限：再多就不是"排队"而是"我不该一次点这么多"。
  final int maxQueued;

  /// 排队等待上限；超过就报错让用户重试，而不是无声挂着。
  final Duration waitTimeout;

  final Queue<_Waiter> _queue = Queue();
  int _active = 0;
  bool _disposed = false;

  int get activeCount => _active;
  int get queuedCount => _queue.length;

  /// 供 UI 显示"正在跑 N 个 / 还有 M 个排队"。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 运行时调整并发上限（设置页用）。调小时不打断进行中的任务。
  void setMaxActive(int value) {
    assert(value > 0);
    if (_maxActive == value) {
      return;
    }
    _maxActive = value;
    _pump();
    _notify();
  }

  /// 申请一个并发名额。
  ///
  /// 有空位立即返回；否则排队，队满或等待超时抛 [GenerationGateException]。
  Future<GenerationLease> acquire({String? label}) async {
    if (_disposed) {
      throw const GenerationGateException('gate_closed');
    }
    if (_active < _maxActive) {
      _active++;
      _notify();
      return GenerationLease._(this);
    }
    if (_queue.length >= maxQueued) {
      throw const GenerationGateException('gate_busy');
    }
    final waiter = _Waiter(label);
    _queue.add(waiter);
    _notify();
    waiter.timer = Timer(waitTimeout, () {
      if (!_queue.remove(waiter)) {
        return;
      }
      waiter.timer = null;
      _notify();
      if (!waiter.result.isCompleted) {
        waiter.result.completeError(
          const GenerationGateException('gate_timeout'),
        );
      }
    });
    return waiter.result.future;
  }

  void _release() {
    if (_active > 0) {
      _active--;
    }
    _pump();
    _notify();
  }

  void _pump() {
    while (!_disposed && _active < _maxActive && _queue.isNotEmpty) {
      final waiter = _queue.removeFirst();
      waiter.timer?.cancel();
      waiter.timer = null;
      _active++;
      waiter.result.complete(GenerationLease._(this));
    }
  }

  void _notify() {
    revision.value = revision.value + 1;
  }

  void dispose() {
    _disposed = true;
    for (final waiter in _queue) {
      waiter.timer?.cancel();
      waiter.timer = null;
      if (!waiter.result.isCompleted) {
        waiter.result.completeError(
          const GenerationGateException('gate_closed'),
        );
      }
    }
    _queue.clear();
    _notify();
  }
}

class _Waiter {
  _Waiter(this.label);

  final String? label;
  final Completer<GenerationLease> result = Completer<GenerationLease>();
  Timer? timer;
}
