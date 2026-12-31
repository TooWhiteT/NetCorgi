import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

import 'exchange_support.dart';

/// 使用嵌入组件的公开入口核对导入、取消、过期和持久化反馈。
void main() {
  testWidgets('禁用时没有交换入口，不能触发平台操作', (tester) async {
    final transfer = FakeTransfer(sample());
    await mountRules(tester, transfer, enabled: false);
    expect(find.byKey(const Key('mock-more')), findsNothing);
    expect(transfer.calls, 0);
  });

  testWidgets('J01 取消、平台异常、非法末项和剪贴板超限只展示安全位置', (tester) async {
    final transfer = FakeTransfer();
    final storage = FakeStorage();
    final owner = await mountRules(tester, transfer, storage: storage);
    await menu(tester);
    expect(owner.rules, isEmpty);
    transfer.fail = true;
    await menu(tester);
    expect(find.text('Cannot import mocks'), findsOneWidget);
    expect(find.textContaining('synthetic-secret'), findsNothing);
    await back(tester);
    transfer.fail = false;
    transfer.input = sample((rows) {
      rows.last['action'] = {
        'type': 'mock',
        'statusCode': 200,
        'body': {'token': 'synthetic-secret'},
      };
    });
    await menu(tester);
    expect(find.textContaining('/rules/2/action/body'), findsOneWidget);
    expect(find.textContaining('synthetic-secret'), findsNothing);
    expect(find.textContaining('token'), findsNothing);
    await back(tester);
    transfer.text = '商' * 90000;
    await menu(tester, 'mock-paste');
    expect(find.textContaining('256 KiB'), findsOneWidget);
    await back(tester);
    expect(owner.rules, isEmpty);
    expect(storage.writes, 0);
    expect(owner.add(Rule.mock())!.id, 'rule-1');
  });

  testWidgets('敏感输入和平台异常均不进入调试日志，返回后不保留正文查看器', (tester) async {
    final transfer = FakeTransfer(
      sample((rows) {
        rows.first['action']['body'] = {'token': 'synthetic-secret'};
      }),
    );
    final owner = await mountRules(tester, transfer);
    final messages = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };
    try {
      await menu(tester);
      await back(tester);
      transfer.fail = true;
      await menu(tester);
      await back(tester);
    } finally {
      debugPrint = original;
    }
    expect(messages.join(), isNot(contains('synthetic-secret')));
    expect(owner.rules, isEmpty);
    transfer.fail = false;
    transfer.input = single();
    await menu(tester);
    expect(find.byType(NetJsonViewer), findsNothing);
    final definition = find.text('File definition');
    await tester.ensureVisible(definition);
    await tester.tap(definition);
    await tester.pumpAndSettle();
    expect(find.byType(NetJsonViewer), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-body')), findsNothing);
    await back(tester);
    expect(find.byType(NetJsonViewer, skipOffstage: false), findsNothing);
  });

  testWidgets('I03 超限可调整，取消保留序号，连点只提交一次，无增量不再写库', (tester) async {
    final transfer = FakeTransfer(sample());
    final storage = FakeStorage();
    final owner = await mountRules(tester, transfer, storage: storage, max: 2);
    await menu(tester);
    expect(canTap(tester), isFalse);
    await tap(tester, 'include-$success');
    expect(canTap(tester), isTrue);
    await back(tester);
    expect(owner.rules, isEmpty);
    expect(storage.writes, 0);
    transfer.input = single();
    await menu(tester);
    final submit = tester
        .widget<FilledButton>(find.byKey(const Key('mock-apply')))
        .onPressed!;
    submit();
    submit();
    await tester.pumpAndSettle();
    expect(storage.writes, 1);
    expect(owner.rules.single.id, 'rule-1');
    await tap(tester, 'mock-changed');
    expect(find.byType(SwitchListTile), findsOneWidget);
    await back(tester);
    await menu(tester);
    expect(find.text('Done'), findsOneWidget);
    await tap(tester, 'mock-apply');
    expect(storage.writes, 1);
  });

  testWidgets('第 3.3 节增量，旧价更新与新增超时合计两项，保留六次命中', (tester) async {
    final transfer = FakeTransfer(sample());
    final owner = await mountRules(tester, transfer);
    final before = sample((rows) {
      rows.removeLast();
      rows.first['action']['body']['data']['items'][0]['price'] = 29;
    });
    await owner.applyMockImport(owner.previewMockImport(before));
    owner.add(Rule.mock(path: '/different'));
    for (var i = 0; i < 6; i++) {
      owner.engine!.book.select('API', 'GET', uri);
    }
    owner.toggleRule(owner.rules[1].id, true);
    owner.engine!.book.select('API', 'GET', uri);
    await tester.pumpAndSettle();
    await menu(tester);
    expect(find.text('Import 1'), findsOneWidget);
    await tap(tester, 'include-$success');
    expect(find.text('Import 2'), findsOneWidget);
    expect(
      find.textContaining('Add 1 · Update 1 · Unchanged 1 · Skip 0'),
      findsOneWidget,
    );
    await tap(tester, 'mock-apply');
    expect(owner.rules, hasLength(4));
    expect(owner.rules.first.hits, 6);
    expect(owner.rules.first.body.toString(), contains('19'));
    expect(owner.rules[1].remaining, 0);
  });

  testWidgets('范围与耗尽确认互相独立，重叠项不重复计数，选择变化撤销确认', (tester) async {
    final transfer = FakeTransfer(single());
    final owner = await mountRules(tester, transfer);
    await owner.applyMockImport(
      owner.previewMockImport(
        sample((rows) {
          rows.length = 1;
          rows.first['times'] = 1;
          rows.first['match']['path'] = '/old';
        }),
      ),
    );
    owner.engine!.book.select('API', 'GET', uri.replace(path: '/old'));
    owner.add(Rule.rewrite(path: '/products', fields: {'x': 1}, priority: 10));
    await tester.pumpAndSettle();
    await menu(tester);
    await tap(tester, 'include-$success');
    expect(find.text('Import 1'), findsOneWidget);
    expect(find.textContaining('Network request'), findsOneWidget);
    await tap(tester, 'mock-confirm-conflicts');
    expect(canTap(tester), isFalse);
    await tap(tester, 'scope-$success');
    await tap(tester, 'resume-$success');
    expect(canTap(tester), isFalse);
    await tap(tester, 'mock-confirm-conflicts');
    expect(canTap(tester), isTrue);
    await tap(tester, 'mock-apply');
    expect(owner.rules.first.path, '/products');
    expect(owner.rules.first.hits, 1);
    expect(owner.rules.first.times, isNull);
  });

  testWidgets('U01 英文暗色大字体窄屏反复返回，调整导入后开关不改变勾选数', (tester) async {
    final transfer = FakeTransfer(single())..text = utf8.decode(single());
    final owner = await mountRules(tester, transfer, dark: true, narrow: true);
    for (var i = 0; i < 3; i++) {
      await menu(tester, 'mock-paste');
      expect(find.text('Import 1'), findsOneWidget);
      await back(tester);
    }
    expect(owner.rules, isEmpty);
    await menu(tester);
    await tap(tester, 'enable-$success');
    expect(find.text('Import 1'), findsOneWidget);
    await tap(tester, 'mock-apply');
    expect(owner.rules.single.enabled, isFalse);
    expect(find.text('This session only'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('嵌入列表切换实例时关闭原预览，继续导入只写入新表', (tester) async {
    final first = await mountRules(tester, FakeTransfer(single()));
    await menu(tester);
    expect(canTap(tester), isTrue);
    final second = await mountRules(tester, FakeTransfer(sample()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mock-apply')), findsNothing);
    await menu(tester);
    await tap(tester, 'mock-apply');
    expect(first.rules, isEmpty);
    expect(second.rules, hasLength(3));
  });

  testWidgets('迟到的选择器和粘贴回调不会污染重建或卸载后的目标', (tester) async {
    final transfer = FakeTransfer(sample())
      ..text = utf8.decode(single())
      ..gate = Completer<void>();
    final owner = await mountRules(tester, transfer);
    await menu(tester);
    owner.setEnabled(false);
    owner.setEnabled(true);
    transfer.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Review import'), findsNothing);
    transfer.gate = Completer<void>();
    await menu(tester, 'mock-paste');
    await tester.pumpWidget(const SizedBox.shrink());
    transfer.gate!.complete();
    await tester.pumpAndSettle();
    expect(transfer.calls, 2);
    expect(owner.rules, isEmpty);
  });

  testWidgets('保存中返回仍保留变更，失败后只重试当前快照，暂停状态保留', (tester) async {
    final transfer = FakeTransfer(single());
    final storage = FakeStorage();
    final owner = await mountRules(tester, transfer, storage: storage);
    owner.disableMock();
    await owner.flushRules();
    storage.gate = Completer<void>();
    storage.failWrite = true;
    await menu(tester);
    await tap(tester, 'mock-apply');
    expect(find.text('Submitted. Saving…'), findsOneWidget);
    expect(owner.rules, hasLength(1));
    await back(tester);
    storage.gate!.complete();
    await tester.pumpAndSettle();
    storage.failWrite = false;
    await tap(tester, 'retry-rules');
    expect(owner.storageStatus, RuleStorageStatus.saved);
    expect(storage.saved!.rules.single.id, 'rule-1');
    expect(storage.saved!.enabled, isFalse);
    expect(owner.rules, hasLength(1));
  });

  testWidgets('读库失败禁写，仍能在暂停时导入内存', (tester) async {
    final storage = FakeStorage()..failRead = true;
    final owner = await mountRules(
      tester,
      FakeTransfer(single()),
      storage: storage,
    );
    owner.disableMock();
    await menu(tester);
    await tap(tester, 'mock-apply');
    expect(find.textContaining('Cannot read storage'), findsOneWidget);
    expect(find.textContaining('still paused'), findsOneWidget);
    expect(storage.writes, 0);
  });
}
