// 职责: 验证视频复刻/二创草稿构建：能力筛选、参考图分工、分镜时间码带入、时长/画幅裁剪与告警。
// 关联文件: lib/shared/models/production/video_remake.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/production/video_remake.dart';

const _supported = VideoRemakeModelOption(
  providerId: 'doubao',
  modelId: 'seedance-ref',
  supportsReferenceVideo: true,
  durations: {5, 10, 15},
  ratios: {'16:9', '9:16'},
  resolutions: {'720p', '1080p'},
  maxReferenceImages: 2,
);

void main() {
  test('only models supporting reference video remain selectable', () {
    final models = videoRemakeModels(const [
      VideoRemakeModelOption(
        providerId: 'a',
        modelId: 'text-only',
        supportsReferenceVideo: false,
      ),
      _supported,
    ]);
    expect(models.map((m) => m.modelId), ['seedance-ref']);
  });

  test('missing or unsupported model returns blocked draft with reason', () {
    final none = buildVideoRemakeDraft(
      preset: VideoRemakePreset.remake,
      sourceVideoAssetId: 'video-1',
      references: const [],
    );
    expect(none.canSubmit, isFalse);
    expect(none.warnings, contains('no_reference_video_model'));
    final unsupported = buildVideoRemakeDraft(
      preset: VideoRemakePreset.remake,
      sourceVideoAssetId: 'video-1',
      references: const [],
      model: const VideoRemakeModelOption(
        providerId: 'a',
        modelId: 'b',
        supportsReferenceVideo: false,
      ),
    );
    expect(unsupported.canSubmit, isFalse);
    expect(unsupported.warnings, contains('reference_video_unsupported'));
  });

  test('assigns references to roles and includes storyboard cues', () {
    final draft = buildVideoRemakeDraft(
      preset: VideoRemakePreset.remake,
      sourceVideoAssetId: 'video-1',
      references: const [
        VideoRemakeReference(assetId: 'char', name: '主角设定图'),
        VideoRemakeReference(assetId: 'scene', name: '场景-雨夜街口'),
        VideoRemakeReference(assetId: 'style', name: '画风参考'),
        VideoRemakeReference(assetId: 'prop', name: '道具-雨伞'),
        VideoRemakeReference(assetId: 'extra', name: '未知素材'),
      ],
      cues: const [
        VideoRemakeCue(
          startMs: 0,
          endMs: 4200,
          shotSize: '近景',
          cameraMove: '推镜',
          description: '主角回头',
        ),
        VideoRemakeCue(startMs: 4200, endMs: 10000, shotSize: '全景'),
      ],
      model: const VideoRemakeModelOption(
        providerId: 'doubao',
        modelId: 'seedance-ref',
        supportsReferenceVideo: true,
        durations: {5, 10, 15},
        ratios: {'16:9', '9:16'},
        resolutions: {'720p', '1080p'},
        maxReferenceImages: 5,
      ),
      sourceDurationMs: 12000,
    );
    expect(draft.canSubmit, isTrue);
    expect(draft.assignments[VideoRemakeReferenceRole.character], ['主角设定图']);
    expect(draft.assignments[VideoRemakeReferenceRole.scene], ['场景-雨夜街口']);
    expect(draft.assignments[VideoRemakeReferenceRole.style], ['画风参考']);
    expect(draft.assignments[VideoRemakeReferenceRole.prop], ['道具-雨伞']);
    expect(draft.warnings, contains('unassigned_reference:未知素材'));
    expect(draft.usedReferenceAssetIds, [
      'char',
      'extra',
      'prop',
      'scene',
      'style',
    ]);
    expect(draft.prompt, contains('00:00.0-00:04.2'));
    expect(draft.prompt, contains('景别：近景'));
    expect(draft.prompt, contains('运镜：推镜'));
    expect(draft.prompt, contains('角色：主角设定图'));
    expect(draft.prompt, contains('参考图：未知素材'));
    expect(draft.prompt, isNot(contains('unassigned_reference')));
    expect(draft.prompt, isNot(contains('no_role_assigned_references')));
    expect(draft.prompt, isNot(contains('注意：')));
    expect(draft.durationSeconds, 10);
    expect(draft.ratio, '16:9');
    expect(draft.resolution, '1080p');
  });

  test('generic references stay usable and never leak warning codes into prompt', () {
    final draft = buildVideoRemakeDraft(
      preset: VideoRemakePreset.elementReplace,
      sourceVideoAssetId: 'video-1',
      references: const [
        VideoRemakeReference(assetId: 'a1', name: '参考素材一'),
        VideoRemakeReference(assetId: 'a2', name: '参考素材二'),
      ],
      model: _supported,
      sourceDurationMs: 5000,
    );
    expect(draft.canSubmit, isTrue);
    expect(draft.assignments, isEmpty);
    expect(draft.warnings, contains('no_role_assigned_references'));
    expect(
      draft.warnings,
      containsAll(['unassigned_reference:参考素材一', 'unassigned_reference:参考素材二']),
    );
    expect(draft.usedReferenceAssetIds, ['a1', 'a2']);
    expect(draft.prompt, contains('替换以下元素'));
    expect(draft.prompt, contains('参考图：参考素材一、参考素材二'));
    expect(draft.prompt, isNot(contains('no_role_assigned_references')));
    expect(draft.prompt, isNot(contains('unassigned_reference')));
    expect(draft.prompt, isNot(contains('注意：')));
  });

  test('explicit reference role overrides name inference', () {
    final draft = buildVideoRemakeDraft(
      preset: VideoRemakePreset.remake,
      sourceVideoAssetId: 'video-1',
      references: const [
        VideoRemakeReference(
          assetId: 'x',
          name: '主角设定图',
          role: VideoRemakeReferenceRole.scene,
        ),
      ],
      model: _supported,
    );
    expect(draft.assignments[VideoRemakeReferenceRole.scene], ['主角设定图']);
    expect(
      draft.assignments.containsKey(VideoRemakeReferenceRole.character),
      isFalse,
    );
    expect(draft.warnings, isNot(contains('no_role_assigned_references')));
  });

  test('element replace and style transfer use different prompt templates', () {
    final replace = buildVideoRemakeDraft(
      preset: VideoRemakePreset.elementReplace,
      sourceVideoAssetId: 'video-1',
      references: const [
        VideoRemakeReference(assetId: 'c', name: '角色-侦探'),
      ],
      model: _supported,
      sourceDurationMs: 4200,
    );
    expect(replace.prompt, contains('替换以下元素'));
    expect(replace.durationSeconds, 5);
    final style = buildVideoRemakeDraft(
      preset: VideoRemakePreset.styleTransfer,
      sourceVideoAssetId: 'video-1',
      references: const [
        VideoRemakeReference(assetId: 's', name: '画风-水墨'),
      ],
      model: _supported,
      sourceDurationMs: 30000,
    );
    expect(style.prompt, contains('画风与质感参考'));
    expect(style.durationSeconds, 15);
    expect(style.warnings, isNot(contains('no_role_assigned_references')));
  });

  test('respects max reference images and prefers allowed ratio/resolution', () {
    final draft = buildVideoRemakeDraft(
      preset: VideoRemakePreset.remake,
      sourceVideoAssetId: 'video-1',
      references: const [
        VideoRemakeReference(assetId: 'c1', name: '角色一'),
        VideoRemakeReference(assetId: 'c2', name: '角色二'),
        VideoRemakeReference(assetId: 'c3', name: '角色三'),
      ],
      model: _supported,
      preferredRatio: '1:1',
      preferredResolution: '1080p',
    );
    expect(draft.usedReferenceAssetIds, ['c1', 'c2']);
    expect(draft.warnings, contains('reference_image_limit:角色三'));
    expect(draft.ratio, '16:9');
    expect(draft.resolution, '1080p');
  });
}
