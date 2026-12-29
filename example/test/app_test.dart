import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/main.dart';
import 'package:net_corgi_example/products_adapter.dart';

/// 在无浮层时通过公共入口操作规则，独立验证业务结果与传输计数。
void main() {
  tearDown(NetCorgi.dispose);

  testWidgets('实施文档中的一次性空列表无需携带服务端版本', (tester) async {
    final adapter = ProductsAdapter();
    NetCorgi.mock(
      method: 'GET',
      host: 'api.example.test',
      path: '/products',
      statusCode: 200,
      delay: const Duration(milliseconds: 300),
      body: {
        'data': {'items': []},
      },
      times: 1,
    );
    await tester.pumpWidget(NetCorgiExample(adapter: adapter));
    await tester.pumpAndSettle();
    expect(find.text('暂无商品'), findsOneWidget);
    expect(find.text('版本 —'), findsOneWidget);
    expect(NetCorgi.records.single.local, isTrue);
    expect(NetCorgi.rules.single.hits, 1);
    expect(adapter.calls, 0);
    await tester.tap(find.byKey(const Key('refresh')));
    await tester.pumpAndSettle();
    expect(find.text('版本 1'), findsOneWidget);
    expect(NetCorgi.records.first.local, isFalse);
    expect(adapter.calls, 1);
  });

  testWidgets('离线商品页按五步验证一次性模拟和持续改价', (tester) async {
    final adapter = ProductsAdapter();
    await tester.pumpWidget(
      NetCorgiExample(adapter: adapter, showInspector: false),
    );
    await tester.pumpAndSettle();

    /// 每次刷新均在页面触发，避免直接绕过模型调用 Dio。
    Future<RequestRecord> refresh(int expected) async {
      await tester.tap(find.byKey(const ValueKey('refresh')));
      await tester.pumpAndSettle();
      expect(adapter.calls, expected);
      expect(find.text('累计传输 $expected 次'), findsOneWidget);
      return NetCorgi.records.first;
    }

    expect(find.text('NetCorgi'), findsOneWidget);
    expect(find.text('蓝色杯子'), findsOneWidget);
    expect(find.text('¥39'), findsOneWidget);
    expect(find.text('版本 1'), findsOneWidget);
    expect(adapter.calls, 1);
    expect(NetCorgi.records.single.local, isFalse);
    expect(NetCorgi.records.single.client, 'API');
    NetCorgi.mock(
      host: 'api.example.test',
      method: 'GET',
      path: '/products',
      times: 1,
      body: {
        'revision': 1,
        'data': {'items': []},
      },
    );
    expect((await refresh(1)).local, isTrue);
    expect(find.text('暂无商品'), findsOneWidget);
    expect(NetCorgi.rules.single.hits, 1);
    expect((await refresh(2)).result, isNull);
    expect(find.text('版本 2'), findsOneWidget);
    expect(find.text('蓝色杯子'), findsOneWidget);
    NetCorgi.rewrite(
      host: 'api.example.test',
      method: 'GET',
      path: '/products',
      fields: {'data.items[0].price': 19},
    );
    final changed = await refresh(3);
    expect(changed.result?.success, isTrue);
    expect(changed.original?.body.toString(), contains('price: 39'));
    expect(changed.delivered?.body.toString(), contains('price: 19'));
    expect(find.text('¥19'), findsOneWidget);
    expect(find.text('版本 3'), findsOneWidget);
    NetCorgi.disableMock();
    expect((await refresh(4)).result, isNull);
    expect(find.text('¥39'), findsOneWidget);
    expect(find.text('版本 4'), findsOneWidget);
    expect(NetCorgi.records, hasLength(5));
    expect(NetCorgi.rules.last.hits, 1);
  });
}
