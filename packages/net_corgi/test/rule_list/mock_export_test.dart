import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

import 'exchange_support.dart';

/// 验证保存前复核、撤销与排除，同时断言回验文件和未变动的本机状态。
void main() {
  testWidgets('E01 隐私和不兼容项仅显示原因，取消勾选不进入剪贴板', (tester) async {
    final transfer = FakeTransfer();
    final owner = await mountRules(tester, transfer);
    await owner.applyMockImport(owner.previewMockImport(sample()));
    owner.add(
      Rule.mock(name: 'synthetic-secret', body: {'token': 'synthetic-secret'}),
    );
    owner.add(Rule.rewrite(name: 'synthetic-secret', fields: {'price': 0}));
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    expect(transfer.calls, 0);
    expect(find.textContaining('3 ready · 2 excluded'), findsOneWidget);
    await tap(tester, 'export-rule-2');
    await tap(tester, 'mock-review');
    expect(find.textContaining('2 ready · 2 excluded'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(find.textContaining('synthetic-secret'), findsNothing);
    expect(find.textContaining('Excluded.'), findsWidgets);
    await tap(tester, 'mock-copy');
    final text = utf8.decode(transfer.output!);
    expect(text, isNot(contains('synthetic-secret')));
    expect(text, isNot(contains('token')));
    final rules = const MockExchange().decode(transfer.output!).rules;
    expect(rules.map((r) => r.key), [success, 'demo.products.list.timeout']);
    expect(owner.rules, hasLength(5));
  });

  testWidgets('E03 保存选址期间首次命中，旧字节未交付，重新预览的副本关闭', (tester) async {
    final transfer = FakeTransfer()..gate = Completer<void>();
    final owner = await mountRules(tester, transfer);
    await owner.applyMockImport(owner.previewMockImport(single(times: 1)));
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-save');
    owner.engine!.book.select('API', 'GET', uri);
    transfer.gate!.complete();
    await tester.pumpAndSettle();
    expect(transfer.output, isNull);
    expect(find.textContaining('usage or inspector'), findsOneWidget);
    expect(find.textContaining('· Off'), findsOneWidget);
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-save');
    final draft = const MockExchange().decode(transfer.output!).rules.single;
    expect(draft.enabled, isFalse);
    expect(draft.definition.times, 1);
    expect(owner.rules.single.remaining, 0);
    expect(owner.rules.single.enabled, isTrue);
  });

  testWidgets('补齐端口和候选键只作用于副本，大字体窄屏可完成分享', (tester) async {
    final transfer = FakeTransfer();
    final owner = await mountRules(tester, transfer, dark: true, narrow: true);
    owner.add(
      Rule.mock(
        host: 'api.example.test',
        method: 'GET',
        scheme: 'https',
        path: '/manual',
      ),
    );
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    expect(canTap(tester, 'mock-review'), isFalse);
    await tap(tester, 'edit-rule-1');
    await tester.enterText(find.byKey(const Key('mock-option-port')), '443');
    await tap(tester, 'mock-option-confirm');
    await tap(tester, 'edit-rule-1');
    await tester.enterText(
      find.byKey(const Key('mock-option-key')),
      'demo.manual',
    );
    await tap(tester, 'mock-option-confirm');
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-save');
    final draft = const MockExchange().decode(transfer.output!).rules.single;
    expect(draft.key, 'demo.manual');
    expect(draft.definition.port, 443);
    expect(owner.rules.single.port, isNull);
    expect(owner.rules.single.externalKey, isNull);
  });

  testWidgets('取消不消费计划，写入失败无成功提示，未确认时仅报告已交给系统', (tester) async {
    final transfer = FakeTransfer()..result = MockSaveStatus.cancelled;
    final owner = await mountRules(tester, transfer);
    await owner.applyMockImport(owner.previewMockImport(single()));
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-save');
    expect(find.text('Mock file created'), findsNothing);
    transfer.result = MockSaveStatus.handedOff;
    transfer.fail = true;
    await tap(tester, 'mock-save');
    expect(find.text('Mock file created'), findsNothing);
    expect(find.textContaining('synthetic-secret'), findsNothing);
    expect(transfer.output, isNull);
    transfer.fail = false;
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-save');
    expect(find.text('Handed to the system'), findsOneWidget);
    expect(find.text('Mock file created'), findsNothing);
  });

  testWidgets('剪贴板输出过大时仍能另存文件，未调用系统复制', (tester) async {
    final transfer = FakeTransfer();
    final owner = await mountRules(tester, transfer);
    final bytes = sample((rows) {
      rows.length = 1;
      rows.first['action']['body'] = '商' * 90000;
    });
    await owner.applyMockImport(owner.previewMockImport(bytes));
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-copy');
    expect(find.textContaining('256 KiB'), findsOneWidget);
    expect(transfer.calls, 0);
    await tap(tester, 'mock-save');
    expect(
      transfer.output!.length,
      greaterThan(MockExchange.maxClipboardBytes),
    );
  });

  testWidgets('保存位置迟到，返回、停用再启用后不生成输出', (tester) async {
    final transfer = FakeTransfer()..gate = Completer<void>();
    final owner = await mountRules(tester, transfer);
    await owner.applyMockImport(owner.previewMockImport(single()));
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    await tap(tester, 'mock-review');
    await tap(tester, 'mock-save');
    await back(tester);
    owner.setEnabled(false);
    owner.setEnabled(true);
    transfer.gate!.complete();
    await tester.pumpAndSettle();
    expect(transfer.output, isNull);
    expect(find.text('Mock file created'), findsNothing);
    expect(owner.rules, isEmpty);
  });
}
