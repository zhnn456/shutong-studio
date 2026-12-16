// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'production_prompt_assistant.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(promptAssistantService)
final promptAssistantServiceProvider = PromptAssistantServiceProvider._();

final class PromptAssistantServiceProvider
    extends
        $FunctionalProvider<
          PromptAssistantService,
          PromptAssistantService,
          PromptAssistantService
        >
    with $Provider<PromptAssistantService> {
  PromptAssistantServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'promptAssistantServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$promptAssistantServiceHash();

  @$internal
  @override
  $ProviderElement<PromptAssistantService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  PromptAssistantService create(Ref ref) {
    return promptAssistantService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PromptAssistantService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PromptAssistantService>(value),
    );
  }
}

String _$promptAssistantServiceHash() =>
    r'a3bb96cd8fd52cc4b982722aa60f4d8be81b8a6b';
