// 职责: 同步服务端模型能力目录 — 启动读缓存立刻生效，随后后台刷新，失败静默回退内置目录
// 关联文件:
//   lib/shared/models/models_catalog.dart
//   lib/main.dart（启动步骤 Model capabilities）
// 遵循的 Rules:
//   .agents/rules/error-handling.md
//   .agents/rules/service-naming.md
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import '../../models/models_catalog.dart';
import '../../utils/storage_paths.dart';

final _log = AppLogger.forModule('ModelCapabilitySync');

/// 服务端模型能力目录的同步器。
///
/// 为什么要有它：模型目录写死在客户端意味着"新模型支持要等下一个安装包"，
/// 而渠道侧的上线节奏远快于我们的发版节奏。这里把目录变成可下发的数据，
/// 客户端只保留一份兜底。
///
/// 边界很清楚：**只做能力目录，不做提示词与计费**。目录错了最坏是某个模型的
/// 参数被改坏，解析器会逐条校验并丢弃坏条目；提示词与定价仍随版本走。
class ModelCapabilitySync {
  ModelCapabilitySync._();

  /// 默认地址：官网静态文件，改内容不需要发版。
  static const defaultEndpoint =
      'https://debiaoai.com/shutong/capabilities.json';

  /// 刷新间隔：一天一次足够，目录变动以周计。
  static const refreshInterval = Duration(hours: 24);

  static const _maxBytes = 256 * 1024;

  /// 启动入口：先用缓存让本次运行生效，再后台刷新。
  ///
  /// 不阻塞启动 —— 目录只影响"新模型能不能选对参数"，晚几秒拿到不影响首帧。
  static Future<void> loadCacheThenRefresh() async {
    final file = _cacheFile();
    if (file != null && await file.exists()) {
      try {
        final applied = installRemoteModelCatalog(
          parseCatalog(await file.readAsString()),
        );
        _log.checkpoint('capability cache applied entries=$applied');
      } catch (error) {
        _log.warning('capability cache unreadable error=$error');
      }
    }
    unawaited(refreshIfStale(file));
  }

  /// 缓存过期才联网；过期判断按文件修改时间。
  static Future<void> refreshIfStale(File? file) async {
    try {
      if (file != null && await file.exists()) {
        final age = DateTime.now().difference(await file.lastModified());
        if (age < refreshInterval) {
          return;
        }
      }
      final entries = await _fetch();
      if (entries == null) {
        return;
      }
      final applied = installRemoteModelCatalog(entries);
      _log.checkpoint('capability refreshed entries=$applied');
      if (file != null) {
        await file.parent.create(recursive: true);
        await file.writeAsString(
          jsonEncode({
            'version': 1,
            'fetched_at': DateTime.now().toUtc().toIso8601String(),
            'models': {
              for (final MapEntry(:key, :value) in entries.entries)
                key: _entryToJson(value),
            },
          }),
        );
      }
    } catch (error) {
      // 离线、DNS 失败、服务端 404 都走这里：内置目录照常用。
      _log.warning('capability refresh skipped error=$error');
    }
  }

  static Future<Map<String, ModelCatalogEntry>?> _fetch() async {
    final client = http.Client();
    try {
      final response = await client
          .get(
            Uri.parse(defaultEndpoint),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != HttpStatus.ok) {
        _log.warning('capability fetch status=${response.statusCode}');
        return null;
      }
      if (response.bodyBytes.length > _maxBytes) {
        _log.warning('capability fetch too large bytes=${response.bodyBytes.length}');
        return null;
      }
      return parseCatalog(utf8.decode(response.bodyBytes));
    } finally {
      client.close();
    }
  }

  /// 解析目录 JSON。
  ///
  /// 接受两种外形：`{"models": {...}}` 与直接 `{...}`。逐条校验，坏条目丢弃并计数，
  /// 只要还有一条能用就安装 —— 目录里混进一个新模型的错误配置不该拖累其它模型。
  static Map<String, ModelCatalogEntry>? parseCatalog(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (error) {
      _log.warning('capability parse failed error=$error');
      return null;
    }
    if (decoded is! Map) {
      return null;
    }
    final models = decoded['models'] is Map ? decoded['models'] as Map : decoded;
    final entries = <String, ModelCatalogEntry>{};
    var rejected = 0;
    for (final MapEntry(:key, :value) in models.entries) {
      if (key is! String) {
        rejected++;
        continue;
      }
      final entry = ModelCatalogEntry.fromJson(value);
      if (entry == null) {
        rejected++;
        continue;
      }
      entries[key.toLowerCase()] = entry;
    }
    if (rejected > 0) {
      _log.warning('capability entries rejected=$rejected');
    }
    return entries.isEmpty ? null : entries;
  }

  static Map<String, Object?> _entryToJson(ModelCatalogEntry entry) => {
    'matches': entry.matches,
    if (entry.reasoningEfforts != null)
      'reasoning_efforts': entry.reasoningEfforts,
    if (entry.budgetTokenMap != null) 'budget_tokens': entry.budgetTokenMap,
    if (entry.useThinkingField) 'use_thinking_field': true,
    if (entry.useThinkingLevel) 'use_thinking_level': true,
    if (entry.supportsMultimodalToolResults)
      'supports_multimodal_tool_results': true,
    if (entry.temperatureSupport != ModelTemperatureSupport.adjustable)
      'temperature_support': switch (entry.temperatureSupport) {
        ModelTemperatureSupport.fixed => 'fixed',
        ModelTemperatureSupport.omitted_while_thinking =>
          'omitted_while_thinking',
        ModelTemperatureSupport.adjustable => 'adjustable',
      },
    if (entry.limit != null)
      'limit': {
        if (entry.limit!.context != null) 'context': entry.limit!.context,
        if (entry.limit!.output != null) 'output': entry.limit!.output,
      },
    if (entry.modalities?.input != null) 'modalities': {
      'input': entry.modalities!.input,
    },
  };

  static File? _cacheFile() {
    try {
      return File(p.join(RevericPaths.supportRoot, 'model_capabilities.json'));
    } catch (_) {
      return null;
    }
  }
}
