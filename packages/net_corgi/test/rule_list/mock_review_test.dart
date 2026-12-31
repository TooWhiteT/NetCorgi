import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

import 'exchange_support.dart';

/// 回归隐私变化、实际优先项、异步保存与仅标签变化四类页面问题。
void main() {
  for (final opened in [false, true]) {
    testWidgets('R02 展开前后撤销预览并丢弃正文，已展开 $opened', (tester) async {
      var allow = true;
      final transfer = FakeTransfer(single());
      final owner = await mountRules(
        tester,
        transfer,
        privacy: PrivacyConfig(
          allowPath: (_) {
            if (!allow && opened) throw StateError('synthetic-secret');
            return allow;
          },
        ),
      );
      await menu(tester);
      final title = find.text('File definition');
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      if (opened) {
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(find.byType(NetJsonViewer), findsOneWidget);
      }
      allow = false;
      if (opened) {
        owner.notifyPrivacyChanged();
      } else {
        await tester.tap(title);
      }
      await tester.pumpAndSettle();
      expect(find.byType(NetJsonViewer, skipOffstage: false), findsNothing);
      expect(find.byKey(const Key('mock-apply')), findsNothing);
      expect(find.textContaining('商品列表'), findsNothing);
      allow = true;
      await tester.pump();
      expect(find.byKey(const Key('mock-apply')), findsNothing);
      expect(owner.rules, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('R02 手建规则受请求专用键保护，普通响应不误伤，选址期间拒绝交付', (tester) async {
    var allow = true;
    final transfer = FakeTransfer();
    final owner = await mountRules(
      tester,
      transfer,
      privacy: PrivacyConfig(
        allowPath: (_) => allow,
        requestSensitiveKeys: {'internal'},
      ),
    );
    owner.add(
      Rule.mock(
        name: 'synthetic-secret',
        query: {
          'internal': ['synthetic-secret'],
        },
        host: 'api.example.test',
        scheme: 'https',
        port: 443,
        method: 'GET',
        path: '/secret-path',
      ),
    );
    final bytes = sample((rows) {
      rows.length = 1;
      rows.first['action']['body'] = {'internal': 'normal'};
    });
    await owner.applyMockImport(owner.previewMockImport(bytes));
    await tester.pumpAndSettle();
    expect(find.textContaining('synthetic-secret'), findsNothing);
    expect(find.textContaining('secret-path'), findsNothing);
    expect(find.textContaining('商品列表'), findsOneWidget);
    await menu(tester, 'mock-export');
    await tap(tester, 'mock-review');
    transfer.gate = Completer<void>();
    await tap(tester, 'mock-save');
    allow = false;
    owner.notifyPrivacyChanged();
    transfer.gate!.complete();
    await tester.pumpAndSettle();
    expect(transfer.output, isNull);
    expect(find.textContaining('商品列表'), findsNothing);
    expect(find.byKey(const Key('mock-copy')), findsNothing);
    expect(owner.rules, hasLength(2));
    expect(owner.records, isEmpty);
  });

  testWidgets('R02 恢复项和已打开的变更回执在策略收紧后立即隐藏', (tester) async {
    var allow = true;
    final storage = FakeStorage();
    final input = single();
    final controller = await mountRules(
      tester,
      FakeTransfer(input),
      storage: storage,
      privacy: PrivacyConfig(allowPath: (_) => allow),
    );
    await menu(tester);
    await tap(tester, 'mock-apply');
    await tap(tester, 'mock-changed');
    expect(find.textContaining('商品列表'), findsWidgets);
    allow = false;
    controller.notifyPrivacyChanged();
    await tester.pumpAndSettle();
    expect(find.text('No visible changes'), findsOneWidget);
    expect(find.textContaining('商品列表', skipOffstage: false), findsNothing);
    await back(tester);
    expect(storage.writes, 1);
    allow = true;
    final restored = await mountRules(
      tester,
      FakeTransfer(),
      storage: FakeStorage()..saved = storage.saved,
      privacy: PrivacyConfig(allowPath: (_) => allow),
    );
    expect(restored.rules, hasLength(1));
    expect(find.textContaining('商品列表'), findsOneWidget);
    allow = false;
    restored.notifyPrivacyChanged();
    await tester.pumpAndSettle();
    expect(find.textContaining('商品列表'), findsNothing);
    expect(find.textContaining('/products'), findsNothing);
    expect(restored.rules.single.hits, 0);
  });

  testWidgets('R02 补充导出副本时收紧策略，撤下由路径建议的键和确认按钮', (tester) async {
    var allow = true;
    final transfer = FakeTransfer();
    final owner = await mountRules(
      tester,
      transfer,
      privacy: PrivacyConfig(allowPath: (_) => allow),
    );
    owner.add(
      Rule.mock(
        host: 'api.example.test',
        method: 'GET',
        scheme: 'https',
        port: 443,
        path: '/private',
      ),
    );
    await tester.pumpAndSettle();
    await menu(tester, 'mock-export');
    await tap(tester, 'edit-rule-1');
    expect(find.text('mock.private.get'), findsOneWidget);
    allow = false;
    owner.notifyPrivacyChanged();
    await tester.pumpAndSettle();
    expect(find.text('mock.private.get', skipOffstage: false), findsNothing);
    expect(find.byKey(const Key('mock-option-confirm')), findsNothing);
    await back(tester);
    expect(find.byKey(const Key('mock-review')), findsNothing);
    expect(transfer.calls, 0);
  });

  for (final strict in [false, true]) {
    testWidgets('R04 整表最高优先项决定传输，严格模式 $strict', (tester) async {
      final owner = await mountRules(
        tester,
        FakeTransfer(single()),
        strict: strict,
      );
      owner.add(Rule.mock(path: '/products', priority: 20, times: 1));
      owner.add(
        Rule.rewrite(path: '/products', fields: {'x': 1}, priority: 10),
      );
      await tester.pumpAndSettle();
      await menu(tester);
      await tap(tester, 'enable-$success');
      await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
      await tester.pumpAndSettle();
      expect(find.textContaining('· Local'), findsOneWidget);
      expect(find.textContaining('Network request'), findsNothing);
      expect(find.textContaining('Blocked locally'), findsNothing);
      expect(owner.rules.first.hits, 0);
      await tap(tester, 'mock-confirm-conflicts');
      await tap(tester, 'mock-apply');
      final book = owner.engine!.book;
      expect(book.select('API', 'GET', uri)!.priority, 20);
      final second = book.preview('API', 'GET', uri, strictMock: strict);
      expect(second.kind, RuleKind.rewrite);
      expect(second.local, strict);
      owner.toggleRule(owner.rules[1].id, false);
      expect(book.select('API', 'GET', uri)!.priority, 0);
    });
  }

  for (final fail in [false, true]) {
    testWidgets('R07 覆盖页关闭后仅交付一次，保存失败 $fail', (tester) async {
      final storage = FakeStorage()
        ..gate = Completer<void>()
        ..failWrite = fail;
      final owner = await mountRules(
        tester,
        FakeTransfer(single()),
        storage: storage,
      );
      await menu(tester);
      await tap(tester, 'mock-apply');
      final context = tester.element(find.text('Submitted. Saving…'));
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('cover')),
        ),
      );
      await tester.pumpAndSettle();
      storage.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('cover'), findsOneWidget);
      await back(tester);
      expect(find.text('Review import'), findsNothing);
      expect(find.byKey(const Key('mock-changed')), findsOneWidget);
      expect(storage.writes, 1);
      if (fail) {
        storage.failWrite = false;
        await tap(tester, 'retry-rules');
        expect(storage.writes, 2);
      }
      expect(owner.storageStatus, RuleStorageStatus.saved);
      expect(owner.rules.single.id, 'rule-1');
    });
  }

  testWidgets('R07 保存期间同一控制器停用再启用，不向新页面投递旧结果', (tester) async {
    final storage = FakeStorage()..gate = Completer<void>();
    final owner = await mountRules(
      tester,
      FakeTransfer(single()),
      storage: storage,
    );
    await menu(tester);
    await tap(tester, 'mock-apply');
    expect(find.text('Submitted. Saving…'), findsOneWidget);
    owner.setEnabled(false);
    owner.setEnabled(true);
    await tester.pumpAndSettle();
    storage.gate!.complete();
    await tester.pumpAndSettle();
    expect(storage.writes, 1);
    expect(storage.saved!.rules, hasLength(1));
    expect(owner.rules, hasLength(1));
    expect(find.text('Submitted. Saving…'), findsNothing);
    expect(find.byKey(const Key('mock-changed')), findsNothing);
    expect(find.byKey(const Key('mock-more')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R09 仅改场景标签，显示新旧定义并与导出副本一致', (tester) async {
    final transfer = FakeTransfer(single());
    final owner = await mountRules(tester, transfer);
    await owner.applyMockImport(owner.previewMockImport(single()));
    owner.engine!.book.select('API', 'GET', uri);
    owner.toggleRule(owner.rules.single.id, false);
    final doc = jsonDecode(utf8.decode(single())) as Map;
    doc.remove('source');
    doc['rules'][0]['scenario'] = 'fresh';
    transfer.input = utf8.encode(jsonEncode(doc));
    await tester.pumpAndSettle();
    await menu(tester);
    expect(find.text('商品列表联调'), findsOneWidget);
    expect(find.text('Source · Unspecified'), findsOneWidget);
    expect(find.textContaining('success → fresh'), findsOneWidget);
    await tap(tester, 'include-$success');
    await tap(tester, 'mock-apply');
    expect(owner.rules.single.hits, 1);
    expect(owner.rules.single.enabled, isFalse);
    expect(owner.rules.single.scenario, 'fresh');
    await menu(tester, 'mock-export');
    await tap(tester, 'mock-review');
    await tester.tap(find.text('Review copy'));
    await tester.pumpAndSettle();
    expect(find.text('Scenario · fresh'), findsOneWidget);
    await tap(tester, 'mock-copy');
    expect(
      const MockExchange().decode(transfer.output!).rules.single.scenario,
      'fresh',
    );
  });
}
