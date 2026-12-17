// 职责: 验证本地画布操作协议：mutationId 幂等、字段级 CAS、编辑租约、删除保护、
// 大批量分批、pending journal 恢复，以及 Agent 写画布接入租约与过期写拒绝。
// 关联文件:
//   lib/shared/services/canvas_operation_protocol.dart
//   lib/shared/models/canvas_operation.dart
//   lib/shared/services/ai/tools_canvas.dart
import 'dart:convert';
import 'dart:ui';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/app_config.dart';
import 'package:reveric/shared/database/app_database.dart' as main_db;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/canvas_layout.dart';
import 'package:reveric/shared/models/canvas_operation.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/canvas_operation_protocol.dart';
import 'package:reveric/shared/services/canvas_service.dart';
import 'package:reveric/shared/services/novel_actions.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/working_overlay.dart';

void main() {
  late NovelContentDatabase db;
  late CanvasService service;
  late CanvasOperationProtocol protocol;
  late String canvasId;
  late String nodeId;

  setUp(() async {
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    service = CanvasService(db);
    protocol = CanvasOperationProtocol(db);
    canvasId = await service.createCanvas(name: '并发画布');
    nodeId = await service.addNode(
      canvasId: canvasId,
      type: canvasNodeTypeSticky,
      content: 'A',
      title: '',
      x: 0,
      y: 0,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<CanvasNode> node() async =>
      (await db.canvasDao.getNodeById(nodeId))!;

  Future<List<dynamic>> journals() =>
      db.select(db.canvasOperationJournals).get();

  test('duplicate mutationId is idempotent and replays do not reapply', () async {
    final batch = CanvasOperationBatch(
      canvasId: canvasId,
      mutationId: 'm-dup',
      actorId: 'ai:a',
      operations: [
        CanvasFieldOperation(
          entityId: nodeId,
          field: 'content',
          before: 'A',
          after: 'A1',
        ),
      ],
    );
    final first = await protocol.save(batch);
    expect(first.single.applied, isTrue);
    expect(first.single.duplicate, isFalse);
    expect((await node()).content, 'A1');

    // 同一 mutationId 重放：即使库里字段已变，也按已应用去重而不是撞 CAS。
    final second = await protocol.save(batch);
    expect(second.single.applied, isTrue);
    expect(second.single.duplicate, isTrue);
    expect((await node()).content, 'A1');
    expect(await protocol.isMutationApplied(canvasId, 'm-dup'), isTrue);
    final rows = await journals();
    expect(rows.length, 1);
    expect(rows.single.status, 'applied');
  });

  test('field-level CAS rejects stale writes and allows independent fields', () async {
    final staleDrag = CanvasOperationBatch(
      canvasId: canvasId,
      mutationId: 'm-drag',
      actorId: 'ai:a',
      operations: [
        CanvasFieldOperation(entityId: nodeId, field: 'x', before: 0, after: 100),
      ],
    );
    // 读快照后用户拖到 x=50。
    await service.updateNodePosition(nodeId: nodeId, x: 50, y: 0);
    await expectLater(
      protocol.save(staleDrag),
      throwsA(
        isA<CanvasOperationException>().having((e) => e.code, 'code', 'stale_write'),
      ),
    );
    expect((await node()).x, 50);
    final failedRows = await journals();
    expect(failedRows.single.status, 'failed');
    // 同一个已失败的 mutationId 重试要换新的幂等键。
    await expectLater(
      protocol.save(staleDrag),
      throwsA(
        isA<CanvasOperationException>()
            .having((e) => e.code, 'code', 'mutation_conflict'),
      ),
    );

    // 字段级：拖拽改了 x，不影响对 title 的 CAS 写入。
    final titleBatch = CanvasOperationBatch(
      canvasId: canvasId,
      mutationId: 'm-title',
      actorId: 'ai:a',
      operations: [
        CanvasFieldOperation(entityId: nodeId, field: 'title', before: '', after: '新标题'),
      ],
    );
    final result = await protocol.save(titleBatch);
    expect(result.single.applied, isTrue);
    final saved = await node();
    expect(saved.title, '新标题');
    expect(saved.x, 50);
    expect(saved.content, 'A');
  });

  test('edit lease blocks other actors until expiry or release', () async {
    final t0 = DateTime(2026, 12, 17, 10);
    final lease = await protocol.acquireLease(
      canvasId,
      'ai:a',
      ttl: const Duration(minutes: 2),
      now: t0,
    );
    expect(lease.ownerId, 'ai:a');
    expect((await protocol.activeLease(canvasId, now: t0))!.ownerId, 'ai:a');
    await expectLater(
      protocol.acquireLease(canvasId, 'ai:b', now: t0),
      throwsA(
        isA<CanvasOperationException>()
            .having((e) => e.code, 'code', 'lease_conflict'),
      ),
    );
    // 持租约者续租成功。
    final renewed = await protocol.renewLease(
      canvasId,
      'ai:a',
      ttl: const Duration(minutes: 2),
      now: t0.add(const Duration(minutes: 1)),
    );
    expect(renewed.expiresAt, t0.add(const Duration(minutes: 3)));

    // 其他 actor 在租约期内写入被拒。
    final blocked = protocol.save(
      CanvasOperationBatch(
        canvasId: canvasId,
        mutationId: 'm-b',
        actorId: 'ai:b',
        operations: [
          CanvasFieldOperation(entityId: nodeId, field: 'content', before: 'A', after: 'B'),
        ],
      ),
    );
    await expectLater(
      blocked,
      throwsA(
        isA<CanvasOperationException>()
            .having((e) => e.code, 'code', 'lease_conflict'),
      ),
    );
    expect((await node()).content, 'A');

    // 过期后租约失效，其他 actor 可以接管。
    final afterExpiry = t0.add(const Duration(minutes: 4));
    expect(await protocol.activeLease(canvasId, now: afterExpiry), isNull);
    final taken = await protocol.acquireLease(
      canvasId,
      'ai:b',
      now: afterExpiry,
    );
    expect(taken.ownerId, 'ai:b');
    // 错误 owner 释放无效，正确 owner 释放后可重新获取。
    await protocol.releaseLease(canvasId, 'ai:a');
    expect((await protocol.activeLease(canvasId, now: afterExpiry))!.ownerId, 'ai:b');
    await protocol.releaseLease(canvasId, 'ai:b');
    expect(await protocol.activeLease(canvasId, now: afterExpiry), isNull);
    final reacquired = await protocol.acquireLease(
      canvasId,
      'ai:a',
      now: afterExpiry,
    );
    expect(reacquired.ownerId, 'ai:a');
    await protocol.releaseLease(canvasId, 'ai:a');
  });

  test('delete protection checks edges and locks, force bypasses', () async {
    final second = await service.addNode(
      canvasId: canvasId,
      type: canvasNodeTypeSticky,
      content: 'B',
      x: 200,
      y: 0,
    );
    final edgeId = await service.addEdge(
      canvasId: canvasId,
      sourceNodeId: nodeId,
      targetNodeId: second,
      type: canvasEdgeTypeTimeline,
    );
    Future<CanvasBatchApplyResult> deleteNode(String mutationId, {bool force = false}) async =>
        (await protocol.save(
          CanvasOperationBatch(
            canvasId: canvasId,
            mutationId: mutationId,
            actorId: 'ai:a',
            operations: [
              CanvasFieldOperation(
                entityId: nodeId,
                field: '__delete__',
                before: false,
                after: true,
                forceDelete: force,
              ),
            ],
          ),
        )).single;
    await expectLater(
      deleteNode('m-del-1'),
      throwsA(
        isA<CanvasOperationException>()
            .having((e) => e.code, 'code', 'delete_protected'),
      ),
    );
    expect(await db.canvasDao.getNodeById(nodeId), isNotNull);

    // 锁定节点同样受保护。
    await protocol.save(
      CanvasOperationBatch(
        canvasId: canvasId,
        mutationId: 'm-lock',
        actorId: 'ai:a',
        operations: [
          CanvasFieldOperation(entityId: nodeId, field: 'locked', before: false, after: true),
        ],
      ),
    );
    expect((await node()).metadata?['locked'], isTrue);
    final forced = await deleteNode('m-del-2', force: true);
    expect(forced.applied, isTrue);
    // force 删除后节点软删、连线一并移除。
    expect(await db.canvasDao.getNodeById(nodeId), isNull);
    expect(await db.canvasDao.getEdgeById(edgeId), isNull);
    final raw = await (db.select(db.canvasNodes)
          ..where((t) => t.id.equals(nodeId)))
        .getSingle();
    expect(raw.deletedAt, isNot(notDeletedSentinel));
  });

  test('large batches split into journaled chunks', () async {
    expect(defaultCanvasOperationBatchSize, 50);
    final ids = <String>[];
    for (var i = 0; i < 55; i++) {
      ids.add(
        await service.addNode(
          canvasId: canvasId,
          type: canvasNodeTypeSticky,
          content: 'N$i',
          x: i.toDouble(),
          y: 0,
        ),
      );
    }
    final operations = [
      for (final id in ids)
        CanvasFieldOperation(entityId: id, field: 'content', before: 'N${ids.indexOf(id)}', after: '更新'),
    ];
    final results = await protocol.save(
      CanvasOperationBatch(
        canvasId: canvasId,
        mutationId: 'm-big',
        actorId: 'ai:a',
        operations: operations,
      ),
    );
    expect(results.length, 2);
    expect(results.map((r) => r.mutationId).toList(), ['m-big#1', 'm-big#2']);
    expect(results.every((r) => r.applied && !r.duplicate), isTrue);
    for (final id in ids) {
      expect((await db.canvasDao.getNodeById(id))!.content, '更新');
    }
    final rows = await journals();
    final bigRows = rows.where((row) => row.mutationId.startsWith('m-big')).toList();
    expect(bigRows.length, 2);
    for (final row in bigRows) {
      final payload = jsonDecode(row.payload) as Map<String, dynamic>;
      expect((payload['operations'] as List).length, lessThanOrEqualTo(50));
      expect(row.status, 'applied');
    }
    // 重放整批不重复写入。
    final replay = await protocol.save(
      CanvasOperationBatch(
        canvasId: canvasId,
        mutationId: 'm-big',
        actorId: 'ai:a',
        operations: operations,
      ),
    );
    expect(replay.length, 2);
    expect(replay.every((r) => r.duplicate), isTrue);

    // 自定义更小分批：5 条按 2 条一批拆成 3 批。
    final small = await protocol.save(
      CanvasOperationBatch(
        canvasId: canvasId,
        mutationId: 'm-small',
        actorId: 'ai:a',
        operations: [
          for (var i = 0; i < 5; i++)
            CanvasFieldOperation(
              entityId: ids[i],
              field: 'content',
              before: '更新',
              after: '再更新$i',
            ),
        ],
      ),
      maxOpsPerBatch: 2,
    );
    expect(small.map((r) => r.mutationId).toList(), [
      'm-small#1',
      'm-small#2',
      'm-small#3',
    ]);
    for (var i = 0; i < 5; i++) {
      expect((await db.canvasDao.getNodeById(ids[i]))!.content, '再更新$i');
    }
  });

  test('recoverPending replays pending journals and marks failures', () async {
    // 模拟崩溃前已写入 journal 但未标 applied：字段四川已落库、标题未写。
    final applied = CanvasOperationBatch(
      canvasId: canvasId,
      mutationId: 'm-crash',
      actorId: 'ai:a',
      operations: [
        CanvasFieldOperation(entityId: nodeId, field: 'content', before: 'A', after: '已落库'),
        CanvasFieldOperation(entityId: nodeId, field: 'title', before: '', after: '待补写'),
      ],
    );
    await db.into(db.canvasOperationJournals).insert(
      CanvasOperationJournalsCompanion.insert(
        id: '$canvasId::m-crash',
        canvasId: canvasId,
        mutationId: 'm-crash',
        actorId: const Value('ai:a'),
        baseVersion: const Value(0),
        payload: Value(jsonEncode(applied.toJson())),
        status: const Value('pending'),
        createdAt: Value(DateTime.now()),
      ),
    );
    // 内容已写成 after，标题仍为 before。
    await db.canvasDao.updateActiveNodeFields(
      nodeId,
      CanvasNodesCompanion(content: const Value('已落库')),
    );
    final bad = CanvasOperationBatch(
      canvasId: canvasId,
      mutationId: 'm-bad',
      actorId: 'ai:a',
      operations: [
        CanvasFieldOperation(entityId: nodeId, field: 'title', before: '不存在的旧值', after: 'X'),
      ],
    );
    await db.into(db.canvasOperationJournals).insert(
      CanvasOperationJournalsCompanion.insert(
        id: '$canvasId::m-bad',
        canvasId: canvasId,
        mutationId: 'm-bad',
        actorId: const Value('ai:a'),
        baseVersion: const Value(0),
        payload: Value(jsonEncode(bad.toJson())),
        status: const Value('pending'),
        createdAt: Value(DateTime.now().add(const Duration(milliseconds: 1))),
      ),
    );

    final recovered = await protocol.recoverPending();
    expect(recovered, 1);
    final saved = await node();
    expect(saved.content, '已落库');
    expect(saved.title, '待补写');
    final rows = await journals();
    final crash = rows.firstWhere((row) => row.mutationId == 'm-crash');
    final failed = rows.firstWhere((row) => row.mutationId == 'm-bad');
    expect(crash.status, 'applied');
    expect(crash.appliedAt, isNotNull);
    expect(failed.status, 'failed');
    expect((await node()).title, '待补写');
    // 再跑一次没有 pending，不重复计数。
    expect(await protocol.recoverPending(), 0);
  });

  test(
    'AI canvas tools take edit leases and reject stale writes',
    skip: !ideationCanvasEnabled,
    () async {
    final appDb = main_db.AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(appDb.close);
    final content = NovelContentService(
      db,
      novelActionsService: NovelActionsService(appDb),
    );
    final overlay = WorkingOverlayService(
      db,
      content,
      novelActionsService: NovelActionsService(appDb),
    );
    final tools = AiToolManager(
      content,
      workingOverlayService: overlay,
    )..registerAllTools();

    final createdCanvasId = await content.canvasService.createCanvas(
      name: 'ai-canvas',
    );
    final canvas = (await db.canvasDao.getCanvasById(createdCanvasId))!;
    final added = await tools.executeTool(
      name: 'Create',
      input: {
        'path': 'canvas/ai-canvas/nodes',
        'fields': {'type': 'sticky', 'content': '正文'},
      },
    );
    expect(added['ok'], isTrue, reason: '$added');
    final stickyId = added['id'] as String;
    final nodePath = added['path'] as String;

    // 读一次建立版本快照。
    final readBack = await tools.executeTool(
      name: 'Read',
      input: {'path': nodePath},
    );
    expect(readBack['id'], stickyId, reason: '$readBack');
    // 并发：用户拖动节点（SQLite 存 DateTime 到秒级，隔开一秒模拟下一次读取）。
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final beforeDrag = (await db.canvasDao.getNodeById(stickyId))!;
    await content.canvasService.updateNodePosition(
      nodeId: stickyId,
      x: 80,
      y: 0,
    );
    final afterDrag = (await db.canvasDao.getNodeById(stickyId))!;
    expect(
      afterDrag.updatedAt.isAfter(beforeDrag.updatedAt),
      isTrue,
      reason: '${beforeDrag.updatedAt} -> ${afterDrag.updatedAt}',
    );
    final stale = await tools.executeTool(
      name: 'Write',
      input: {
        'path': nodePath,
        'fields': {'title': 'AI 标题'},
      },
    );
    expect(stale['ok'], isFalse, reason: '$stale');
    expect(stale['stale_write'], isTrue);

    // 别人持租约时 AI 写入被冲突拒绝，不静默覆盖。
    final protocol = CanvasOperationProtocol(db);
    await protocol.acquireLease(canvas.id, 'ai:other');
    await tools.executeTool(name: 'Read', input: {'path': nodePath});
    final leaseBlocked = await tools.executeTool(
      name: 'Write',
      input: {
        'path': nodePath,
        'fields': {'title': '租约内标题'},
      },
    );
    expect(leaseBlocked['ok'], isFalse);
    expect(leaseBlocked['error_code'], 'conflict');
    expect((await db.canvasDao.getNodeById(stickyId))!.title, '');
    await protocol.releaseLease(canvas.id, 'ai:other');

    // 释放租约后重读再写：标题写入成功且保留用户的拖动位置。
    await tools.executeTool(name: 'Read', input: {'path': nodePath});
    final ok = await tools.executeTool(
      name: 'Write',
      input: {
        'path': nodePath,
        'fields': {'title': 'AI 标题'},
      },
    );
    expect(ok['ok'], isTrue, reason: '$ok');
    final saved = (await db.canvasDao.getNodeById(stickyId))!;
    expect(saved.title, 'AI 标题');
    expect(saved.x, 80);
    expect(saved.content, '正文');
    // 写入通过操作协议留下了 applied journal。
    final journalRows = await journals();
    expect(
      journalRows.any(
        (row) =>
            row.mutationId.contains('write:$stickyId') &&
            row.status == 'applied',
      ),
      isTrue,
    );
    // 写操作结束后租约已释放。
    expect(await protocol.activeLease(canvas.id), isNull);
  },
  );
}
