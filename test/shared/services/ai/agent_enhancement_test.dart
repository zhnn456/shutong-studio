// 职责: 验证 Agent 加强项：风险分级、目标固定、画布过期写入判定、统一回执、
// 跨会话记忆检索与技能库只读检索。
// 关联文件:
//   lib/shared/models/tool_permission.dart
//   lib/shared/models/agent_target_pin.dart
//   lib/shared/models/tool_receipt.dart
//   lib/shared/services/ai/canvas_write_freshness.dart
//   lib/shared/services/ai/cross_session_memory.dart
//   lib/shared/services/ai/tools_skill.dart
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/agent/agent_tool_dispatcher.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/agent_target_pin.dart';
import 'package:reveric/shared/models/queued_chat_message.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/models/tool_receipt.dart';
import 'package:reveric/shared/services/ai/canvas_write_freshness.dart';
import 'package:reveric/shared/services/ai/cross_session_memory.dart';
import 'package:reveric/shared/services/ai/tools.dart';

void main() {
  test('tool risk level classifies read, write and destructive actions', () {
    expect(toolRiskLevelOf('files.read'), ToolRiskLevel.read);
    expect(toolRiskLevelOf('files.remove'), ToolRiskLevel.destructive);
    expect(toolRiskLevelOf('generation.image'), ToolRiskLevel.write);
    expect(toolRiskLevelOf('generation.video'), ToolRiskLevel.write);
    expect(toolRiskLevelOf('canvas.remove'), ToolRiskLevel.destructive);
    expect(toolRiskLevelOf('canvas.write'), ToolRiskLevel.write);
    expect(toolRiskLevelOf('clip.delete'), ToolRiskLevel.destructive);
    expect(
      toolRiskLevelOf('run', toolName: 'Remove'),
      ToolRiskLevel.destructive,
    );
    expect(
      toolRiskLevelOf(
        'run',
        toolName: 'Run',
        arguments: {'path': 'canvas/x/remove'},
      ),
      ToolRiskLevel.destructive,
    );
    expect(
      toolRiskLevelOf('run', toolName: 'Run', arguments: {'path': 'canvas/x'}),
      ToolRiskLevel.write,
    );
    final request = ToolActionRequest(
      action: 'files.remove',
      context: const ToolPermissionContext(workId: 'w'),
      targetPath: 'files/a.md',
      summary: const {'path': 'a.md'},
    );
    expect(request.risk, ToolRiskLevel.destructive);
    expect(() => request.summary['x'] = 1, throwsUnsupportedError);
  });

  test('target pin round trips and survives queued message copy', () {
    const pin = ToolTargetPin(workId: 'w1', episodeId: 'e1', segmentId: 'c1');
    expect(pin.isNotEmpty, isTrue);
    expect(pin.isEmpty, isFalse);
    expect(pin.toJson(), {
      'work_id': 'w1',
      'episode_id': 'e1',
      'segment_id': 'c1',
    });
    expect(ToolTargetPin.fromJson(pin.toJson()), pin);
    expect(pin.hashCode, ToolTargetPin.fromJson(pin.toJson()).hashCode);
    expect(pin.withWorkId(''), isNot(pin));
    expect(pin.withWorkId('').toJson().containsKey('work_id'), isFalse);

    const empty = ToolTargetPin(workId: '', episodeId: null, segmentId: '');
    expect(empty.isEmpty, isTrue);
    expect(empty.toJson(), isEmpty);
    expect(ToolTargetPin.fromJson(empty.toJson()), isNull);
    expect(ToolTargetPin.fromJson('bad'), isNull);

    final queued = QueuedChatMessage(
      text: '继续',
      agentText: '继续',
      references: const [],
      targetPin: pin,
    );
    expect(queued.copyWith(sendOnNextTurn: true).targetPin, pin);
    expect(
      const ToolTargetPin(workId: 'w1').toString(),
      contains('work=w1'),
    );
  });

  test('tool execution context keeps pinned target and per-turn canvas maps', () {
    const pin = ToolTargetPin(workId: 'w', episodeId: 'e', segmentId: 's');
    final first = ToolExecutionContext(
      sessionId: 'main',
      pinnedTarget: pin,
    );
    final second = ToolExecutionContext();
    expect(first.pinnedTarget, pin);
    expect(second.pinnedTarget, isNull);
    first.canvasNodeVersions['n1'] = 100;
    first.canvasDigests['/canvas/a'] = 'hash';
    expect(second.canvasNodeVersions, isEmpty);
    expect(second.canvasDigests, isEmpty);
    expect(first.canvasNodeVersions['n1'], 100);
  });

  test('canvas write freshness handles read snapshot, explicit base and invalid base', () {
    expect(
      CanvasWriteFreshness.check(
        seenVersion: 100,
        baseVersion: null,
        currentVersion: 100,
      ),
      CanvasFreshnessResult.fresh,
    );
    expect(
      CanvasWriteFreshness.check(
        seenVersion: 100,
        baseVersion: null,
        currentVersion: 101,
      ),
      CanvasFreshnessResult.stale,
    );
    expect(
      CanvasWriteFreshness.check(
        seenVersion: null,
        baseVersion: null,
        currentVersion: 101,
      ),
      CanvasFreshnessResult.noSnapshot,
    );
    expect(
      CanvasWriteFreshness.check(
        seenVersion: 100,
        baseVersion: '100',
        currentVersion: 101,
      ),
      CanvasFreshnessResult.stale,
    );
    expect(
      CanvasWriteFreshness.check(
        seenVersion: 100,
        baseVersion: 101,
        currentVersion: 101,
      ),
      CanvasFreshnessResult.fresh,
    );
    expect(
      CanvasWriteFreshness.check(
        seenVersion: 100,
        baseVersion: 101.0,
        currentVersion: 101,
      ),
      CanvasFreshnessResult.fresh,
    );
    expect(
      CanvasWriteFreshness.check(
        seenVersion: 100,
        baseVersion: 'abc',
        currentVersion: 101,
      ),
      CanvasFreshnessResult.invalidBaseVersion,
    );
    expect(
      CanvasWriteFreshness.messageFor(
        CanvasFreshnessResult.stale,
        nodeId: 'n1',
        canvasName: 'c1',
      ),
      contains('canvas/c1/nodes/n1'),
    );
    expect(
      CanvasWriteFreshness.messageFor(
        CanvasFreshnessResult.fresh,
        nodeId: 'n1',
        canvasName: 'c1',
      ),
      isNull,
    );
    expect(
      CanvasWriteFreshness.messageFor(
        CanvasFreshnessResult.invalidBaseVersion,
        nodeId: 'n1',
        canvasName: 'c1',
      ),
      contains('base_version'),
    );
  });

  test('tool receipt serializes summary and attaches failure receipts', () {
    const receipt = ToolReceipt(
      action: 'canvas.batch',
      status: ToolReceiptStatus.partial,
      target: 'canvas/c1',
      changed: ['n1', 'n2'],
      skipped: ['op[2]:duplicate'],
      failed: ['op[3]:stale_write'],
      message: 'done',
      undoHint: 'canvas.batch:run-1',
    );
    expect(receipt.ok, isTrue);
    final json = receipt.toJson();
    expect(json['action'], 'canvas.batch');
    expect(json['status'], 'partial');
    expect(json['ok'], isTrue);
    expect(json['changed_count'], 2);
    expect(json['skipped_count'], 1);
    expect(json['failed_count'], 1);
    expect(json['undo_hint'], 'canvas.batch:run-1');

    final attached = receipt.attachTo({'ok': true, 'id': 'n1'});
    expect(attached['ok'], isTrue);
    expect(attached['id'], 'n1');
    expect((attached['receipt'] as Map)['status'], 'partial');

    const failed = ToolReceipt(
      action: 'canvas.write',
      status: ToolReceiptStatus.failed,
      target: 'canvas/c1/nodes/n1',
    );
    expect(failed.ok, isFalse);

    final failure = attachFailureReceipt(
      {
        'ok': false,
        'error': 'stale',
        'error_code': 'conflict',
      },
      action: 'canvas.write',
      target: 'canvas/c1/nodes/n1',
      hint: 'Refresh first',
    );
    final failureReceipt = failure['receipt'] as Map<String, dynamic>;
    expect(failureReceipt['status'], 'failed');
    expect(failureReceipt['ok'], isFalse);
    expect(failureReceipt['failed'], ['conflict']);
    expect(failureReceipt['message'], 'stale');
    expect(failureReceipt['undo_hint'], 'Refresh first');

    // 已有回执时不重复覆盖。
    expect(
      attachFailureReceipt(
        failure,
        action: 'other',
        target: 'other',
      )['receipt'],
      failureReceipt,
    );
  });

  test('memory query terms and excerpt stay safe and bounded', () {
    expect(memoryQueryTerms('  A   ab  ab  c%d_  longerword  '), [
      'ab',
      'cd',
      'longerword',
    ]);
    expect(memoryQueryTerms('x  y'), isEmpty);
    expect(
      memoryQueryTerms(
        'alphaone alphatwo alphathree alphafour alphafive alphasix',
      ).length,
      5,
    );
    expect(memoryQueryTerms('a' * 50).single.length, 32);
    expect(memoryExcerpt('   ', const ['ab']), '');
    final long = 'x' * 200;
    expect(memoryExcerpt(long, const ['ab']).length, 161);
    final content = '${'前' * 60}关键词${'后' * 60}';
    final excerpt = memoryExcerpt(content, const ['关键词'], radius: 10);
    expect(excerpt, contains('关键词'));
    expect(excerpt.length, lessThan(40));
    expect(excerpt.startsWith('…'), isTrue);
    expect(excerpt.endsWith('…'), isTrue);
  });

  test('cross session memory search excludes current session and ranks hits', () async {
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    await db.aiChatMessageDao.upsertSessionMessages(
      messages: [
        AiChatMessagesCompanion.insert(
          id: 'm1',
          sessionId: 'other',
          role: 'user',
          content: const Value('悬疑 案件 诡异 密室'),
          createdAt: Value(DateTime.utc(2026, 12, 17, 10, 1)),
        ),
        AiChatMessagesCompanion.insert(
          id: 'm2',
          sessionId: 'other',
          role: 'assistant',
          content: const Value('只提到密室'),
          createdAt: Value(DateTime.utc(2026, 12, 17, 10, 2)),
        ),
        AiChatMessagesCompanion.insert(
          id: 'm3',
          sessionId: 'current',
          role: 'user',
          content: const Value('悬疑 案件 密室'),
          createdAt: Value(DateTime.utc(2026, 12, 17, 10, 3)),
        ),
        AiChatMessagesCompanion.insert(
          id: 'm4',
          sessionId: 'other',
          role: 'system',
          type: const Value('system_remind'),
          content: const Value('悬疑 案件 密室'),
        ),
        AiChatMessagesCompanion.insert(
          id: 'm5',
          sessionId: 'other',
          role: 'user',
          content: const Value('<system-remind>悬疑 案件</system-remind>'),
        ),
      ],
    );
    final hits = await searchCrossSessionMemory(
      db,
      '悬疑 案件 密室',
      currentSessionId: 'current',
    );
    expect(hits.map((hit) => hit.messageId).toList(), containsAll(['m1', 'm2']));
    expect(hits.any((hit) => hit.messageId == 'm3'), isFalse);
    expect(hits.any((hit) => hit.messageId == 'm4'), isFalse);
    expect(hits.any((hit) => hit.messageId == 'm5'), isFalse);
    final first = hits.first;
    expect(first.messageId, 'm1');
    expect(first.sessionId, 'other');
    expect(first.matchedTerms, 3);
    expect(first.excerpt, contains('密室'));
    expect(first.toJson()['session_id'], 'other');
    expect(await searchCrossSessionMemory(db, 'x y', currentSessionId: 'current'), isEmpty);
    expect(
      await searchCrossSessionMemory(
        db,
        '悬疑',
        currentSessionId: 'current',
        limit: 0,
      ),
      isEmpty,
    );
    final limited = await searchCrossSessionMemory(
      db,
      '悬疑',
      currentSessionId: 'current',
      limit: 1,
    );
    expect(limited.length, 1);
  });

  test('skill tool supports read-only library search without loading', () async {
    final searched = <String>[];
    var loaded = 0;
    final result = await handleAgentSkillTool(
      {'query': '推理'},
      (name) async {
        loaded++;
        return null;
      },
      skillSearcher: (query) async {
        searched.add(query);
        return [
          {'name': 'mystery', 'description': '写推理', 'snippet': '推理'},
        ];
      },
    );
    expect(result['ok'], isTrue);
    expect(result['type'], 'skill_search');
    expect(result['read_only'], isTrue);
    expect(searched, ['推理']);
    expect(loaded, 0);
    expect((result['results'] as List).single['name'], 'mystery');

    final notInitialized = await handleAgentSkillTool(
      {'query': '推理'},
      (name) async => null,
    );
    expect(notInitialized['ok'], isFalse);
    expect(notInitialized['error_code'], 'unavailable');

    final missing = await handleAgentSkillTool({'name': 'nope'}, null);
    expect(missing['ok'], isFalse);
    expect(missing['error_code'], 'unavailable');

    final notFound = await handleAgentSkillTool(
      {'name': 'nope'},
      (name) async => null,
      availableNames: const ['mystery'],
    );
    expect(notFound['ok'], isFalse);
    expect(notFound['error_code'], 'not_found');
    expect(notFound['available_agent_skill_names'], ['mystery']);

    final invalid = await handleAgentSkillTool({}, null);
    expect(invalid['ok'], isFalse);
    expect(invalid['error_code'], 'invalid_argument');
  });
}
