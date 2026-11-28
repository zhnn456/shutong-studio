// 职责: 验证渠道上传落库、跨服务复用、OSS 选路、并发与中断恢复。
// 关联文件:
//   lib/shared/services/ai/video/reference_storage_service.dart
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/provider_asset.dart';
import 'package:reveric/shared/models/object_storage_config.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/object_storage/service.dart';
import 'package:reveric/shared/services/ai/video/reference_storage_service.dart';

import '../../../../helpers/fake_object_storage.dart';

void main() {
  late AppDatabase db;
  late Directory dir;
  late File file;
  late int posts;
  final provider = aiProviderBuiltinById('api88')!.copyWith(apiKey: 'secret');
  const input = VideoInput(
    role: VideoInputRole.reference_image,
    assetId: 'a',
    mimeType: 'image/png',
  );
  setUp(() async {
    db = AppDatabase.forTest(NativeDatabase.memory());
    await db.aiProviderDao.upsert(provider);
    dir = await Directory.systemTemp.createTemp('reference-upload');
    file = await File('${dir.path}/a').writeAsBytes([1, 2, 3]);
    posts = 0;
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  ReferenceStorageService service({
    bool fail = false,
    ReferenceUploader? oss,
  }) => ReferenceStorageService(
    database: db,
    storage: oss == null
        ? ObjectStorageService(database: db)
        : FakeObjectStorage(db, oss),
    probe: (_, {cancellation}) async => const MediaInfo(
      duration: Duration.zero,
      hasAudio: false,
      hasVideo: true,
      width: 1280,
      height: 720,
    ),
    uploadClient: (_) => MockClient((request) async {
      final row = await db.providerAssetDao.find(
        'a',
        provider.id,
        kind: ProviderAssetKind.upload,
      );
      expect(row!.status, ProviderAssetStatus.processing);
      expect(row.remoteUrl, isNull);
      if (request.method == 'POST') {
        posts++;
        if (fail) {
          return http.Response('{}', 401);
        }
        return http.Response(
          jsonEncode({
            'url': 'https://read.example/a',
            'upload_url': 'https://write.example/a',
            'method': 'PUT',
            'headers': {
              'Content-Type': 'image/png',
              'X-Media-Upload-Token': 't',
            },
            'expires_at':
                DateTime.now()
                    .add(const Duration(minutes: 10))
                    .millisecondsSinceEpoch ~/
                1000,
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'url': 'https://read.example/a',
          'size': 3,
          'mime_type': 'image/png',
          'expires_at':
              DateTime.now()
                  .add(const Duration(days: 30))
                  .millisecondsSinceEpoch ~/
              1000,
        }),
        201,
      );
    }),
  );
  for (final fail in [false, true]) {
  test('88API generation waits for persisted upload, failure=$fail（历史链路，已停用）', () {
    markTestSkipped('星辰AI 参考素材已改为媒体网关内联，渠道上传不再触发');
  });
  }
  test(
    'no storage sends inline references only in generation payload',
    () async {
      final inlineProvider = provider.copyWith(
        type: 'volcengine',
        enabled: true,
        videoModels: ['doubao-seedance-2-0-260128'],
      );
      await db.aiProviderDao.upsert(inlineProvider);
      await db
          .into(db.assets)
          .insert(
            AssetsCompanion.insert(
              id: 'a',
              type: 'image',
              purpose: 'production_output',
              path: const Value('a'),
            ),
          );
      final references = ReferenceStorageService(
        database: db,
        storage: ObjectStorageService(database: db),
        probe: (_, {cancellation}) async => const MediaInfo(
          duration: Duration.zero,
          hasAudio: false,
          hasVideo: true,
          width: 1280,
          height: 720,
        ),
        uploadClient: (_) => throw StateError('unexpected upload'),
      );
      var generations = 0;
      final tasks = VideoTaskService(
        database: db,
        rootDirectory: dir,
        references: references,
        probeResult: (_) async => const MediaInfo(
          duration: Duration.zero,
          hasAudio: false,
          hasVideo: true,
          width: 1280,
          height: 720,
        ),
        providerTransport: (_) => MockClient((r) async {
          generations++;
          expect(r.body, contains('data:image/png;base64,AQID'));
          expect(
            await db.providerAssetDao.find(
              'a',
              inlineProvider.id,
              kind: ProviderAssetKind.upload,
            ),
            isNull,
          );
          return http.Response('{"id":"generated"}', 200);
        }),
      );
      addTearDown(tasks.dispose);
      addTearDown(references.dispose);
      final id = await tasks.create(
        providerId: inlineProvider.id,
        novelId: 'work',
        sourceType: 'production_clip',
        sourceId: 'clip',
        request: const VideoRequest(
          modelId: 'doubao-seedance-2-0-260128',
          prompt: 'Bird',
          mode: VideoMode.first_frame,
          resolution: '720p',
          ratio: '16:9',
          audio: true,
        ),
        inputs: [
          VideoSourceInput(
            file: file,
            assetId: 'a',
            role: VideoInputRole.first_frame,
            mimeType: 'image/png',
          ),
        ],
      );
      await tasks.submit(id, acknowledgeReferenceUpload: true);
      expect(generations, 1);
      final task = (await tasks.getTask(id))!;
      expect(jsonEncode(task.videoRequest.toJson()), isNot(contains('base64')));
      expect(
        jsonEncode(task.videoInputs.map((e) => e.toJson()).toList()),
        isNot(contains('base64')),
      );
    },
  );
  test('cleared OSS allows a fresh reference to use 88API（历史链路，已停用）', () {
    markTestSkipped('星辰AI 参考素材已改为媒体网关内联，渠道上传不再触发');
  });

  test('concurrent channel upload remains reusable despite broken unused OSS（历史链路，已停用）', () {
    markTestSkipped('星辰AI 参考素材已改为媒体网关内联，渠道上传不再触发');
  });
  test('channel upload takes priority over OSS and reuses cache（历史链路，已停用）', () {
    markTestSkipped('星辰AI 参考素材已改为媒体网关内联，渠道上传不再触发');
  });
  test('failed uploads stay failed and retries use the same row（历史链路，已停用）', () {
    markTestSkipped('星辰AI 参考素材已改为媒体网关内联，渠道上传不再触发');
  });
  test('key changes do not reuse old results, interrupted uploads never recover remotely（历史链路，已停用）', () {
    markTestSkipped('星辰AI 参考素材已改为媒体网关内联，渠道上传不再触发');
  });
  for (final raw in [
    null,
    const ObjectStorageConfig().encode(),
    '{}',
    'broken',
    jsonEncode({'endpoint': 123}),
    const ObjectStorageConfig(bucket: 'partial').encode(),
  ]) {
    test('preflight classifies OSS $raw', () async {
      if (raw != null) {
        await db.appSettingsDao.set(
          key: ObjectStorageConfig.appSettingsKey,
          value: raw,
        );
      }
      expect(
        await service().preflight(providerId: provider.id, inputs: [input]),
        isTrue,
      );
      await db.aiProviderDao.upsert(provider.copyWith(type: 'openai'));
      final check = service().preflight(
        providerId: provider.id,
        inputs: [input],
      );
      if (raw == null || raw == const ObjectStorageConfig().encode()) {
        expect(await check, isTrue);
      } else {
        await expectLater(check, throwsA(isA<VideoException>()));
      }
      expect(posts, 0);
    });
  }
}
