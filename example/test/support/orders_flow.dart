import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/products_adapter.dart';

/// 在同一严格模式实例导入 Skill 原始输出 [orders] 和改价后的 [updated]。
Future<void> ordersFlow(List<int> orders, List<int> updated) async {
  final client = NetCorgi.create(
    config: const NetCorgiConfig(strictMock: true),
  );
  final owner = client.controller;
  // 复用离线适配器，它对任何地址都独立计次，意外放行也不接触外网。
  final adapter = ProductsAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test/api/'))
    ..httpClientAdapter = adapter
    ..interceptors.add(client.interceptor(name: 'API'));

  /// 用稳定身份定位，避免仅按行号断言命中。
  Rule rule(String suffix) =>
      client.rules.singleWhere((r) => r.externalKey == 'shop.orders.$suffix');

  /// 核对实际交付、检查器记录及底层传输次数。
  Future<void> request(String path, String suffix, Object expected) async {
    final response = await dio.get<Object>(path);
    expect(response.statusCode, 200);
    expect(response.data, expected);
    expect(client.records.first.local, isTrue);
    expect(client.records.first.result!.id, rule(suffix).id);
    expect(adapter.calls, 0);
  }

  /// 列表与每一条详情必须同时返回相同的整数分和业务 ID。
  Future<void> verifyPrices(int first) async {
    final rows = [
      {'id': 10001, 'amount': first},
      {'id': 10002, 'amount': 6900},
    ];
    await request('orders', 'list.success', {'items': rows, 'total': 2});
    for (final row in rows) {
      final id = row['id'];
      await request('orders/$id', 'detail.$id.success', row);
    }
  }

  try {
    final initial = owner.previewMockImport(orders);
    expect(initial.summary.added, 5);
    expect(initial.conflictCount, 0);
    expect(
      (await owner.applyMockImport(initial)).status,
      MockImportStatus.memory,
    );
    expect(client.rules.map((r) => r.enabled), [
      true,
      true,
      true,
      false,
      false,
    ]);
    expect(client.records, isEmpty);
    final localName = rule('detail.10002.success').name;
    final captured = const MockExchange()
        .decode(orders)
        .rules[2]
        .definition
        .name;
    expect(localName, captured);
    await verifyPrices(19900);

    await expectLater(
      dio.get<Object>('orders/10003'),
      throwsA(isA<DioException>().having((e) => e.error, '严格模式', 'unmatched')),
    );
    expect(client.records.first.local, isTrue);
    expect(client.records.first.error, NetError.local);
    expect(client.records.first.result, isNull);
    expect(adapter.calls, 0);

    owner.toggleRule(rule('list.empty').id, true);
    await request('orders', 'list.empty', {'items': [], 'total': 0});
    owner.toggleRule(rule('list.empty').id, false);
    owner.toggleRule(rule('list.timeout').id, true);
    await expectLater(
      dio.get<Object>('orders'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          '本地超时',
          DioExceptionType.receiveTimeout,
        ),
      ),
    );
    expect(client.records.first.local, isTrue);
    expect(client.records.first.error, NetError.timeout);
    expect(client.records.first.result!.id, rule('list.timeout').id);
    owner.toggleRule(rule('list.timeout').id, false);

    final manual = client.mock(path: '/api/manual', body: {'kept': true})!;
    final before = client.rules;
    final replay = await owner.applyMockImport(owner.previewMockImport(orders));
    expect(replay.result!.unchanged, 5);
    expect(replay.committed, isFalse);
    expect(client.rules, before);

    final delta = owner.previewMockImport(updated);
    expect(delta.summary.skipped, 2);
    expect(delta.summary.changes, 0);
    final revised = delta.revise({
      'shop.orders.list.success': const MockImportChoice(selected: true),
      'shop.orders.detail.10001.success': const MockImportChoice(
        selected: true,
      ),
    });
    final outcome = await owner.applyMockImport(revised);
    expect(outcome.result!.changedIds, [before[0].id, before[1].id]);
    expect(outcome.result!.updated, 2);
    expect(outcome.result!.unchanged, 3);
    expect(client.rules.map((r) => r.hits), before.map((r) => r.hits));
    expect(client.rules.skip(2), before.skip(2));
    expect(client.rules.last, same(manual));
    expect(client.records, hasLength(6));
    expect(rule('detail.10002.success').name, captured);
    expect(
      const MockExchange().decode(updated).rules[2].definition.name,
      captured,
    );
    await verifyPrices(21900);
    expect(client.rules, hasLength(6));
    expect(client.records, hasLength(9));
    expect(adapter.calls, 0);
    debugPrint(
      'NC_M5_ORDERS added=5 enabled=3 details=2 unmatched=10003 '
      'empty=true timeout=true unchanged=5 updated=2 manual=1 transfers=0 '
      'reviewName=${localName == "手改 10002"}',
    );
  } finally {
    dio.close(force: true);
    await client.close();
  }
}
