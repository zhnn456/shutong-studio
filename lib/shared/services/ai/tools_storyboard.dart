// 职责: 执行制片片段根集合的静态资源工具读写。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/storyboard/edit_orchestrator.dart
// 遵循的 Rules:
//   .agents/rules/ai-calling.md
//   .agents/rules/tools_path.md
part of 'tools.dart';

extension _StoryboardTools on _AiToolManagerScreenplayMixin {
  Future<Map<String, dynamic>> _executeStoryboard(
    ParsedPath parsed,
    _ResourceOperation operation, {
    Map<String, dynamic> fields = const {},
    ({String oldText, String newText, bool replaceAll})? edit,
  }) async {
    final service = StoryboardService(
      _contentService.database,
      contentKind: _targetContentKind,
    );
    final canvasWork = _targetContentKind == contentKindCanvas;
    try {
      Map<String, dynamic> data(ProductionClipRow row) => {
        'id': row.id,
        'path': '${canvasWork ? 'production/' : ''}clips/${row.id}',
        for (final entry in service.snapshot(row).entries)
          if (!canvasWork ||
              !const {
                'episode_id',
                'scene_id',
                'sort_order',
                'character_id',
                'location_id',
                'item_id',
              }.contains(entry.key))
            entry.key: entry.value,
        if (!canvasWork) 'is_storyboard': row.sceneId != null,
        'adopted_asset_id': row.adoptedAssetId,
      };

      if (operation.tool == _ResourceTool.read && parsed._resource!.listing) {
        final sceneId = parsed.queryParameters['scene_id'];
        final episodeId = parsed.queryParameters['episode_id'];
        final rows = <ProductionClipRow>[];
        if (canvasWork) {
          rows.addAll(await service.episodeClips(''));
        } else if (sceneId != null) {
          final scene = await service.requireScene(sceneId);
          if (episodeId != null && episodeId != scene.episodeId) {
            throw const StoryboardException('source_missing');
          }
          rows.addAll(await service.sceneShots(sceneId));
        } else if (episodeId != null) {
          await service.requireEpisode(episodeId);
          rows.addAll(await service.episodeClips(episodeId));
        } else {
          final root = await service.database.screenplayDao.getRoot();
          if (root == null) {
            throw const StoryboardException('source_missing');
          }
          for (final season in await service.database.screenplayDao.getSeasons(
            root.id,
          )) {
            for (final episode
                in await service.database.screenplayDao.getEpisodes(
                  season.id,
                )) {
              rows.addAll(await service.episodeClips(episode.id));
            }
          }
        }
        final filtered = _applyListingFilters(
          {
            'type': 'listing',
            'entries': [for (final row in rows) data(row)],
          },
          {
            for (final entry in parsed.queryParameters.entries)
              if (entry.key != 'view') entry.key: entry.value,
          },
        );
        if (parsed.queryParameters['view'] != 'summary') {
          return filtered;
        }
        return {
          ...filtered,
          'entries': [
            for (final entry
                in (filtered['entries'] as List).cast<Map<String, dynamic>>())
              Map<String, dynamic>.from(entry)..remove('prompt'),
          ],
        };
      }
      final origin = operation.tool == _ResourceTool.read
          ? const ShotEditOrigin.manual()
          : ShotEditOrigin.agent(
              sessionId: _resolvedScreenplaySessionId(),
              turnId: _currentToolExecutionContext?.sourceTurnId,
              tool: operation.tool.name,
            );
      Future<void> validateStyle(String kind) async {
        if (!fields.containsKey('style_selection')) {
          return;
        }
        if (kind != 'image' && kind != 'video') {
          throw const FormatException(
            'Visual styles require an image or video clip.',
          );
        }
        final choice = ProductionStyleChoice.fromStored(
          fields['style_selection'] as String?,
        );
        if (choice case PresetProductionStyle() || CustomProductionStyle()) {
          await (await _productionStyleService()).requireStyle(choice.stored!);
        }
      }

      Future<ProductionToolHost> productionHost() async {
        final build = operationHost?.production;
        if (build == null) {
          throw const ToolOperationException(
            'unavailable',
            'Production media services are unavailable.',
          );
        }
        final host = await build();
        if (!identical(host.canvas.db, service.database)) {
          throw const ToolPermissionException(
            'permission_denied',
            'Cross-work production editing is unavailable.',
          );
        }
        return host;
      }

      if (operation.tool == _ResourceTool.create) {
        await validateStyle(fields['kind'] as String? ?? 'video');
        final sceneId = fields['scene_id'] as String?;
        final episodeId = canvasWork ? '' : fields['episode_id'] as String?;
        if (sceneId == null && episodeId == null) {
          throw const StoryboardException('invalid_config');
        }
        final values = Map<String, dynamic>.from(fields)..remove('scene_id');
        final inputs = ((values.remove('inputs') as List?) ?? const [])
            .map(
              (value) => ProductionInput.fromJson(
                Map<String, dynamic>.from(value as Map),
              ),
            )
            .toList();
        if (inputs.isNotEmpty) {
          final host = await productionHost();
          final row = await host.canvas.createClipWithInputs(
            overlay: workingOverlayService,
            sceneId: sceneId,
            episodeId: episodeId,
            values: values,
            inputs: inputs,
            origin: origin,
          );
          return {
            'ok': true,
            'created': true,
            ...data(row),
            'inputs': await service.inputSnapshot(row.id),
          };
        }
        final row = await StoryboardEditOrchestrator().create(
          service: service,
          overlay: workingOverlayService,
          sceneId: sceneId,
          episodeId: episodeId,
          values: values,
          origin: origin,
        );
        return {'ok': true, 'created': true, ...data(row)};
      }
      var row = await service.getShot(parsed.locator('clip_id')!);
      if (row == null) {
        return _resourceError(
          parsed.displayPath,
          ToolErrorCode.not_found,
          'Clip not found.',
        );
      }
      if (operation.tool == _ResourceTool.read) {
        final detail = {
          ...data(row),
          'inputs': await service.inputSnapshot(row.id),
        };
        return parsed.hasField ? {'value': detail[parsed.field]} : detail;
      }
      await validateStyle(row.kind);
      final changed = operation.tool == _ResourceTool.edit
          ? 'edited'
          : 'updated';
      final values = Map<String, dynamic>.from(fields);
      if (edit != null) {
        final current = service.snapshot(row)[parsed.field] as String;
        if (edit.oldText.isEmpty ||
            !current.contains(edit.oldText) ||
            (!edit.replaceAll &&
                edit.oldText.allMatches(current).length != 1)) {
          return _resourceError(
            parsed.displayPath,
            ToolErrorCode.invalid_argument,
            'The requested text must match exactly; read the field again.',
          );
        }
        values[parsed.field!] = edit.replaceAll
            ? current.replaceAll(edit.oldText, edit.newText)
            : current.replaceFirst(edit.oldText, edit.newText);
      }
      if (values.containsKey('prompt') && !values.containsKey('inputs')) {
        final prompt = StoryboardPrompt.parse(values['prompt'] as String);
        prompt.requireValidReferences(row.inputs.map((input) => input.id));
        if (prompt.references.isNotEmpty) {
          final host = await productionHost();
          final referencedIds = prompt.references
              .map((ref) => ref.inputId)
              .toSet();
          await host.canvas.validateInputs(
            node: await host.nodeForClip(row.id),
            values: {...service.snapshot(row), ...values},
            inputs: row.inputs
                .where((input) => referencedIds.contains(input.id))
                .toList(),
            origin: origin,
          );
        }
      }
      if (values.containsKey('inputs') ||
          values.containsKey('adopted_asset_id')) {
        final host = await productionHost();
        final node = await host.nodeForClip(row.id);
        return await service.write('AI_INPUTS', row.id, () async {
          if (values.containsKey('inputs')) {
            final inputs = <ProductionInput>[];
            for (final value in values.remove('inputs') as List) {
              inputs.add(
                ProductionInput.fromJson(
                  Map<String, dynamic>.from(value as Map),
                ),
              );
            }
            final selected = values.remove('adopted_asset_id');
            final hasSelected = fields.containsKey('adopted_asset_id');
            await host.canvas.saveDraft(
              nodeId: node.id,
              values: {...service.snapshot(row!), ...values},
              inputs: inputs,
              overlay: workingOverlayService,
              origin: origin,
            );
            if (hasSelected) {
              await host.adopt(row!.id, selected as String?);
            }
          } else {
            final selected = values.remove('adopted_asset_id') as String?;
            if (values.isNotEmpty) {
              row = await StoryboardEditOrchestrator().moveOrSave(
                service: service,
                overlay: workingOverlayService,
                shotId: row!.id,
                values: values,
                origin: origin,
              );
            }
            await host.adopt(row!.id, selected);
          }
          final current = (await service.getShot(node.clipId!))!;
          return {
            'ok': true,
            changed: true,
            ...data(current),
            'inputs': await service.inputSnapshot(current.id),
          };
        });
      }
      row = await StoryboardEditOrchestrator().moveOrSave(
        service: service,
        overlay: workingOverlayService,
        shotId: row.id,
        values: values,
        origin: origin,
      );
      return {'ok': true, changed: true, ...data(row)};
    } on ToolOperationException catch (error) {
      return {'ok': false, 'error_code': error.code, 'error': error.message};
    } on StoryboardException catch (e) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        switch (e.code) {
          'source_missing' => 'The source scene or episode is unavailable.',
          'invalid_asset' => 'The referenced asset is missing or unavailable.',
          'invalid_reference' =>
            'The referenced input source is missing or invalid.',
          'cross_episode_move' =>
            'Moving a clip across episodes is not supported. Create a copy in the destination scene.',
          _ => 'Invalid production settings.',
        },
      );
    } on FormatException catch (e) {
      return _resourceError(
        parsed.displayPath,
        ToolErrorCode.invalid_argument,
        e.message,
      );
    } on ScreenplayServiceException catch (e) {
      return _screenplayException(parsed.displayPath, e);
    } on WorkingOverlayConflictException catch (e) {
      return _workingChangeConflict(e);
    }
  }
}

const String storyboardCanvasToolName = 'StoryboardCanvas';

const String _storyboardCanvasToolDescription = '''
短剧分镜与生产画布双向协同（StoryboardCanvas）：
- action=sync：把当前集分镜投影到画布（幂等，不重复建节点），返回新建节点 id 与改动段。
- action=stale：只读查看已过期待同步的片段 id。
- action=stats：只读查看本集画布生成与采用统计。
- action=adopt：把画布节点（node_id）的采用结果采用到短剧，写版本栈并可回退；regenerate_following=true 时把后续段首帧改为新尾帧。
- action=revert：回退该节点最近一次采用到短剧。
- action=handoff：把文本节点（node_id）的脚本按行幂等创建为分镜片段并同步到画布。''';

const Map<String, dynamic> _storyboardCanvasToolInputSchema = {
  'type': 'object',
  'properties': {
    'action': {
      'type': 'string',
      'enum': ['sync', 'stale', 'stats', 'adopt', 'revert', 'handoff'],
      'description': '要执行的协同动作。',
    },
    'episode_id': {
      'type': 'string',
      'description': '剧集 id；sync/stale/stats 缺省取当前剧集。',
    },
    'node_id': {
      'type': 'string',
      'description': '画布节点 id；adopt/revert/handoff 必填。',
    },
    'asset_id': {
      'type': 'string',
      'description': 'adopt 时可显式指定要采用的资产 id。',
    },
    'regenerate_following': {
      'type': 'boolean',
      'description': 'adopt 时是否把后续段首帧改为新尾帧。',
    },
  },
  'required': ['action'],
  'additionalProperties': false,
};

mixin _AiToolManagerStoryboardSyncMixin on _AiToolManagerBase {
  Future<Map<String, dynamic>> _storyboardCanvasTool(
    Map<String, dynamic> input,
  ) async {
    final action = (input['action'] as String? ?? '').trim();
    final builder = productionStyleServiceBuilder;
    if (builder == null) {
      return {
        'ok': false,
        'error': 'Production canvas is unavailable.',
        'error_code': ToolErrorCode.failed_precondition.name,
      };
    }
    final explicitEpisode = (input['episode_id'] as String? ?? '').trim();
    Map<String, dynamic> invalid(String message) => {
      'ok': false,
      'error': message,
      'error_code': ToolErrorCode.invalid_argument.name,
    };
    final pinnedEpisode = _pinnedEpisodeId;
    if (pinnedEpisode != null &&
        explicitEpisode.isNotEmpty &&
        explicitEpisode != pinnedEpisode) {
      return invalid(
        'Target episode "$explicitEpisode" does not match pinned episode "$pinnedEpisode".',
      );
    }
    final episodeId = _effectiveEpisodeId(explicitEpisode);
    final nodeId = (input['node_id'] as String? ?? '').trim();
    try {
      final service = await builder();
      final shots = service.shots;
      const sync = StoryboardCanvasSyncService();
      switch (action) {
        case 'sync':
          if (episodeId == null || episodeId.isEmpty) {
            return invalid('episode_id is required.');
          }
          final result = await sync.syncEpisode(
            service: service,
            shots: shots,
            episodeId: episodeId,
          );
          return ToolReceipt(
            action: 'storyboard.sync',
            status: ToolReceiptStatus.ok,
            target: 'episode:$episodeId',
            changed: result.createdNodeIds,
            message:
                'Synced ${result.segmentNodeIds.length} clips, '
                'created ${result.createdNodeIds.length} nodes, '
                '${result.staleClipIds.length} clips changed.',
          ).attachTo({
            'ok': true,
            'type': 'storyboard_sync',
            'episode_id': episodeId,
            'canvas_id': result.canvasId,
            'segment_node_ids': result.segmentNodeIds,
            'created_node_ids': result.createdNodeIds,
            'stale_clip_ids': result.staleClipIds,
          });
        case 'stale':
          if (episodeId == null || episodeId.isEmpty) {
            return invalid('episode_id is required.');
          }
          final stale = await sync.staleClipIds(
            service: service,
            shots: shots,
            episodeId: episodeId,
          );
          return ToolReceipt(
            action: 'storyboard.stale',
            status: ToolReceiptStatus.ok,
            target: 'episode:$episodeId',
            message: '${stale.length} clips need sync.',
          ).attachTo({
            'ok': true,
            'type': 'storyboard_stale',
            'read_only': true,
            'episode_id': episodeId,
            'stale_clip_ids': stale,
          });
        case 'stats':
          if (episodeId == null || episodeId.isEmpty) {
            return invalid('episode_id is required.');
          }
          final stats = await sync.episodeStats(
            service: service,
            shots: shots,
            episodeId: episodeId,
          );
          return ToolReceipt(
            action: 'storyboard.stats',
            status: ToolReceiptStatus.ok,
            target: 'episode:$episodeId',
            message:
                '${stats.totalClips} clips, ${stats.clipsWithResult} with result, '
                '${stats.staleClips} stale.',
          ).attachTo({
            'ok': true,
            'type': 'storyboard_stats',
            'read_only': true,
            'episode_id': episodeId,
            'stats': {
              'total_clips': stats.totalClips,
              'clips_with_result': stats.clipsWithResult,
              'canvas_generated_clips': stats.canvasGeneratedClips,
              'version_count': stats.versionCount,
              'stale_clips': stats.staleClips,
              'adoption_count': stats.adoptionCount,
            },
          });
        case 'adopt':
          if (nodeId.isEmpty) return invalid('node_id is required.');
          final node = await service.requireNode(nodeId);
          final assetId = (input['asset_id'] as String? ?? '').trim();
          final adopted = await sync.adoptResultToStoryboard(
            service: service,
            shots: shots,
            node: node,
            assetId: assetId.isEmpty ? null : assetId,
            regenerateFollowing: input['regenerate_following'] == true,
          );
          return ToolReceipt(
            action: 'storyboard.adopt',
            status: ToolReceiptStatus.ok,
            target: 'clip:${adopted.clipId}',
            changed: [adopted.assetId],
            message: adopted.regeneratedNextClipId == null
                ? 'Adopted ${adopted.assetId} to storyboard.'
                : 'Adopted ${adopted.assetId}; next clip '
                      '${adopted.regeneratedNextClipId} awaits regeneration.',
          ).attachTo({
            'ok': true,
            'type': 'storyboard_adoption',
            'clip_id': adopted.clipId,
            'node_id': adopted.nodeId,
            'asset_id': adopted.assetId,
            'previous_asset_id': adopted.previousAssetId,
            'history_count': adopted.historyCount,
            'regenerated_next_clip_id': adopted.regeneratedNextClipId,
          });
        case 'revert':
          if (nodeId.isEmpty) return invalid('node_id is required.');
          final reverted = await sync.revertAdoption(
            service: service,
            shots: shots,
            nodeId: nodeId,
          );
          if (reverted == null) {
            return invalid('No adoption to revert for this node.');
          }
          return ToolReceipt(
            action: 'storyboard.revert',
            status: ToolReceiptStatus.ok,
            target: 'clip:${reverted.clipId}',
            changed: [reverted.assetId],
            message: 'Reverted adoption to ${reverted.assetId}.',
          ).attachTo({
            'ok': true,
            'type': 'storyboard_adoption',
            'reverted': true,
            'clip_id': reverted.clipId,
            'node_id': reverted.nodeId,
            'asset_id': reverted.assetId,
            'previous_asset_id': reverted.previousAssetId,
            'history_count': reverted.historyCount,
          });
        case 'handoff':
          if (nodeId.isEmpty) return invalid('node_id is required.');
          final handoff = await sync.sendScriptNodeToStoryboard(
            service: service,
            shots: shots,
            nodeId: nodeId,
            episodeId: episodeId,
          );
          return ToolReceipt(
            action: 'storyboard.handoff',
            status: ToolReceiptStatus.ok,
            target: 'episode:${handoff.episodeId}',
            changed: handoff.createdClipIds,
            message:
                'Created ${handoff.createdClipIds.length} shots, '
                '${handoff.clipIds.length} total.',
          ).attachTo({
            'ok': true,
            'type': 'storyboard_handoff',
            'episode_id': handoff.episodeId,
            'clip_ids': handoff.clipIds,
            'created_clip_ids': handoff.createdClipIds,
            'created_node_ids': handoff.syncResult.createdNodeIds,
          });
        default:
          return invalid('Unknown action: $action');
      }
    } on StoryboardException catch (error) {
      return {
        'ok': false,
        'error': error.reason,
        'error_code': error.code,
      };
    }
  }
}
