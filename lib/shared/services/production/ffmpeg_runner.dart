// 职责: 执行可取消的原生媒体会话，保留命令退出码与日志，并为媒体业务转换失败。
// 关联文件:
//   lib/shared/services/production/media_service.dart
//   lib/shared/models/production/media.dart
//   lib/shared/services/production/runtime.dart

import 'dart:async';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/abstract_session.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:ffmpeg_kit_flutter_new/statistics.dart';
import 'package:ffmpeg_kit_flutter_new/level.dart';
import 'package:ffmpeg_kit_flutter_new/log.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../../logger/app_logger.dart';
import '../../models/production/media.dart';
import 'runtime.dart';

final _log = AppLogger.forModule('Media');

/// 请求取消后等待原生会话收尾的上限。
///
/// FFmpegKit 的原生会话在少数情况下不会回调（Windows 下尤其容易撞上），
/// 无上限地等待收尾会让导入、导出入口永久挂起，界面就表现为「彻底卡死」。
/// 超过该时限一律放弃等待，由调用方按超时上报。
const Duration kNativeSettleLimit = Duration(seconds: 8);

/// 探测会话的执行上限：ffprobe 正常在毫秒级返回，超过即视为原生会话卡死。
const Duration kProbeDeadline = Duration(seconds: 60);

/// 编码会话的静默上限：这么久没有任何进度回调，即视为原生会话卡死并主动取消。
const Duration kEncodeStallLimit = Duration(seconds: 180);

/// FFmpegKit retains thread-local overwrite flags between executions. Reset
/// both through FFmpeg's boolean negation options before applying this call's
/// policy. FFprobe has no overwrite options and must not use this prefix.
List<String> ffmpegSessionArguments(List<String> arguments) => [
  '-noy',
  '-non',
  ...arguments,
];

/// FFprobe writes its machine output through FFmpegKit's STDERR channel.
/// Diagnostic levels (including the banner and warnings) are not JSON.
String ffmpegProbeOutput(Iterable<Log> logs) => logs
    .where((log) => log.getLevel() == Level.avLogStderr)
    .map((log) => log.getMessage())
    .join();

/// Keep native error details useful without retaining local paths or URLs.
String ffmpegFailureDetail(
  String output,
  List<String> arguments, {
  int limit = 4096,
}) {
  var detail = output;
  for (final argument in arguments) {
    if (argument.startsWith('/') ||
        argument.startsWith('\\\\') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(argument)) {
      detail = detail.replaceAll(argument, '<path>');
    }
  }
  detail = detail
      .replaceAll(RegExp(r'''[A-Za-z][A-Za-z0-9+.-]*://[^\s"']+'''), '<url>')
      .replaceAll(RegExp(r"'(/|[A-Za-z]:[\\/]|\\\\)[^'\r\n]*'"), "'<path>'")
      .replaceAll(RegExp(r'"(/|[A-Za-z]:[\\/]|\\\\)[^"\r\n]*"'), '"<path>"');
  return detail.length <= limit
      ? detail
      : '[truncated] ${detail.substring(detail.length - limit)}';
}

/// Read a completed native session for probe, frame and rendering operations.
Future<String> readFfmpegSessionOutput(
  AbstractSession session, {
  required bool probe,
  required MediaCancellation cancellation,
  required List<String> arguments,
}) async {
  ReturnCode? code;
  Object? unavailable;
  try {
    code = await session.getReturnCode();
  } catch (error) {
    unavailable = error;
  }
  if (cancellation.cancelled || ReturnCode.isCancel(code)) {
    throw const MediaException(MediaFailure.cancelled);
  }
  if (unavailable != null) {
    // The bounded native history can drop a finished session before its
    // result is read; the outcome is then unknown and must not pass as valid.
    _log.error(
      'native ${probe ? 'probe' : 'encode'} result unavailable '
      'session=${session.getSessionId()} error=$unavailable',
    );
    throw MediaException(
      probe ? MediaFailure.invalid_media : MediaFailure.encoding_failed,
      nativeSessionId: session.getSessionId(),
      message: 'Native session result unavailable: $unavailable',
    );
  }
  if (!ReturnCode.isSuccess(code)) {
    final logs = await session.getAllLogs();
    final details = logs
        .where((log) => log.getLevel() <= Level.avLogError)
        .map((log) => log.getMessage())
        .join();
    final nativeLog = ffmpegFailureDetail(
      logs.map((log) => log.getMessage()).join(),
      arguments,
      limit: 65536,
    );
    final failure = code == null ? await session.getFailStackTrace() : null;
    final message = ffmpegFailureDetail(
      [
        if (details.trim().isNotEmpty) details.trim(),
        if (failure != null && failure.trim().isNotEmpty) failure.trim(),
      ].join('\n'),
      arguments,
    );
    _log.error(
      'native ${probe ? 'probe' : 'encode'} failed '
      'session=${session.getSessionId()} code=${code?.getValue()} '
      'detail=$message',
    );
    throw MediaException(
      probe ? MediaFailure.invalid_media : MediaFailure.encoding_failed,
      nativeSessionId: session.getSessionId(),
      nativeExitCode: code?.getValue(),
      message: message.isNotEmpty
          ? message
          : nativeLog.trim().isNotEmpty
          ? ffmpegFailureDetail(nativeLog.trim(), arguments)
          : null,
      nativeLog: nativeLog,
    );
  }
  return probe
      ? ffmpegProbeOutput(await session.getAllLogs())
      : (await session.getOutput()) ?? '';
}

/// 解析 FFmpeg `select='gt(scene,N)',metadata=print:key=lavfi.scene_score` 日志。
///
/// 每帧输出先有 `pts_time:` 行，再有 `lavfi.scene_score=` 行；乱序或缺失分数的帧忽略。
/// 返回按时间升序的 (时间, 分数) 候选，不做去抖/合并（由自动拆镜模型处理）。
List<({Duration at, double score})> parseFfmpegSceneDetection(String output) {
  final cuts = <({Duration at, double score})>[];
  double? pending;
  final timePattern = RegExp(r'pts_time:([0-9]+(?:\.[0-9]+)?)');
  final scorePattern = RegExp(r'lavfi\.scene_score=([0-9]+(?:\.[0-9]+)?)');
  for (final line in output.split('\n')) {
    final timeMatch = timePattern.firstMatch(line);
    if (timeMatch != null) {
      pending = double.tryParse(timeMatch.group(1)!);
    }
    final scoreMatch = scorePattern.firstMatch(line);
    if (scoreMatch != null) {
      final score = double.tryParse(scoreMatch.group(1)!);
      if (score != null && pending != null && score.isFinite) {
        cuts.add((
          at: Duration(microseconds: (pending * 1000000).round()),
          score: score,
        ));
      }
      pending = null;
    }
  }
  cuts.sort((left, right) => left.at.compareTo(right.at));
  return cuts;
}

class MediaCancellation {
  void Function(Duration processed)? onProgress;
  bool _cancelled = false;
  Future<void> Function()? _cancel;
  final List<void Function()> _listeners = [];
  bool get cancelled => _cancelled;
  Future<void> cancel() async {
    _cancelled = true;
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
    await _cancel?.call();
  }

  void addCancelListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeCancelListener(void Function() listener) {
    _listeners.remove(listener);
  }

  Future<void> bind(Future<void> Function() cancel) async {
    _cancel = cancel;
    if (_cancelled) {
      await cancel();
    }
  }

  void unbind() => _cancel = null;
}

class FfmpegExecutionResult {
  const FfmpegExecutionResult({
    required this.exitCode,
    this.output = '',
    this.cancelled = false,
    this.errorCode,
    this.error,
  });

  static Future<FfmpegExecutionResult> fromSession(
    AbstractSession session, {
    required bool cancelled,
  }) async {
    int? code;
    var output = '';
    String? error;
    try {
      code = (await session.getReturnCode())?.getValue();
    } catch (failure) {
      error = failure.toString();
    }
    try {
      output = (await session.getOutput()) ?? '';
      if (code == null && error == null) {
        error = await session.getFailStackTrace();
      }
    } catch (failure) {
      error = [?error, failure.toString()].join('\n');
    }
    return FfmpegExecutionResult(
      exitCode: code,
      output: output,
      cancelled: cancelled || code == ReturnCode.cancel,
      errorCode: code == null || error != null ? 'execution_failed' : null,
      error: error,
    );
  }

  final int? exitCode;
  final String output;
  final bool cancelled;
  final String? errorCode, error;
}

void Function(Statistics) _reportProgress(MediaCancellation cancellation) =>
    (statistics) => cancellation.onProgress?.call(
      Duration(milliseconds: statistics.getTime().round()),
    );

/// Completion comes from the reply to FFmpegKitConfig.ffmpegExecute /
/// ffprobeExecute. The async execute API instead delivers completion by
/// looking the session up in the native history, which evicts in creation
/// order (running sessions included); an evicted session then never completes
/// and would hold the encoding queue forever.
/// 监视一个编码会话是否还有心跳；长时间静默即判定卡死并主动取消。
///
/// 导出或导入撞上原生会话不回调时，没有这层看门狗，等待方会永远挂住，
/// 后续所有排队的编码/截帧也跟着永久等待，界面整体失去响应。
class NativeSessionWatchdog {
  NativeSessionWatchdog({
    required this.sessionId,
    this.stallLimit = kEncodeStallLimit,
    Duration pollInterval = const Duration(seconds: 5),
    FutureOr<void> Function(int? sessionId)? cancel,
  }) : _pollInterval = pollInterval,
       _cancel = cancel ?? _cancelSession,
       _lastBeat = DateTime.now();

  final int? sessionId;
  final Duration stallLimit;
  final Duration _pollInterval;
  final FutureOr<void> Function(int? sessionId) _cancel;
  final Completer<MediaException> _stalled = Completer<MediaException>();
  DateTime _lastBeat;
  Timer? _timer;

  static Future<void> _cancelSession(int? sessionId) =>
      FFmpegKit.cancel(sessionId!);

  /// 会话被判定卡死时完成；正常结束时永不完成。
  Future<MediaException> get stalled => _stalled.future;

  /// 每次收到原生日志或进度回调都要叫一次，表示会话还活着。
  void beat() => _lastBeat = DateTime.now();

  bool get started => _timer != null;

  void start() {
    if (_timer != null) {
      return;
    }
    _timer = Timer.periodic(_pollInterval, (_) {
      if (_stalled.isCompleted) {
        return;
      }
      if (DateTime.now().difference(_lastBeat) < stallLimit) {
        return;
      }
      _stalled.complete(
        const MediaException(
          MediaFailure.timeout,
          message: 'Native session stalled without progress',
        ),
      );
      // 取消只是尽力而为：原生会话可能已经僵死，取消调用本身也可能同步抛错，
      // 所以这里既接同步异常也接异步失败，绝不把异常漏到定时器里。
      try {
        final cancellation = _cancel(sessionId);
        if (cancellation is Future<void>) {
          unawaited(
            cancellation.catchError((Object error) {
              _log.warning('stalled session cancel failed: $error');
            }),
          );
        }
      } catch (error) {
        _log.warning('stalled session cancel threw: $error');
      }
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

class FfmpegRunner {
  FfmpegRunner();

  static Future<void> _encodingTail = Future.value();

  Future<FfmpegExecutionResult> executeCommand(
    List<String> arguments, {
    required MediaCancellation cancellation,
  }) => serialize(cancellation, () => _executeCommand(arguments, cancellation));

  /// 真实探测本机 FFmpeg 是否可执行（`-version` 成功返回 0）。
  Future<bool> probeAvailable() async {
    try {
      final result = await executeCommand(
        const ['-version'],
        cancellation: MediaCancellation(),
      );
      return !result.cancelled && result.exitCode == 0;
    } catch (error) {
      _log.info('ffmpeg availability probe failed: $error');
      return false;
    }
  }

  Future<FfmpegExecutionResult> _executeCommand(
    List<String> arguments,
    MediaCancellation cancellation,
  ) async {
    if (cancellation.cancelled) {
      return const FfmpegExecutionResult(exitCode: null, cancelled: true);
    }
    var started = false;
    try {
      await initializeMediaRuntime();
      if (cancellation.cancelled) {
        return const FfmpegExecutionResult(exitCode: null, cancelled: true);
      }
      final session = await FFmpegSession.create(
        ffmpegSessionArguments(arguments),
        null,
        null,
        _reportProgress(cancellation),
      );
      final id = session.getSessionId();
      if (id == null) {
        return const FfmpegExecutionResult(
          exitCode: null,
          errorCode: 'start_failed',
          error: 'FFmpegKit did not create a native session.',
        );
      }
      await cancellation.bind(() => FFmpegKit.cancel(id));
      if (cancellation.cancelled) {
        return const FfmpegExecutionResult(exitCode: null, cancelled: true);
      }
      await FFmpegKitConfig.ffmpegExecute(session).timeout(
        kProbeDeadline,
        onTimeout: () async {
          await _cancelAndSettle(id, cancellation);
          throw const MediaException(
            MediaFailure.timeout,
            message: 'Native command did not settle',
          );
        },
      );
      started = true;
      final outcome = await FfmpegExecutionResult.fromSession(
        session,
        cancelled: cancellation.cancelled,
      );
      if (outcome.exitCode != 0) {
        _log.error(
          'native command failed session=$id '
          'code=${outcome.exitCode} detail=${ffmpegFailureDetail(outcome.output, arguments)}',
        );
      }
      return outcome;
    } on UnsupportedError {
      rethrow;
    } catch (error) {
      return FfmpegExecutionResult(
        exitCode: null,
        cancelled: cancellation.cancelled,
        errorCode: started ? 'execution_failed' : 'start_failed',
        error: error.toString(),
      );
    } finally {
      cancellation.unbind();
    }
  }

  Future<String> execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (probe) {
      return _execute(arguments, probe: true, cancellation: cancellation);
    }
    return serialize(
      cancellation,
      () => _execute(arguments, probe: false, cancellation: cancellation),
    );
  }

  /// Runs encodes one at a time. A cancelled waiter leaves the queue at once
  /// (its [run] sees the cancellation and starts no native session), while
  /// later encodes still wait for the one ahead of it.
  @visibleForTesting
  static Future<T> serialize<T>(
    MediaCancellation cancellation,
    Future<T> Function() run,
  ) async {
    final previous = _encodingTail;
    final released = Completer<void>();
    _encodingTail = released.future;
    final stopped = Completer<bool>();
    void stop() {
      if (!stopped.isCompleted) {
        stopped.complete(false);
      }
    }

    cancellation.addCancelListener(stop);
    final bool ready;
    try {
      ready = await Future.any([previous.then((_) => true), stopped.future]);
    } finally {
      cancellation.removeCancelListener(stop);
    }
    if (!ready) {
      unawaited(previous.whenComplete(released.complete));
      return run();
    }
    try {
      return await run();
    } finally {
      released.complete();
    }
  }

  Future<String> _execute(
    List<String> arguments, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    await initializeMediaRuntime();
    if (cancellation.cancelled) {
      throw const MediaException(MediaFailure.cancelled);
    }
    final AbstractSession session;
    final Future<void> Function() run;
    if (probe) {
      final ffprobe = await FFprobeSession.create(arguments);
      session = ffprobe;
      run = () => FFmpegKitConfig.ffprobeExecute(ffprobe);
    } else {
      final ffmpeg = await FFmpegSession.create(
        ffmpegSessionArguments(arguments),
        null,
        null,
        _reportProgress(cancellation),
      );
      session = ffmpeg;
      run = () => FFmpegKitConfig.ffmpegExecute(ffmpeg);
    }
    final id = session.getSessionId();
    if (id == null) {
      throw const MediaException(MediaFailure.encoding_failed);
    }
    await cancellation.bind(() => FFmpegKit.cancel(id));
    NativeSessionWatchdog? watchdog;
    if (!probe) {
      // 编码会话带静默看门狗：原生回调断流就取消，避免导出与后续排队请求永久挂起。
      watchdog = NativeSessionWatchdog(sessionId: id);
      final progress = cancellation.onProgress;
      if (progress != null) {
        cancellation.onProgress = (processed) {
          watchdog?.beat();
          progress(processed);
        };
      }
    }
    try {
      if (cancellation.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      watchdog?.start();
      try {
        if (watchdog == null) {
          await run().timeout(
            kProbeDeadline,
            onTimeout: () async {
              await _cancelAndSettle(id, cancellation);
              throw const MediaException(
                MediaFailure.timeout,
                message: 'Native probe did not settle',
              );
            },
          );
        } else {
          Object? runError;
          StackTrace? runStack;
          final running = run().then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {
              runError = error;
              runStack = stack;
            },
          );
          final stalled = await Future.any<MediaException?>([
            running.then<MediaException?>((_) => null),
            watchdog.stalled,
          ]);
          if (stalled != null) {
            await _cancelAndSettle(id, cancellation);
            throw stalled;
          }
          if (runError != null) {
            Error.throwWithStackTrace(runError!, runStack!);
          }
        }
      } catch (error) {
        if (error is MediaException) {
          rethrow;
        }
        throw MediaException(
          probe ? MediaFailure.invalid_media : MediaFailure.encoding_failed,
          nativeSessionId: id,
          message: 'Native session did not start: $error',
        );
      }
      return await readFfmpegSessionOutput(
        session,
        probe: probe,
        cancellation: cancellation,
        arguments: arguments,
      );
    } finally {
      watchdog?.stop();
      cancellation.unbind();
    }
  }

  /// 请求取消并只在 [kNativeSettleLimit] 内观察原生会话，避免二次挂死。
  Future<void> _cancelAndSettle(
    int? sessionId,
    MediaCancellation cancellation,
  ) async {
    try {
      await cancellation.cancel().timeout(kNativeSettleLimit);
    } catch (error) {
      _log.warning('native cancellation request failed: $error');
    }
    try {
      await FFmpegKit.cancel(sessionId!).timeout(kNativeSettleLimit);
    } catch (error) {
      _log.warning('native session cancel failed: $error');
    }
  }
}
