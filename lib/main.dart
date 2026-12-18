// 职责: 应用入口 — 初始化基础设施，显示启动状态与设置加载失败重试，初始化结束后挂载桌面/移动端业务界面。
// 关联文件:
//   lib/desktop/pages/home.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/services/app_initialization.dart
//   lib/shared/widgets/app_startup_gate.dart
//   lib/shared/services/single_instance_service.dart
//   lib/shared/services/system_tray_service.dart
//   lib/shared/services/crash_reporting/crash_sentinel.dart
//   lib/shared/services/crash_reporting/native_crash_reporting.dart
//   lib/shared/logger/log_manager.dart
//   lib/shared/logger/app_logger.dart
//   lib/shared/logger/flutter_error_logger.dart
//   lib/shared/logger/startup_failure_reporter.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
import 'shared/providers/plugin_providers.dart';
import 'shared/providers/mcp_providers.dart';
import 'dart:async';
import 'settings_navigation_host.dart';
import 'shared/providers/depth.dart';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop/pages/home.dart';
import 'desktop/widgets/desktop_window_frame.dart';
import 'shared/widgets/app_startup_gate.dart';
import 'shared/widgets/file_workspace_startup_gate.dart';
import 'desktop/widgets/activation_failure_app.dart';
import 'shared/components/reveric_button.dart';
import 'shared/components/reveric_placeholder.dart';
import 'shared/localization/locale_keys.dart';
import 'desktop/widgets/settings/settings_dialog.dart';
import 'desktop/pages/onboarding.dart';
import 'desktop/widgets/whats_new/whats_new_host.dart';
import 'mobile/app.dart';
import 'mobile/pages/settings_page.dart';
import 'shared/widgets/update/reminder.dart';
import 'mobile/pages/onboarding_page.dart';
import 'shared/database/app_database.dart' hide AppSettings;
import 'shared/localization/i18n_form_messages.dart';
import 'shared/localization/merging_asset_loader.dart';
import 'shared/providers/tool_operations.dart';
import 'shared/providers/video_tasks.dart';
import 'shared/providers/production_images.dart';
import 'shared/providers/production_audio.dart';
import 'shared/providers/agent_skill_catalog_providers.dart';
import 'shared/providers/official_skill_sync_providers.dart';
import 'shared/providers/anonymous_reporting_providers.dart';
import 'shared/providers/purefox_media_providers.dart';
import 'shared/providers/remote_bridge_providers.dart';
import 'shared/providers/settings_providers.dart';
import 'shared/services/ai/prompt_template.dart';
import 'shared/services/ai/model_capability_sync.dart';
import 'shared/services/app_initialization.dart';
import 'shared/services/agent_rule_pack_service.dart';
import 'shared/services/crash_reporting/crash_sentinel.dart';
import 'shared/services/device_id_service.dart';
import 'shared/services/license_service.dart';
import 'shared/services/lifecycle_visibility_guard.dart';
import 'shared/services/window_lifecycle_channel.dart';
import 'shared/services/crash_reporting/native_crash_reporting.dart';
import 'shared/logger/log_manager.dart';
import 'shared/logger/flutter_error_logger.dart';
import 'shared/diagnostics/widget_tree_dump.dart';
import 'shared/logger/startup_failure_reporter.dart';
import 'shared/services/single_instance_service.dart';
import 'shared/services/system_notification_service.dart';
import 'shared/providers/ai_mode_processing.dart';
import 'shared/services/system_tray_service.dart';
import 'shared/services/window_state_service.dart';
import 'shared/theme/theme.dart';
import 'shared/utils/storage_paths.dart';
import 'shared/logger/app_logger.dart';
import 'third/form/flutter_hook_form.dart';

part 'main.g.dart';

final _lifecycleLog = AppLogger.forModule('Lifecycle');

final _log = AppLogger.forModule('Startup');

bool get _isMobilePlatform => Platform.isAndroid || Platform.isIOS;

bool get _isDesktopPlatform =>
    Platform.isMacOS || Platform.isWindows || Platform.isLinux;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 首先初始化日志服务，确保能捕获所有启动日志
  await LogManager.instance.initialize();
  installFlutterErrorLogger(
    reportErrorOverride: (error, stackTrace) {
      return StartupFailureReporter().report(
        phase: 'flutter_framework',
        error: error,
        stackTrace: stackTrace,
      );
    },
  );
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    _log.error(
      'Uncaught asynchronous error',
      error: error,
      stackTrace: stackTrace,
    );
    unawaited(
      StartupFailureReporter().report(
        phase: 'uncaught_async',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    return true;
  };

  try {
    await _startApplication();
  } catch (error, stackTrace) {
    _log.error(
      'Application startup failed',
      error: error,
      stackTrace: stackTrace,
    );
    try {
      await StartupFailureReporter().report(
        phase: 'application_startup',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      // 启动阶段已拿到单实例锁但尚未进入托盘退出流程时，也必须清理
      // activation server 与 sidecar 文件，避免下一次启动误读旧端口。
      await SingleInstanceService.unlock();
    }
    rethrow;
  }
}

Future<void> _startApplication() async {
  // 启动里程碑用 checkpoint（立即落盘）：启动期原生崩溃会丢缓冲日志，
  // 崩溃后据此判断死在哪个初始化阶段。
  _log.checkpoint('MAIN START');
  WidgetsFlutterBinding.ensureInitialized();
  _log.checkpoint('WidgetsFlutterBinding initialized');

  if (Platform.isMacOS) {
    _initMacOSAboutMenuHandler();
  }

  if (kDebugMode || _isMobilePlatform) {
    _log.debug('Debug mode or mobile platform: single instance lock skipped.');
  } else {
    if (!SingleInstanceService.tryLock()) {
      _log.info(
        'Another instance is already running. Activating it and exiting.',
      );
      // 关窗到托盘后用户只能通过应用图标再入：通知已运行实例唤起窗口再退出，
      // 否则第二实例静默退出，用户看到的就是"点了没反应"。
      final activation = await SingleInstanceService.notifyRunningInstance();
      switch (activation) {
        case InstanceActivationResult.activated:
        case InstanceActivationResult.starting:
          // 第一实例冷启动时会自行显示窗口，第二实例不弹错误也不初始化业务状态。
          exit(0);
        case InstanceActivationResult.failed:
          // 唤起失败不代表锁被活实例持有：强杀后的残留锁若未及时释放，
          // 这里会永远唤起不到任何窗口。先重试抢锁，抢到即判定残留，
          // 接管后直接正常启动，不再进入 600x360 的僵尸失败窗口。
          if (!await SingleInstanceService.retryLockAfterActivationFailure()) {
            // 仍抢不到才确认存在活实例但无法确认唤起成功；
            // 只显示独立故障窗口，不挂载 ProviderScope、不打开数据库，也不释放旧实例的锁。
            await showActivationFailureApp();
            return;
          }
          _log.info(
            'Activation failed but the instance lock was stale; took over.',
          );
      }
    }
    await SingleInstanceService.startActivationServer();
  }

  // 崩溃哨兵与原生崩溃转储上报。必须放在单实例锁之后：
  // 第二实例会直接 exit(0)，不能误报崩溃，也不能误删运行中实例的 marker。
  await _initializeCrashReporting();
  _log.checkpoint('crash reporting initialized');

  // 缓存 Application Support 根目录，供 widget build() 同步解析存储路径使用。
  await RevericPaths.initialize();
  _log.checkpoint('RevericPaths initialized');

  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  _log.checkpoint('Drift configured');

  await EasyLocalization.ensureInitialized();
  _log.checkpoint('EasyLocalization initialized');

  // bundled AgentSkill 不再在启动时加载为可执行技能。运行时只读取当前小说的
  // NovelAgentSkill 快照;bundled 资产文件与解析器保留,供 Skill Import 预填表单。
  // 详见 docs/solutions/agent-skill-library-and-novel-installations.md。

  await _configureDesktopWindow();
  _log.checkpoint('Window configured');

  if (_isDesktopPlatform) {
    _log.checkpoint('initializing system tray (native)');
    final trayService = SystemTrayService();
    await trayService.init();
    // 第二实例启动时通过该回调唤起主窗口；此刻窗口已就绪。
    SingleInstanceService.onActivate = trayService.showMainWindow;
    _log.checkpoint('System tray initialized');
  }

  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSizeBytes = 32 << 20;
  _log.info('ImageCache configured');

  _log.checkpoint('Running app...');
  if (const String.fromEnvironment('REVERIC_TREE_DUMP') == '1') {
    // 临时诊断开关：只在带 --dart-define=REVERIC_TREE_DUMP=1 构建时生效。
    startWidgetTreeDump();
  }
  runApp(    EasyLocalization(
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      path: 'assets/translations',
      assetLoader: const MergingAssetLoader(),
      fallbackLocale: const Locale('zh', 'CN'),
      startLocale: const Locale('zh', 'CN'),
      child: Builder(
        builder: (context) {
          final localization = EasyLocalization.of(context)!;
          return FileWorkspaceStartupGate(
            loading: const _StartupLoadingApp(),
            child: AppStartupGate(
              initialize: () async {
                // 初始化任务需要当前语言的名称；启动占位尚未挂载本地化 delegate。
                await localization.delegate.load(localization.locale);
                await _initializeAppData();
              },
              loading: const _StartupLoadingApp(),
              child: ProviderScope(
                overrides: [
                  if (_isDesktopPlatform)
                    mediaOperationsSupportedProvider.overrideWithValue(true),
                ],
                observers: [if (kDebugMode) _AsyncProviderTransitionObserver()],
                child: const _EagerInitialization(child: MyApp()),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// 执行一次性种子与迁移任务，并在挂载业务 Provider 前释放数据库。
///
/// `AppStartupGate` 记录失败后继续启动，不做用户提示。只有成功的任务写完成
/// 标记，失败点及其之后的任务下次启动会重新执行。
Future<void> _initializeAppData() async {
  // 以下两项不影响启动占位的绘制，放在首帧之后执行；都在业务 ProviderScope
  // 挂载之前完成，业务侧看到的初始化顺序不变。
  // 各自兜底，任何一项失败都不能跳过后面的数据库初始化任务。
  await _runStartupStep('Prompt templates', PromptTemplateService.loadAll);
  await _runStartupStep(
    'Notifications',
    () => SystemNotificationService.initialize(),
  );
  // 授权 token 到期时静默联网刷新；断网不影响启动（本地 token 仍有离线宽限）。
  await _runStartupStep(
    'License check-in',
    () async {
      await DeviceIdService().matchesCurrentHardware();
      await LicenseService.refreshIfNeeded();
    },
  );
  // 模型能力目录：先应用缓存，再在后台刷新（内部不 await 网络）。
  await _runStartupStep(
    'Model capabilities',
    ModelCapabilitySync.loadCacheThenRefresh,
  );
  // 规则库热更：每天最多查一次，失败静默；不能挡用户进软件。
  unawaited(checkRulePackUpdateOnStartup());

  _log.checkpoint('App initialization tasks START');
  final database = AppDatabase();
  try {
    await ensureAppInitializationTasks(
      database: database,
      tasks: defaultAppInitializationTasks(),
    );
    _log.checkpoint('App initialization tasks COMPLETE');
  } finally {
    await database.close();
  }
}

Future<void> _runStartupStep(String name, Future<void> Function() step) async {
  try {
    await step();
    _log.checkpoint('$name initialized');
  } catch (error, stackTrace) {
    _log.error(
      '$name initialization failed, continuing startup',
      error: error,
      stackTrace: stackTrace,
    );
  }
}

/// 初始化 Windows 崩溃诊断：保存上次异常终止、写入本次会话 marker，
/// 配置原生崩溃转储（minidump），再后台上报历史 marker 与崩溃摘要。
/// 原生崩溃会绕过所有 Dart 错误处理，这里不试图捕获崩溃本身，
/// 而是保证"下次启动能看到上次死过、死前走到哪一步"。
Future<void> _initializeCrashReporting() async {
  // 目前只有非 Debug Windows 同时具备原生 minidump 与 runner 正常退出兜底；
  // 移动端/其它桌面端无法可靠区分系统终止与崩溃，Debug 还允许多实例，
  // 这些路径均不写会话 marker。
  if (!Platform.isWindows || kDebugMode) {
    return;
  }

  final logDirectory = LogManager.instance.logDirectory;
  if (logDirectory == null) {
    _log.warning('Log directory unavailable; crash reporting disabled.');
    return;
  }
  final sentinel = CrashSentinel(logDirectory: logDirectory);
  final previousSessionPreserved = await sentinel
      .preservePreviousSessionCrash();
  if (!previousSessionPreserved) {
    _log.error(
      'Previous session marker could not be preserved; '
      'crash reporting disabled for this launch to avoid evidence loss.',
    );
    return;
  }
  if (!await sentinel.markSessionStart()) {
    _log.error('Current session marker could not be written.');
    return;
  }

  final crashReporting = NativeCrashReporting();
  final dumpDir = await crashReporting.configure(
    sessionMarkerPath: sentinel.markerPath,
  );
  if (dumpDir != null && !await sentinel.markNativeHandlerConfigured()) {
    _log.warning(
      'Native crash handler is configured, but marker status update failed.',
    );
  }

  // 历史 marker 可能积压上百条，每条网络超时上限为 3 秒；必须在 active
  // marker 与原生 handler 初始化完成后后台串行补报，不能阻塞 runApp。
  unawaited(_reportPendingSessionCrashes(sentinel));
  if (dumpDir != null) {
    unawaited(crashReporting.reportPendingCrashes(dumpDir));
  }
}

Future<void> _reportPendingSessionCrashes(CrashSentinel sentinel) async {
  final allDelivered = await sentinel.reportPendingSessionCrashes();
  if (!allDelivered) {
    _log.warning(
      'Some previous session crash reports were not delivered; '
      'pending markers were retained for the next launch.',
    );
  }
}

/// 调试诊断:记录所有 Future/Stream provider 的值转换(名称 + 方向)。
///
/// 「Tried to modify a provider while the widget tree was building」的栈被
/// 日志截断在 5 帧,看不出是哪个 provider 在 build 期间转换;下次复现时按
/// 时间戳对照这里的记录即可定位。仅 debug 生效,定位完成后应移除。
final class _AsyncProviderTransitionObserver extends ProviderObserver {
  static final _observerLog = AppLogger.forModule('ProviderTransition');

  @override
  void didUpdateProvider(
    ProviderObserverContext context,
    Object? previousValue,
    Object? newValue,
  ) {
    final value = newValue;
    if (value is! AsyncValue) {
      return;
    }
    final kind = switch (value) {
      AsyncData() => 'data',
      AsyncError() => 'error',
      _ => 'loading',
    };
    _observerLog.info(
      '${context.provider.name ?? context.provider.runtimeType} -> $kind',
    );
  }
}

Future<void> _configureDesktopWindow() async {
  if (!Platform.isMacOS && !Platform.isWindows && !Platform.isLinux) {
    return;
  }

  _log.checkpoint('windowManager.ensureInitialized (native)');
  await windowManager.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  final windowService = WindowStateService(prefs);
  final savedState = await windowService.loadWindowState();

  final windowOptions = WindowOptions(
    size: savedState.isMaximized || savedState.isFullScreen
        ? const Size(1280, 720)
        : Size(savedState.width, savedState.height),
    center: savedState.x == 0 && savedState.y == 0,
    titleBarStyle: TitleBarStyle.hidden,
  );

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowService.applyWindowState(savedState);
    _log.checkpoint('showing main window (native)');
    await windowManager.show();
    await windowManager.focus();

    windowService.startListening();
  });
  _log.checkpoint('main window shown');

  // 只有 macOS 需要 —— 病根是 macOS 引擎的 `_visible` 从不回读 NSApp 实况
  // （见 LifecycleVisibilityGuard 文档）。其他桌面平台的 hidden 都是真的，
  // 强改 resumed 反而会在真遮挡时空转出帧，且它们也没有实现该 channel。
  if (Platform.isMacOS) {
    LifecycleVisibilityGuard(channel: WindowLifecycleChannel()).install();
  }
}

void _initMacOSAboutMenuHandler() {
  const channel = MethodChannel('reveric/menu');
  channel.setMethodCallHandler((call) async {
    if (call.method != 'about') return;
    final context = SystemTrayService().navigatorKey.currentState?.context;
    if (context == null) return;
    showSettingsSectionDialog(context, 'about');
  });
}

@riverpod
Future<bool> onboardingCompleted(Ref ref) async {
  _log.info('onboardingCompletedProvider START');
  final database = AppDatabase();
  ref.onDispose(database.close);
  _log.info('onboardingCompletedProvider: database created');
  final result = await hasCompletedOnboarding(database);
  _log.info('onboardingCompletedProvider: completed result=$result');
  return result;
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _log.info('MyApp build START');
    final themeMode = ref.watch(currentThemeModeProvider);
    final settingsAsync = ref.watch(appSettingsNotifierProvider);
    final onboardingAsync = ref.watch(onboardingCompletedProvider);
    final uiTextScale = settingsAsync.value?.uiTextScale ?? 1.0;

    // Keep cleanup scheduler alive for the app lifetime.
    ref.watch(storageCleanupSchedulerProvider);
    // Keep automatic backups scheduled for the app lifetime.
    ref.watch(autoBackupSchedulerProvider);

    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      ref.watch(videoTaskServiceProvider);
      ref.watch(providerAssetServiceProvider);
      ref.watch(imageTaskRecoveryProvider);
      ref.watch(audioTaskRecoveryProvider);
      if (Platform.isMacOS || Platform.isWindows) {
        ref.watch(depthTaskProvider);
      }
    }

    _log.info(
      'MyApp providers loaded '
      'settingsState=${settingsAsync.runtimeType} '
      'onboardingState=${onboardingAsync.runtimeType}',
    );

    return _buildSettingsFlow(
      context: context,
      ref: ref,
      themeMode: themeMode,
      settingsAsync: settingsAsync,
      onboardingAsync: onboardingAsync,
      uiTextScale: uiTextScale,
    );
  }

  Widget _buildSettingsFlow({
    required BuildContext context,
    required WidgetRef ref,
    required AppThemeMode themeMode,
    required AsyncValue<AppSettings> settingsAsync,
    required AsyncValue<bool> onboardingAsync,
    required double uiTextScale,
  }) {
    return settingsAsync.when(
      loading: () {
        _log.info('MyApp: settings loading');
        return _buildApp(
          context: context,
          themeMode: themeMode,
          themeData: RevericThemeData.classic,
          darkThemeData: RevericThemeData.classicDark,
          home: const _LoadingScreen(),
          uiTextScale: uiTextScale,
        );
      },
      error: (error, stack) {
        _log.error('MyApp: settings error', error: error, stackTrace: stack);
        final failure = Center(
          child: RevericPlaceholder.error(
            title: tr(LocaleKeys.commonLoadFailed),
            action: RevericButton.primary(
              label: tr(LocaleKeys.commonRetry),
              onPressed: () => ref.invalidate(appSettingsNotifierProvider),
            ),
          ),
        );
        return _buildApp(
          context: context,
          themeMode: themeMode,
          themeData: RevericThemeData.classic,
          darkThemeData: RevericThemeData.classicDark,
          home: Scaffold(
            body: _isDesktopPlatform
                ? DesktopWindowFrame(child: failure)
                : failure,
          ),
          uiTextScale: uiTextScale,
        );
      },
      data: (settings) {
        _log.info('MyApp: settings loaded');
        final lightTheme = settings.themeDataForBrightness(Brightness.light);
        final darkTheme = settings.themeDataForBrightness(Brightness.dark);

        final Widget home;
        if (_isMobilePlatform) {
          // 移动端：走移动端 onboarding（仅填写用户名，无视频），完成后进入移动壳。
          home = onboardingAsync.when(
            loading: () {
              _log.info('MyApp: onboarding loading (mobile)');
              return const _LoadingScreen();
            },
            error: (error, stack) {
              _log.error(
                'MyApp: onboarding error (mobile)',
                error: error,
                stackTrace: stack,
              );
              return const MobileApp();
            },
            data: (completed) {
              _log.info(
                'MyApp: onboarding loaded completed=$completed (mobile)',
              );
              return completed
                  ? const MobileApp()
                  : const MobileOnboardingPage();
            },
          );
        } else {
          home = onboardingAsync.when(
            loading: () {
              _log.info('MyApp: onboarding loading');
              return const _LoadingScreen();
            },
            error: (error, stack) {
              _log.error(
                'MyApp: onboarding error',
                error: error,
                stackTrace: stack,
              );
              return const NovelHomePage();
            },
            data: (completed) {
              _log.info('MyApp: onboarding loaded completed=$completed');
              return completed
                  ? const WhatsNewHost(child: NovelHomePage())
                  : const OnboardingPage();
            },
          );
        }

        return _buildApp(
          context: context,
          themeMode: themeMode,
          themeData: lightTheme,
          darkThemeData: darkTheme,
          home: home,
          uiTextScale: uiTextScale,
        );
      },
    );
  }

  Widget _buildApp({
    required BuildContext context,
    required AppThemeMode themeMode,
    required RevericThemeData themeData,
    required RevericThemeData darkThemeData,
    required Widget home,
    required double uiTextScale,
  }) {
    final flutterThemeMode = switch (themeMode) {
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark => ThemeMode.dark,
      AppThemeMode.system => ThemeMode.system,
    };
    final effectiveThemeData = _isMobilePlatform
        ? themeData.copyWith(typography: RevericTypography.mobile)
        : themeData;
    final effectiveDarkThemeData = _isMobilePlatform
        ? darkThemeData.copyWith(typography: RevericTypography.mobile)
        : darkThemeData;

    return MaterialApp(
      title: tr(LocaleKeys.appTitle),
      debugShowCheckedModeBanner: false,
      navigatorKey: SystemTrayService().navigatorKey,
      theme: effectiveThemeData.toThemeData(),
      darkTheme: effectiveDarkThemeData.toThemeData(),
      themeMode: flutterThemeMode,
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      localizationsDelegates: context.localizationDelegates,
      builder: (context, child) {
        final brightness = Theme.of(context).brightness;
        final activeData = brightness == Brightness.dark
            ? effectiveDarkThemeData
            : effectiveThemeData;
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(textScaler: TextScaler.linear(uiTextScale)),
          child: RevericTheme(
            data: activeData,
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: activeData.systemUiOverlayStyle,
              child: HookFormScope(
                messages: const I18nFormErrorMessages(),
                child: Actions(
                  actions: <Type, Action<Intent>>{
                    DismissIntent: CallbackAction<DismissIntent>(
                      onInvoke: (_) => null,
                    ),
                  },
                  child: Stack(
                    children: [
                      ?child,
                      const AppLifecycleWatcher(),
                      SettingsNavigationHost(
                        navigatorKey: SystemTrayService().navigatorKey,
                        mobile: _isMobilePlatform,
                      ),
                      if (home is MobileApp || home is NovelHomePage)
                        UpdateReminder(
                          mobile: _isMobilePlatform,
                          onViewUpdate: () {
                            final navigatorContext = SystemTrayService()
                                .navigatorKey
                                .currentState!
                                .context;
                            if (_isMobilePlatform) {
                              showMobileAboutPage(navigatorContext);
                            } else {
                              showSettingsSectionDialog(
                                navigatorContext,
                                'about',
                              );
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
      home: home,
    );
  }
}

class _EagerInitialization extends ConsumerWidget {
  const _EagerInitialization({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 同步本地官方目录：安装新增技能，升级已有官方安装，保留用户删除选择。
    ref.watch(officialAgentSkillsProvider(agentSkillCatalogFilter()));
    ref.watch(officialSkillSyncProvider);
    // PureFox Media 的型号能力只存在内存目录，冷启动后按已保存配置重新登记；
    // 失败由 provider 内部记录，不阻塞启动。
    ref.watch(purefoxMediaModelsProvider);
    // 预热远程桥接：coordinator 会级联实例化 bridge/forwarder 并触发
    // remoteBridgeAutoRestoreProvider（免扫码恢复 + 重挂 run 订阅 + 孤儿 run 对账 +
    // 仅桌面端：headless run 宿主与 bridge 都只存在于桌面端。
    if (_isDesktopPlatform) {
      ref.watch(assistantCoordinatorProvider);
    }
    return child;
  }
}

class AppLifecycleWatcher extends ConsumerStatefulWidget {
  const AppLifecycleWatcher({super.key});

  @override
  ConsumerState<AppLifecycleWatcher> createState() =>
      _AppLifecycleWatcherState();
}

class _AppLifecycleWatcherState extends ConsumerState<AppLifecycleWatcher>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      ref.read(mcpSettingsServiceProvider).initialized.catchError((
        Object error,
        StackTrace stack,
      ) {
        _lifecycleLog.error(
          'component=MCP Configuration initialization failed',
          error: error,
          stackTrace: stack,
        );
      }),
    );
    unawaited(
      ref.read(pluginHostServiceProvider).start().catchError((
        Object error,
        StackTrace stack,
      ) {
        _lifecycleLog.error(
          'component=Plugin Initialization failed',
          error: error,
          stackTrace: stack,
        );
      }),
    );
    // 异步投递待发送的匿名诊断事件，不阻塞 UI。
    _flushPendingReports();
  }

  void _flushPendingReports() {
    // 等用户同意状态加载完成后再按上报条件投递；
    // 不阻塞 UI —— 仅异步 then，失败静默。
    ref.read(anonymousReportingConsentProvider.future).then((_) {
      if (!mounted) return;
      unawaited(ref.read(anonymousOutboxServiceProvider).flush());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await ref.read(mcpSettingsServiceProvider).close();
    if (Platform.isMacOS || Platform.isWindows) {
      await ref.read(depthTaskProvider).stop();
    }
    return AppExitResponse.exit;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isAndroid &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.resumed)) {
      unawaited(
        ref
            .read(mcpSettingsServiceProvider)
            .setForeground(state == AppLifecycleState.resumed)
            .catchError((Object error, StackTrace stack) {
              _lifecycleLog.error(
                'component=MCP Lifecycle update failed',
                error: error,
                stackTrace: stack,
              );
            }),
      );
    }

    if (state == AppLifecycleState.detached &&
        (Platform.isMacOS || Platform.isWindows)) {
      unawaited(ref.read(depthTaskProvider).stop());
    }
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      ref
          .read(videoTaskServiceProvider)
          .asData
          ?.value
          .setForeground(state == AppLifecycleState.resumed);
    }
    ref
        .read(aiModeProcessingTrackerProvider.notifier)
        .setAppForeground(
          // 仅在 AppLifecycleState.resumed 时视为"前台"，
          // paused（不可见）/ hidden（macOS 最小化）等均视为"后台"
          state == AppLifecycleState.resumed,
        );
    if (state != AppLifecycleState.resumed) {
      // 最小化/隐藏/退出等生命周期切换经过引擎原生路径，崩溃高发；
      // checkpoint 立即落盘，崩溃后可据此定位最后状态。resumed 不打（高频）。
      _lifecycleLog.checkpoint('$state');
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(anonymousOutboxServiceProvider).flush());
      unawaited(ref.read(autoBackupSchedulerProvider).checkNow());
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 启动占位不读取用户设置，也不挂载任何业务 Provider。
class _StartupLoadingApp extends StatelessWidget {
  const _StartupLoadingApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: RevericThemeData.classic.toThemeData(),
      darkTheme: RevericThemeData.classicDark.toThemeData(),
      builder: (context, child) => RevericTheme(
        data: Theme.of(context).brightness == Brightness.dark
            ? RevericThemeData.classicDark
            : RevericThemeData.classic,
        child: child!,
      ),
      home: const _LoadingScreen(),
    );
  }
}

/// 启动墨色与宣纸色：启动页不跟随明暗主题，固定书页与墨的对比。
const _splashInk = Color(0xFF12100E);
const _splashInkDeep = Color(0xFF0B0A08);
const _splashPaper = Color(0xFFF4EFE6);
const _splashPaperWarm = Color(0xFFE8DFCF);
const _splashInkText = Color(0xFFEDE6D8);

/// 启动各阶段（初始化、版本检查、设置、onboarding 状态）都会重新挂载这个占位。
/// 书页翻起式启动页：左侧宣纸页绕右缘翻起，露出右侧竖排品牌名。
/// 一次启动只播放一遍翻页动画，后续阶段重挂载直接停在终态，避免反复翻页。
class _LoadingScreen extends StatefulWidget {
  const _LoadingScreen();

  @override
  State<_LoadingScreen> createState() => _LoadingScreenState();
}

class _LoadingScreenState extends State<_LoadingScreen>
    with TickerProviderStateMixin {
  static bool _turnPlayed = false;

  late final AnimationController _turn;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _turn = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
    if (_turnPlayed) {
      _turn.value = 1;
    } else {
      unawaited(_playWhenVisible());
    }
  }

  /// 窗口在初始化完成前是不可见的，动画若此时开演，用户只会看到终态。
  /// 因此先等窗口真正显示出来，再开演翻页。
  Future<void> _playWhenVisible() async {
    final desktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    if (desktop) {
      for (var i = 0; i < 80; i++) {
        try {
          if (await windowManager.isVisible()) break;
        } catch (_) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    if (!mounted) return;
    await _turn.forward();
    _turnPlayed = true;
  }

  @override
  void dispose() {
    _turn.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rotate = CurvedAnimation(
      parent: _turn,
      curve: const Interval(0, 0.62, curve: Curves.easeInOutCubic),
    );
    final paperFade = CurvedAnimation(
      parent: _turn,
      curve: const Interval(0.46, 0.86, curve: Curves.easeIn),
    );
    final textIn = CurvedAnimation(
      parent: _turn,
      curve: const Interval(0.26, 0.86, curve: Curves.easeOutCubic),
    );

    return Scaffold(
      backgroundColor: _splashInk,
      body: AnimatedBuilder(
        animation: _turn,
        builder: (context, _) {
          return Stack(
            fit: StackFit.expand,
            children: [
              // 墨底：左上略亮，右下最深，模拟纸页投下阴影前的空间感。
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_splashInk, _splashInkDeep],
                  ),
                ),
              ),
              // 书页翻起后，左侧留下极淡的品牌结形水印，避免大片纯黑太过空旷。
              Align(
                alignment: const Alignment(-0.42, 0.02),
                child: Opacity(
                  opacity: 0.08 * textIn.value,
                  child: Image.asset(
                    'assets/logo/shutong_mark_flat_1024.png',
                    width: 380,
                    height: 380,
                    color: _splashInkText,
                    colorBlendMode: BlendMode.srcIn,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ),
              // 竖排品牌名 + 加载指示（纸页翻起之后才出现），落在纸页脊线附近。
              Align(
                alignment: const Alignment(0.24, 0),
                child: Opacity(
                  opacity: textIn.value,
                  child: Transform.translate(
                    offset: Offset(0, 16 * (1 - textIn.value)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _VerticalBrandName(),
                        const SizedBox(height: 46),
                        _SplashProgress(pulse: _pulse),
                        const SizedBox(height: 14),
                        const Text(
                          '正在打开书页…',
                          style: TextStyle(
                            color: Color(0x8CEDE6D8),
                            fontSize: 11,
                            letterSpacing: 3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // 宣纸页：绕右缘翻起，翻到接近侧立后淡出。
              if (paperFade.value < 1)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 1 - paperFade.value,
                      child: FractionallySizedBox(
                        widthFactor: 0.68,
                        alignment: Alignment.centerLeft,
                        child: Transform(
                          alignment: Alignment.centerRight,
                          // 正角度＝纸页朝远离观察者的方向翻起；配合轻微透视，
                          // 投影宽度按 cos 收缩，像一张纸从左边被掀起。
                          transform: Matrix4.identity()
                            ..setEntry(3, 2, 0.0006)
                            ..rotateY(1.45 * rotate.value),
                          child: const _PaperSheet(),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 竖排品牌名：书童AI工作台，暖白宋体感，字距舒展。
class _VerticalBrandName extends StatelessWidget {
  const _VerticalBrandName();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('书', style: _brandCharStyle),
        Text('童', style: _brandCharStyle),
        SizedBox(height: 10),
        Text('A', style: _brandCharStyle),
        Text('I', style: _brandCharStyle),
        SizedBox(height: 10),
        Text('工', style: _brandCharStyle),
        Text('作', style: _brandCharStyle),
        Text('台', style: _brandCharStyle),
      ],
    );
  }
}

const _brandCharStyle = TextStyle(
  color: _splashInkText,
  fontSize: 27,
  height: 1.28,
  fontWeight: FontWeight.w300,
  letterSpacing: 0,
);

/// 宣纸页：纸色渐变 + 极淡墨痕，右缘带卷起高光与投影。
class _PaperSheet extends StatelessWidget {
  const _PaperSheet();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_splashPaper, _splashPaperWarm],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 42,
            spreadRadius: -6,
            offset: const Offset(18, 0),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const CustomPaint(painter: _PaperInkPainter()),
          // 右缘卷起高光
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 26,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.black.withValues(alpha: 0),
                    Colors.black.withValues(alpha: 0.10),
                    Colors.white.withValues(alpha: 0.35),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 纸页上的极淡墨痕：山形两笔、右上两笔斜扫，只作纹理不可读。
class _PaperInkPainter extends CustomPainter {
  const _PaperInkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = const Color(0xFF2A2622).withValues(alpha: 0.07)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    final w = size.width;
    final h = size.height;

    // 远山：两笔起伏的长弧
    final ridge = Path()
      ..moveTo(w * 0.06, h * 0.72)
      ..quadraticBezierTo(w * 0.22, h * 0.60, w * 0.36, h * 0.70)
      ..quadraticBezierTo(w * 0.50, h * 0.79, w * 0.62, h * 0.71);
    canvas.drawPath(ridge, ink);

    final ridge2 = Path()
      ..moveTo(w * 0.04, h * 0.80)
      ..quadraticBezierTo(w * 0.24, h * 0.70, w * 0.44, h * 0.80)
      ..quadraticBezierTo(w * 0.56, h * 0.86, w * 0.64, h * 0.81);
    canvas.drawPath(
      ridge2,
      Paint()
        ..color = const Color(0xFF2A2622).withValues(alpha: 0.045)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4
        ..strokeCap = StrokeCap.round,
    );

    // 右上两笔斜扫，像未干的墨迹
    final sweep = Path()
      ..moveTo(w * 0.58, h * 0.10)
      ..quadraticBezierTo(w * 0.70, h * 0.18, w * 0.78, h * 0.14);
    canvas.drawPath(sweep, ink);
    final sweep2 = Path()
      ..moveTo(w * 0.60, h * 0.18)
      ..quadraticBezierTo(w * 0.68, h * 0.24, w * 0.74, h * 0.22);
    canvas.drawPath(
      sweep2,
      Paint()
        ..color = const Color(0xFF2A2622).withValues(alpha: 0.04)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 启动指示：一条 96px 的细轨道，光点来回移动。
class _SplashProgress extends StatelessWidget {
  const _SplashProgress({required this.pulse});

  final Animation<double> pulse;

  @override
  Widget build(BuildContext context) {
    const trackWidth = 96.0;
    const dotWidth = 22.0;
    return SizedBox(
      width: trackWidth,
      height: 2,
      child: AnimatedBuilder(
        animation: pulse,
        builder: (context, _) {
          // 0→1 往返，2t-1 的绝对值让光点在轨道里来回走。
          final t = pulse.value;
          final eased = t < 0.5 ? t * 2 : (1 - t) * 2;
          return Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: _splashInkText.withValues(alpha: 0.10),
                ),
              ),
              Positioned(
                left: (trackWidth - dotWidth) * eased,
                top: 0,
                bottom: 0,
                width: dotWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _splashInkText.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
