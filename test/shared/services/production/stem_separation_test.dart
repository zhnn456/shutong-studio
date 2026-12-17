// 职责: 验证人声/伴奏分离的能力声明、预检限制、任务控制器取消/重试/收起与浮层任务卡。
// 关联文件:
//   lib/shared/models/production/audio_stems.dart
//   lib/shared/services/production/stem_separation_orchestrator.dart
//   lib/desktop/features/production/stem_separation_card.dart
import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/desktop/features/production/stem_separation_card.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/production/audio_stems.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/services/production/stem_separation_orchestrator.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _stereo = MediaInfo(
  duration: Duration(seconds: 30),
  hasAudio: true,
  hasVideo: false,
  audioChannels: 2,
);

Widget _wrap(Widget child) => EasyLocalization(
  supportedLocales: const [Locale('en')],
  path: 'assets/translations',
  assetLoader: const MergingAssetLoader(),
  startLocale: const Locale('en'),
  fallbackLocale: const Locale('en'),
  child: Builder(
    builder: (context) => MaterialApp(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      theme: RevericThemeData.reveric.toThemeData(),
      home: RevericTheme(
        data: RevericThemeData.reveric,
        child: Scaffold(body: child),
      ),
    ),
  ),
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  test('capability catalog is honest about local ffmpeg and cloud availability', () {
    expect(availableStemSeparationCapabilities(ffmpegAvailable: false), isEmpty);
    final available = availableStemSeparationCapabilities(ffmpegAvailable: true);
    expect(available.map((item) => item.id), ['builtin.center_channel']);
    final builtin = available.single;
    expect(builtin.local, isTrue);
    expect(builtin.supportsStemSeparation, isTrue);
    expect(builtin.requiresStereo, isTrue);
    expect(builtin.maxDuration, const Duration(minutes: 10));
    expect(builtin.maxBytes, 250 * 1024 * 1024);
    expect(declaredCloudStemCapabilities, isEmpty);
  });

  test('preflight reports unavailable, wrong capability and input limit codes', () {
    const orchestrator = StemSeparationOrchestrator();
    expect(
      orchestrator.preflight(
        info: _stereo,
        fileBytes: 1024,
        ffmpegAvailable: false,
      ),
      'stem_unavailable',
    );
    expect(
      orchestrator.preflight(
        info: _stereo,
        fileBytes: 1024,
        ffmpegAvailable: true,
        capabilityId: 'missing',
      ),
      'stem_capability_unavailable',
    );
    expect(
      orchestrator.preflight(
        info: _stereo,
        fileBytes: 1024,
        ffmpegAvailable: true,
      ),
      isNull,
    );
    expect(
      orchestrator.preflight(
        info: const MediaInfo(
          duration: Duration(seconds: 30),
          hasAudio: true,
          hasVideo: false,
          audioChannels: 1,
        ),
        fileBytes: 1024,
        ffmpegAvailable: true,
      ),
      'stem_mono_unsupported',
    );
    expect(
      orchestrator.preflight(
        info: const MediaInfo(
          duration: Duration(seconds: 30),
          hasAudio: false,
          hasVideo: true,
          audioChannels: 2,
        ),
        fileBytes: 1024,
        ffmpegAvailable: true,
      ),
      'stem_no_audio',
    );
    expect(
      orchestrator.preflight(
        info: const MediaInfo(
          duration: Duration(minutes: 11),
          hasAudio: true,
          hasVideo: false,
          audioChannels: 2,
        ),
        fileBytes: 1024,
        ffmpegAvailable: true,
      ),
      'stem_duration_limit',
    );
    expect(
      orchestrator.preflight(
        info: _stereo,
        fileBytes: 251 * 1024 * 1024,
        ffmpegAvailable: true,
      ),
      'stem_size_limit',
    );
  });

  test('task hub caps tasks and controller handles cancel, retry and collapse', () async {
    final hub = StemSeparationTaskHub();
    addTearDown(hub.dispose);
    for (var i = 0; i < StemSeparationTaskHub.maxTasks + 2; i++) {
      hub.create(sourceNodeId: 'n$i', title: 'task $i');
    }
    expect(hub.tasks.length, StemSeparationTaskHub.maxTasks);
    expect(hub.tasks.first.title, 'task ${StemSeparationTaskHub.maxTasks + 1}');

    const result = StemSeparationTaskResult(
      vocalNodeId: 'v-node',
      accompanimentNodeId: 'a-node',
      vocalAssetId: 'v-asset',
      accompanimentAssetId: 'a-asset',
    );
    var calls = 0;
    final pending = Completer<StemSeparationTaskResult>();
    final task = StemSeparationTaskController(
      id: 'stem-test',
      sourceNodeId: 'n',
      title: '人声 / 伴奏',
    );
    addTearDown(task.dispose);
    final first = task.start((controller, cancellation) async {
      calls++;
      if (calls == 1) return pending.future;
      return result;
    });
    expect(task.state, StemTaskState.running);
    expect(task.canRetry, isFalse);
    task.toggleCollapsed();
    expect(task.collapsed, isTrue);
    task.toggleCollapsed();
    expect(task.collapsed, isFalse);

    await task.cancel();
    expect(task.state, StemTaskState.cancelled);
    expect(task.errorCode, 'cancelled');
    expect(task.canRetry, isTrue);
    pending.complete(result);
    await first;
    expect(task.state, StemTaskState.cancelled);
    expect(task.result, isNull);

    await task.retry();
    expect(task.state, StemTaskState.done);
    expect(task.result, same(result));
    expect(task.canRetry, isFalse);
    expect(task.errorCode, isNull);
  });

  test('task controller maps MediaException message to error code and allows retry', () async {
    const stemError = MediaException(
      MediaFailure.invalid_media,
      message: 'stem_mono_unsupported',
    );
    var calls = 0;
    final task = StemSeparationTaskController(
      id: 'stem-retry',
      sourceNodeId: 'n',
      title: '人声 / 伴奏',
    );
    addTearDown(task.dispose);
    await task.start((controller, cancellation) async {
      calls++;
      if (calls == 1) throw stemError;
      return const StemSeparationTaskResult(
        vocalNodeId: 'v',
        accompanimentNodeId: 'a',
        vocalAssetId: 'va',
        accompanimentAssetId: 'aa',
      );
    });
    expect(task.state, StemTaskState.failed);
    expect(task.errorCode, 'stem_mono_unsupported');
    expect(task.canRetry, isTrue);
    await task.retry();
    expect(task.state, StemTaskState.done);
    expect(task.errorCode, isNull);
    expect(task.result?.vocalNodeId, 'v');
  });

  testWidgets(
    'task card shows running, collapse, cancel, retry and view result states',
    (tester) async {
      tester.view.physicalSize = const Size(700, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final hub = StemSeparationTaskHub();
      addTearDown(hub.dispose);
      final task = hub.create(sourceNodeId: 'n1', title: '人声 / 伴奏');
      var calls = 0;
      final pending = Completer<StemSeparationTaskResult>();
      String? viewed;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [stemSeparationTaskHubProvider.overrideWithValue(hub)],
          child: _wrap(
            StemSeparationTaskCards(
              onViewResult: (nodeId) async {
                viewed = nodeId;
              },
            ),
          ),
        ),
      );
      final first = task.start((controller, cancellation) {
        calls++;
        if (calls == 1) return pending.future;
        return Future.value(
          const StemSeparationTaskResult(
            vocalNodeId: 'v-node',
            accompanimentNodeId: 'a-node',
            vocalAssetId: 'v-asset',
            accompanimentAssetId: 'a-asset',
          ),
        );
      });
      await tester.pump();
      expect(find.text('人声 / 伴奏'), findsOneWidget);
      expect(find.text('Extracting vocals and accompaniment from center channel…'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.byTooltip('Collapse'));
      await tester.pump();
      expect(find.text('Extracting vocals and accompaniment from center channel…'), findsNothing);
      await tester.tap(find.byTooltip('Expand'));
      await tester.pump();
      expect(find.text('Extracting vocals and accompaniment from center channel…'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(task.state, StemTaskState.cancelled);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      pending.complete(
        const StemSeparationTaskResult(
          vocalNodeId: 'v-node',
          accompanimentNodeId: 'a-node',
          vocalAssetId: 'v-asset',
          accompanimentAssetId: 'a-asset',
        ),
      );
      await first;
      await tester.pump();
      expect(task.state, StemTaskState.cancelled);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(task.state, StemTaskState.done);
      expect(
        find.text(
          'Vocal and accompaniment nodes created (center extraction, not AI separation)',
        ),
        findsOneWidget,
      );
      expect(find.text('View result'), findsOneWidget);
      await tester.tap(find.text('View result'));
      await tester.pump();
      expect(viewed, 'v-node');
    },
  );
}
