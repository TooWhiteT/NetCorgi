import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/main.dart';
import 'package:net_corgi_example/products_adapter.dart';

/// 在桌面组件测试和移动端复用真实页面手势，同一套断言检查三方结果。
Future<void> productsFlow(WidgetTester tester) async {
  final adapter = ProductsAdapter();
  await tester.pumpWidget(NetCorgiExample(adapter: adapter));
  await tester.pumpAndSettle();

  /// 只滚动到当前不可点击的控件，不改变已经可见的分页位置。
  Future<void> tap(String key) async {
    final target = find.byKey(Key(key));
    expect(target, findsOneWidget, reason: key);
    if (target.hitTestable().evaluate().isEmpty) {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// 通过面板内部返回处理恢复上一级。
  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  /// 从当前最新响应编辑草稿。仅更改空列表或价格，其他动态字段应保留。
  Future<void> edit({required bool rewrite}) async {
    final before = adapter.calls;
    await tap('nc-open');
    await tap('request-${NetCorgi.records.first.id}');
    await tap('response-tab');
    await tap('edit-response');
    final field = find.byKey(const Key('nc-editor-json'));
    final draft =
        jsonDecode(tester.widget<TextField>(field).controller!.text) as Map;
    if (rewrite) {
      draft['data']['items'][0]['price'] = 19;
    } else {
      draft['data']['items'] = [];
    }
    await tester.enterText(field, jsonEncode(draft));
    await tester.pumpAndSettle();
    await tap('nc-editor-save');
    await tap(rewrite ? 'nc-editor-rewrite' : 'nc-editor-mock');
    await tap(rewrite ? 'nc-editor-always' : 'nc-editor-once');
    await tap('nc-editor-confirm');
    expect(
      NetCorgi.rules.last.kind,
      rewrite ? RuleKind.rewrite : RuleKind.mock,
    );
    expect(NetCorgi.rules.last.client, 'API');
    expect(NetCorgi.rules.last.port, 443);
    expect(adapter.calls, before);
    await back();
    await tap('nc-close');
  }

  expect(adapter.calls, 1);
  expect(find.text('蓝色杯子'), findsOneWidget);
  expect(find.text('版本 1'), findsOneWidget);
  expect(find.text('¥39'), findsOneWidget);
  await edit(rewrite: false);
  await tap('refresh');
  expect(find.text('暂无商品'), findsOneWidget);
  expect(NetCorgi.records.first.local, isTrue);
  expect(NetCorgi.rules.single.hits, 1);
  expect(adapter.calls, 1);
  await tap('refresh');
  expect(find.text('版本 2'), findsOneWidget);
  expect(adapter.calls, 2);
  await edit(rewrite: true);
  await tap('refresh');
  expect(find.text('¥19'), findsOneWidget);
  expect(find.text('版本 3'), findsOneWidget);
  expect(adapter.calls, 3);
  final record = NetCorgi.records.first;
  expect(record.local, isFalse);
  expect(record.original!.body.toString(), contains('price: 39'));
  expect(record.delivered!.body.toString(), contains('price: 19'));
  expect(NetCorgi.rules.last.hits, 1);
  await tap('nc-open');
  await tap('nc-rules');
  await tap('toggle-${NetCorgi.rules.last.id}');
  await tap('nc-close');
  await tap('refresh');
  expect(find.text('版本 4'), findsOneWidget);
  expect(find.text('¥39'), findsOneWidget);
  expect(adapter.calls, 4);
  expect(NetCorgi.records, hasLength(5));
  expect(NetCorgi.records.first.result, isNull);

  // 验证编辑器中的返回动作只丢弃草稿，不重发请求或退出宿主。
  await tap('nc-open');
  await tap('request-5');
  await tap('response-tab');
  await tap('edit-response');
  await back();
  expect(find.byKey(const Key('edit-response')), findsOneWidget);
  await back();
  expect(find.byKey(const Key('nc-close')), findsOneWidget);
  await back();
  expect(find.text('版本 4'), findsOneWidget);
  expect(adapter.calls, 4);
  await tester.pumpWidget(const SizedBox.shrink());
  NetCorgi.dispose();
}
