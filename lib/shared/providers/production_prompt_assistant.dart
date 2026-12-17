// 职责: 提示词助手服务的 Riverpod provider — 按当前配置的对话模型打开一次性 ProviderClient。
// 关联文件:
//   lib/shared/services/ai/prompt_assistant_service.dart
//   lib/shared/services/ai/provider_initializer.dart
//   lib/shared/services/ai/ai_http_client_lease.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/providers/ai_providers.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/ai-calling.md

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../agent/client/trace_headers_http_client.dart'
    show buildTraceSessionHeaders;
import '../logger/app_logger.dart';
import '../models/ai_provider.dart';
import '../services/ai/ai_http_client_lease.dart';
import '../services/ai/prompt_assistant_service.dart';
import '../services/ai/provider_initializer.dart';
import 'ai_providers.dart';
import 'settings_providers.dart';

part 'production_prompt_assistant.g.dart';

final _log = AppLogger.forModule('PromptAssistant');

AiHttpClientLeaseHolder _leaseHolder(Ref ref) {
  final holder = AiHttpClientLeaseHolder(
    ref.read(aiHttpClientRegistryProvider),
  );
  ref.onDispose(holder.dispose);
  return holder;
}

/// 打开一次性模型连接：提示词助手、艺术评审等共用同一套 BYOK 配置解析。
final promptAssistantClientOpenerProvider =
    Provider<PromptAssistantClientOpener>((ref) {
      final leaseHolder = _leaseHolder(ref);
      return ({required bool vision}) async {
        final settings = ref.read(appSettingsNotifierProvider).asData?.value;
        if (settings == null) {
          return const PromptAssistantOpenResult.unavailable('not_configured');
        }
        final allOptions = settings.aiSettings.availableModelOptionsForKind(
          AiModelKind.chat,
        );
        if (allOptions.isEmpty) {
          return const PromptAssistantOpenResult.unavailable('not_configured');
        }
        final options = vision
            ? allOptions
                  .where((option) => option.supportsImageInput)
                  .toList(growable: false)
            : allOptions;
        if (options.isEmpty) {
          return const PromptAssistantOpenResult.unavailable(
            'no_vision_model',
          );
        }
        final defaultId = settings.aiSettings.defaultOptionIdForKind(
          AiModelKind.chat,
        );
        final option = options.firstWhere(
          (item) => item.id == defaultId,
          orElse: () => options.first,
        );
        final config = settings.aiSettings.findConfigById(option.providerId);
        if (config == null || !config.isValid) {
          return const PromptAssistantOpenResult.unavailable('not_configured');
        }
        final initializer = AiProviderInitializer(
          config: config,
          chatModel: option.model,
          httpClient: leaseHolder.clientFor(config),
          traceHeadersProvider: () =>
              buildTraceSessionHeaders(sessionMode: 'prompt_assistant'),
        );
        try {
          final client = await initializer.initialize();
          return PromptAssistantOpenResult.ready(
            PromptAssistantConnection(
              client: client,
              providerId: config.id,
              modelId: option.model,
              close: () async {
                client.cancel();
                initializer.dispose();
              },
            ),
          );
        } catch (error) {
          initializer.dispose();
          _log.error('failed to initialize prompt assistant client: $error');
          return const PromptAssistantOpenResult.unavailable('not_configured');
        }
      };
    });

@riverpod
PromptAssistantService promptAssistantService(Ref ref) {
  return PromptAssistantService(
    openClient: ref.watch(promptAssistantClientOpenerProvider),
  );
}
