// 职责: 编辑分镜或剧本输出默认值，保留未保存输入并统一提交。
// 关联文件:
//   lib/shared/providers/storyboard.dart
//   lib/shared/services/storyboard/edit_orchestrator.dart
//   lib/shared/form/form.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
import 'dart:convert';

import '../../../shared/hooks/use_ai_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_select.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/models/ai_provider.dart';
import '../../../shared/models/production/continuity.dart';
import '../../../shared/models/production/settings.dart';
import '../../../shared/models/production/view_presets.dart';
import '../../../shared/form/form.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/storyboard.dart';
import '../../../shared/services/storyboard/edit_orchestrator.dart';
import '../../../shared/services/storyboard/service.dart';
import '../../../shared/services/review/storyboard_gates.dart';
import '../../../shared/theme/theme.dart';
import 'support.dart';

enum ShotField<T> implements FieldSchema {
  title<String>(),
  prompt<String>(),
  model<(String, String)>(),
  imagePreset<ImageGenerationPreset>(),
  generateAudio<bool>(),
  audioVoice<String>(),
  audioInstructions<String>(),
  mode<String>(),
  duration<String>(),
  ratio<String>(),
  resolution<String>(),
  shotSize<String>(),
  cameraMove<String>(),
  onScreen<String>(),
  beatFrom<String>(),
  beatTo<String>(),
  crowdNote<String>(),
  continuityVisual<String>(),
  continuityAction<String>(),
  continuityDialogue<String>(),
  clipIn<String>(),
  clipOut<String>();

  const ShotField();
  @override
  List<Validator<dynamic>>? get validators => null;
}

class ShotEditForm extends HookConsumerWidget {
  const ShotEditForm({
    super.key,
    required this.path,
    required this.novelId,
    required this.sceneId,
    this.shot,
    this.production,
  });
  final String path;
  final String novelId;
  final String sceneId;
  final ProductionClipRow? shot;
  final ScreenplayRow? production;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(
      storyboardServiceProvider(path, novelId: novelId),
    );
    final overlay = ref.watch(
      workOverlayServiceProvider((path: path, novelId: novelId)),
    );
    final appDb = ref.watch(appDatabaseProvider);
    final providers = useAiProviders(appDb);
    final saving = useState(false);
    final error = useState<String?>(null);
    final initialContinuity = ContinuityOut.tryParse(shot?.continuityOut);
    final form = useForm<ShotField>(
      initialValues: {
        ShotField.title: shot?.title ?? '',
        ShotField.prompt: shot?.prompt ?? '',
        ShotField.model: (shot?.providerId ?? '', shot?.modelId ?? ''),
        ShotField.mode: shot?.referenceMode ?? 'reference',
        ShotField.duration: shot?.durationMs == null
            ? ''
            : '${shot!.durationMs! / 1000}',
        ShotField.ratio: shot?.ratio ?? production?.ratio ?? '16:9',
        ShotField.resolution:
            shot?.resolution ?? production?.resolution ?? '720p',
        ShotField.shotSize: shot?.shotSize ?? '',
        ShotField.cameraMove: shot?.cameraMove ?? '',
        ShotField.onScreen: _onScreenCountOf(shot?.onScreenCharacters),
        ShotField.beatFrom: shot?.beatFrom?.toString() ?? '',
        ShotField.beatTo: shot?.beatTo?.toString() ?? '',
        ShotField.crowdNote: shot?.crowdNote ?? '',
        ShotField.continuityVisual: initialContinuity?.visual ?? '',
        ShotField.continuityAction: initialContinuity?.action ?? '',
        ShotField.continuityDialogue: initialContinuity?.dialogue ?? '',
        ShotField.clipIn: _secondsText(shot?.clipInMs),
        ShotField.clipOut: _secondsText(shot?.clipOutMs),
      },
      keys: [shot?.id, production?.id, sceneId],
    );
    final image = shot?.kind == 'image';
    final settings = production != null && sceneId.isEmpty;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    Future<bool> save() async {
      if (saving.value || !form.validate()) {
        return false;
      }
      saving.value = true;
      error.value = null;
      try {
        String text(ShotField field) => form.getValue<String>(field) ?? '';
        final values = <String, dynamic>{
          'ratio': text(ShotField.ratio),
          'resolution': text(ShotField.resolution),
        };
        if (settings) {
          await service.saveSettings(values);
        } else {
          final durationText = text(ShotField.duration).trim();
          final duration = double.tryParse(durationText);
          if (durationText.isNotEmpty &&
              (duration == null || !duration.isFinite || duration <= 0)) {
            throw const StoryboardException('invalid_config');
          }
          final model = form.getValue<(String, String)>(ShotField.model)!;
          values.addAll({
            'title': text(ShotField.title),
            'prompt': text(ShotField.prompt),
            if (!image) 'reference_mode': text(ShotField.mode),
            'provider_id': model.$1.isEmpty ? null : model.$1,
            'model_id': model.$2.isEmpty ? null : model.$2,
            if (!image)
              'duration_ms': duration == null
                  ? null
                  : (duration * 1000).round(),
            'shot_size': _emptyToNull(text(ShotField.shotSize)),
            'camera_move': _emptyToNull(text(ShotField.cameraMove)),
            'on_screen_characters':
                _onScreenPayload(text(ShotField.onScreen)),
            'beat_from': int.tryParse(text(ShotField.beatFrom).trim()),
            'beat_to': int.tryParse(text(ShotField.beatTo).trim()),
            'crowd_note': _emptyToNull(text(ShotField.crowdNote)),
            'resolution': text(ShotField.resolution),
            'clip_in_ms': _secondsToMs(text(ShotField.clipIn)),
            'clip_out_ms': _secondsToMs(text(ShotField.clipOut)),
            'continuity_out': _continuityPayload(
              text(ShotField.continuityVisual),
              text(ShotField.continuityAction),
              text(ShotField.continuityDialogue),
            ),
          });
          if (shot == null) {
            await StoryboardEditOrchestrator().create(
              service: service,
              overlay: overlay,
              sceneId: sceneId,
              values: values,
            );
          } else {
            await StoryboardEditOrchestrator().save(
              service: service,
              overlay: overlay,
              shotId: shot!.id,
              values: values,
            );
          }
        }
        return true;
      } catch (e) {
        if (context.mounted) {
          error.value = shotError(context, e);
        }
        return false;
      } finally {
        if (context.mounted) {
          saving.value = false;
        }
      }
    }

    Future<void> close() async {
      if (saving.value) {
        return;
      }
      if (settings || !form.hasChanged) {
        Navigator.of(context).pop();
        return;
      }
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(context.t(LocaleKeys.storyboardUnsaved)),
          content: Text(context.t(LocaleKeys.storyboardUnsavedDetail)),
          actions: [
            RevericButton.text(
              label: context.t(LocaleKeys.storyboardStay),
              onPressed: () => Navigator.pop(ctx, 'stay'),
            ),
            RevericButton.text(
              label: context.t(LocaleKeys.storyboardDiscard),
              onPressed: () => Navigator.pop(ctx, 'discard'),
            ),
            RevericButton.primary(
              label: context.t(LocaleKeys.commonSave),
              onPressed: () => Navigator.pop(ctx, 'save'),
            ),
          ],
        ),
      );
      if (action == 'discard' || (action == 'save' && await save())) {
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      }
    }

    Widget input(ShotField field, String key, {bool multiline = false}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: RevericSpacing.lg),
          child: HookedTextFormField(
            fieldHook: field,
            label: context.t(key),
            multiline: multiline,
            minLines: 5,
            maxLines: 10,
            enabled: !saving.value,
          ),
        );
    Widget select(
      ShotField field,
      String label,
      List<RevericSelectItem<String>> items,
    ) => Padding(
      padding: const EdgeInsets.only(bottom: RevericSpacing.lg),
      child: HookedFormField<ShotField, String>(
        fieldHook: field,
        builder: (value, onChanged, fieldError) => RevericSelect<String>(
          value: value,
          label: context.t(label),
          items: items,
          enabled: !saving.value,
          onChanged: (v) => onChanged?.call(v),
        ),
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          close();
        }
      },
      child: AlertDialog(
        title: Text(
          context.t(
            settings
                ? LocaleKeys.storyboardSettings
                : shot == null
                ? LocaleKeys.commonCreate
                : LocaleKeys.commonEdit,
          ),
        ),
        content: SizedBox(
          width: RevericSizes.dialogWidth * 1.5,
          child: HookedForm(
            form: form,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!settings) ...[
                    input(ShotField.title, LocaleKeys.storyboardTitle),
                    input(
                      ShotField.prompt,
                      LocaleKeys.storyboardPrompt,
                      multiline: true,
                    ),
                    if (providers.hasError)
                      Text(
                        context.t(LocaleKeys.storyboardError),
                        style: typo.ui.copyWith(color: colors.error),
                      ),
                    HookedFormField<ShotField, (String, String)>(
                      fieldHook: ShotField.model,
                      builder: (value, onChanged, fieldError) =>
                          RevericSelect<(String, String)>(
                            value: value,
                            label: context.t(LocaleKeys.storyboardModel),
                            enabled: providers.hasData && !saving.value,
                            items: [
                              RevericSelectItem(
                                value: ('', ''),
                                label: context.t(
                                  LocaleKeys.storyboardUnconfigured,
                                ),
                              ),
                              if (shot?.providerId != null &&
                                  !(providers.data ?? []).any(
                                    (p) =>
                                        p.id == shot!.providerId &&
                                        (image
                                                ? p.availableImageModels
                                                : p.videoModels)
                                            .contains(shot!.modelId),
                                  ))
                                RevericSelectItem(
                                  value: (shot!.providerId!, shot!.modelId!),
                                  label: shot!.modelId!,
                                ),
                              for (final provider in providers.data ?? [])
                                for (final model
                                    in (image
                                        ? provider.availableImageModels
                                        : provider.videoModels))
                                  RevericSelectItem(
                                    value: (provider.id, model),
                                    label: '${provider.name} · $model',
                                  ),
                            ],
                            onChanged: (v) => onChanged?.call(v),
                          ),
                    ),
                    const SizedBox(height: RevericSpacing.lg),
                    if (!image)
                      select(ShotField.mode, LocaleKeys.storyboardMode, [
                        for (final entry in {
                          'reference': LocaleKeys.storyboardReference,
                          'first_last_frame':
                              LocaleKeys.storyboardFirstLastFrame,
                        }.entries)
                          RevericSelectItem(
                            value: entry.key,
                            label: context.t(entry.value),
                          ),
                      ]),
                    if (!image)
                      input(ShotField.duration, LocaleKeys.storyboardDuration),
                    // 分镜标注：景别与运镜必须同时写进提示词，体检才认。
                    if (!image)
                      select(
                        ShotField.shotSize,
                        LocaleKeys.storyboardShotSize,
                        [
                          RevericSelectItem(
                            value: '',
                            label: context.t(LocaleKeys.storyboardNotSet),
                          ),
                          for (final entry in shotSizes.entries)
                            RevericSelectItem(
                              value: entry.key,
                              label: entry.value,
                            ),
                        ],
                      ),
                    if (!image)
                      select(
                        ShotField.cameraMove,
                        LocaleKeys.storyboardCameraMove,
                        [
                          RevericSelectItem(
                            value: '',
                            label: context.t(LocaleKeys.storyboardNotSet),
                          ),
                          for (final entry in cameraMoves.entries)
                            RevericSelectItem(
                              value: entry.key,
                              label: entry.value,
                            ),
                        ],
                      ),
                    if (!image)
                      input(
                        ShotField.onScreen,
                        LocaleKeys.storyboardOnScreen,
                      ),
                    if (!image)
                      input(ShotField.beatFrom, LocaleKeys.storyboardBeatFrom),
                    if (!image)
                      input(ShotField.beatTo, LocaleKeys.storyboardBeatTo),
                    if (!image)
                      input(ShotField.crowdNote, LocaleKeys.storyboardCrowdNote),
                    if (!image) ...[
                      Text(
                        context.t(LocaleKeys.storyboardContinuitySection),
                        style: typo.uiSemibold,
                      ),
                      const SizedBox(height: RevericSpacing.sm),
                      input(
                        ShotField.continuityVisual,
                        LocaleKeys.storyboardContinuityVisual,
                      ),
                      input(
                        ShotField.continuityAction,
                        LocaleKeys.storyboardContinuityAction,
                      ),
                      input(
                        ShotField.continuityDialogue,
                        LocaleKeys.storyboardContinuityDialogue,
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: input(
                              ShotField.clipIn,
                              LocaleKeys.storyboardClipIn,
                            ),
                          ),
                          const SizedBox(width: RevericSpacing.lg),
                          Expanded(
                            child: input(
                              ShotField.clipOut,
                              LocaleKeys.storyboardClipOut,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        context.t(LocaleKeys.storyboardClipRangeHint),
                        style: typo.uiSmall.copyWith(color: colors.textMuted),
                      ),
                      const SizedBox(height: RevericSpacing.lg),
                    ],
                    input(
                      ShotField.resolution,
                      LocaleKeys.storyboardResolution,
                    ),
                  ],
                  if (settings) ...[
                    select(ShotField.ratio, LocaleKeys.storyboardRatio, [
                      for (final value in ProductionSettings.ratios)
                        RevericSelectItem(value: value, label: value),
                    ]),
                    select(
                      ShotField.resolution,
                      LocaleKeys.storyboardResolution,
                      [
                        for (final value in ProductionSettings.resolutions)
                          RevericSelectItem(
                            value: value,
                            label: ProductionSettings.resolutionLabel(value),
                          ),
                      ],
                    ),
                  ] else ...[
                    input(ShotField.ratio, LocaleKeys.storyboardRatio),
                  ],
                  if (error.value != null)
                    Text(
                      error.value!,
                      style: typo.ui.copyWith(color: colors.error),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          RevericButton.text(
            label: context.t(LocaleKeys.commonCancel),
            onPressed: saving.value ? null : close,
          ),
          RevericButton.primary(
            label: context.t(LocaleKeys.commonSave),
            loading: saving.value,
            onPressed: () async {
              if (await save() && context.mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
        ],
      ),
    );
  }
}

/// 空字符串当作没填，库里存 null。
String? _emptyToNull(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// 毫秒转秒文本，去掉多余的 .0。
String _secondsText(int? ms) {
  if (ms == null) return '';
  return '${ms / 1000}'.replaceFirst(RegExp(r'\.0$'), '');
}

/// 秒文本转毫秒；空为 null，非法值直接按片段范围错误拒绝。
int? _secondsToMs(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final seconds = double.tryParse(trimmed);
  if (seconds == null || !seconds.isFinite || seconds < 0) {
    throw const StoryboardException.field('invalid_config', 'clip_range');
  }
  return (seconds * 1000).round();
}

/// 连续性出口为空时清空，否则存 JSON。
Map<String, dynamic>? _continuityPayload(
  String visual,
  String action,
  String dialogue,
) {
  final out = ContinuityOut(visual: visual.trim(), action: action.trim(), dialogue: dialogue.trim());
  return out.isEmpty ? null : out.toJson();
}

/// 同框人数存成 {"count": N}，够体检判同框超限；坏值当没填。
String? _onScreenPayload(String value) {
  final count = int.tryParse(value.trim());
  if (count == null || count <= 0) {
    return null;
  }
  return jsonEncode({'count': count});
}

/// 从库里读回同框人数，兼容裸 id 数组的旧写法。
String _onScreenCountOf(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return '';
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map && decoded['count'] is int) {
      return '${decoded['count']}';
    }
    if (decoded is List) {
      final count = decoded.whereType<String>().where((id) => id.trim().isNotEmpty).length;
      return count == 0 ? '' : '$count';
    }
  } on FormatException {
    return '';
  }
  return '';
}