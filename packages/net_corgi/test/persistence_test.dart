import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 可控制提交顺序和异常的测试存储。
final class _Storage implements RuleStorage {
  /// 上次提交的快照。
  RuleArchive? saved;

  /// 是否拒绝读取。
  bool failRead = false;

  /// 是否拒绝写入。
  bool failWrite = false;

  /// 用于暂停一次提交。
  Completer<void>? blocker;

  /// 检查关闭前的操作顺序。
  final calls = <String>[];

  /// 返回上次提交的快照。
  @override
  Future<RuleArchive?> read() async {
    calls.add('read');
    if (failRead) throw const FormatException();
    return saved;
  }

  /// 等待测试控制的提交时机。
  @override
  Future<void> write(RuleArchive archive) async {
    calls.add('write');
    await blocker?.future;
    if (failWrite) throw StateError('模拟写入失败');
    saved = archive;
  }

  /// 删除持久化内容。
  @override
  Future<void> clear() async {
    calls.add('clear');
    saved = null;
  }

  /// 记录释放时机。
  @override
  Future<void> close() async => calls.add('close');
}

/// 检查自动保存与实例状态、错误、页面的关系。
void main() {
  test('等待当前提交不受后续新请求阻塞，下一批独立确认', () async {
    final first = Completer<void>();
    final second = Completer<void>();
    final storage = _Storage()..blocker = first;
    final owner = await NetCorgiController.createPersistent(storage: storage);
    owner.add(Rule.mock());
    final saved = owner.flushRules();
    await Future<void>.delayed(Duration.zero);
    storage.blocker = second;
    owner.disableMock();
    first.complete();
    expect(await saved, isTrue);
    expect(storage.saved!.enabled, isTrue);
    expect(owner.storageStatus, RuleStorageStatus.saving);
    second.complete();
    expect(await owner.close(), isTrue);
    expect(storage.saved!.enabled, isFalse);
  });

  test('关闭时等待最后一份快照，释放内存不产生清空写入', () async {
    final storage = _Storage()..blocker = Completer();
    final owner = await NetCorgiController.createPersistent(storage: storage);
    final first = owner.add(Rule.mock(name: 'A'))!;
    await Future<void>.delayed(Duration.zero);
    final copy = owner.duplicateRule(first.id)!;
    owner.moveRule(1, 0);
    owner.toggleRule(copy.id, false);
    owner.disableMock();
    owner.clearRecords();
    final done = owner.close();
    expect(owner.active, isFalse);
    expect(storage.calls, ['read', 'write']);
    storage.blocker!.complete();
    expect(await done, isTrue);
    expect(storage.calls, ['read', 'write', 'write', 'close']);
    final restarted = await NetCorgiController.createPersistent(
      storage: storage,
    );
    expect(restarted.mockEnabled, isFalse);
    expect(restarted.rules.map((rule) => rule.id), [copy.id, first.id]);
    expect(restarted.rules.first.enabled, isFalse);
    restarted.setEnabled(false);
    restarted.setEnabled(true);
    expect(restarted.rules.length, 2);
    restarted.removeRule(first.id);
    expect(await restarted.flushRules(), isTrue);
    expect(storage.saved!.rules.single.id, copy.id);
    restarted.clearRules();
    await restarted.close();
    expect(storage.saved!.rules, isEmpty);
  });

  test('撤回等待在写事务并删除存档，重复释放不重新写入', () async {
    final storage = _Storage()..blocker = Completer();
    final owner = await NetCorgiController.createPersistent(storage: storage);
    owner.add(Rule.mock());
    await Future<void>.delayed(Duration.zero);
    owner.disableMock();
    final done = owner.close(clearStorage: true);
    storage.blocker!.complete();
    expect(await done, isTrue);
    owner.dispose();
    expect(storage.calls, ['read', 'write', 'clear', 'close']);
    expect(storage.saved, isNull);
  });

  test('被禁用时不触碰存储，读取失败保留旧存档，撤回仍能清理', () async {
    final storage = _Storage()..failRead = true;
    final disabled = await NetCorgiController.createPersistent(
      storage: storage,
      config: const NetCorgiConfig(enabled: false),
    );
    disabled.dispose();
    expect(storage.calls, isEmpty);
    final owner = await NetCorgiController.createPersistent(storage: storage);
    expect(owner.storageStatus, RuleStorageStatus.unavailable);
    owner.add(Rule.mock());
    expect(owner.rules, hasLength(1));
    expect(await owner.flushRules(), isFalse);
    expect(storage.calls, ['read']);
    expect(await owner.close(clearStorage: true), isTrue);
    expect(storage.calls, ['read', 'clear', 'close']);
  });

  testWidgets('保存失败和临时规则在面板提示，重试成功后仅保留可写的定义', (tester) async {
    final storage = _Storage()..failWrite = true;
    final owner = await NetCorgiController.createPersistent(storage: storage);
    addTearDown(owner.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NetMockRuleList(controller: owner)),
      ),
    );
    owner.add(Rule.mock());
    owner.add(Rule.rewrite(onResponse: (value) => value));
    expect(await owner.flushRules(), isFalse);
    await tester.pumpAndSettle();
    expect(find.textContaining('Save failed'), findsOneWidget);
    storage.failWrite = false;
    expect(await owner.flushRules(), isTrue);
    await tester.pumpAndSettle();
    expect(find.textContaining('temporary'), findsOneWidget);
    expect(storage.saved!.rules.single.kind, RuleKind.mock);
  });
}
