import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/products_adapter.dart';
import 'package:net_corgi_example/products_model.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 取共享样本的成功项，改为三次，用于真实的扣次、重启与分享流程。
List<int> _limited(List<int> bytes) {
  final file = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final success = (file['rules'] as List).first as Map<String, dynamic>;
  success['times'] = 3;
  success['action']['delayMs'] = 0;
  file['rules'] = [success];
  return utf8.encode(jsonEncode(file));
}

/// 在与拦截器相同的控制器上预览和提交，期间不应产生请求或历史。
Future<MockImportOutcome> _import(
  NetCorgiClient client,
  List<int> bytes,
) async {
  final owner = client.controller;
  final count = client.records.length;
  final plan = owner.previewMockImport(bytes);
  expect(plan.canApply, isTrue);
  final outcome = await owner.applyMockImport(plan);
  expect(client.records, hasLength(count));
  return outcome;
}

/// 注册真实商品模型并在测试结束时关闭其 Dio 客户端。
ProductsModel _products(NetCorgiClient client) {
  final model = ProductsModel(ProductsAdapter(), inspector: client);
  addTearDown(model.dispose);
  return model;
}

/// 核对商品业务结果、检查器命中与实际传输计数。
Future<void> _request(ProductsModel model, NetCorgiClient client) async {
  await model.refresh();
  expect(model.failed, isFalse);
  expect(model.revision, 101);
  expect(model.items.single.price, 19);
  expect(model.adapter.calls, 0);
  final record = client.records.first;
  expect(record.local, isTrue);
  expect(
    record.result!.id,
    client.rules
        .singleWhere((rule) => rule.externalKey == 'demo.products.list.success')
        .id,
  );
}

/// 仅用公开入口把商品请求、批量操作和临时 SQLite 库串起来。
void main() {
  sqfliteFfiInit();
  final bytes = File(
    '../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json',
  ).readAsBytesSync();
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('net_corgi_host_');
    addTearDown(() => directory.delete(recursive: true));
  });

  /// 每次重启都创建独立连接，命名空间之间不共享存档和计数。
  SqliteRuleStorage storage(String namespace) => SqliteRuleStorage(
    factory: databaseFactoryFfi,
    directory: directory.path,
    namespace: namespace,
  );

  /// 等待恢复完成后再将实例交给宿主，异常路径也释放连接。
  Future<NetCorgiClient> open(String namespace) async {
    final client = await NetCorgi.createPersistent(
      storage: storage(namespace),
      config: const NetCorgiConfig(strictMock: true),
    );
    addTearDown(client.close);
    return client;
  }

  test('空内存表导入后首个商品请求本地交付，导入期间没有传输', () async {
    final client = NetCorgi.create();
    addTearDown(client.close);
    final model = _products(client);
    final outcome = await _import(client, bytes);
    expect(outcome.status, MockImportStatus.memory);
    expect(outcome.result!.added, 3);
    expect(model.adapter.calls, 0);
    expect(client.records, isEmpty);
    await _request(model, client);
    expect(client.records, hasLength(1));
  });

  test('S01 从格式 1 恢复后导入，重启按键识别原项，首次请求即命中', () async {
    final old = RuleBook();
    final manual = old.add(Rule.mock(path: '/other', times: 2));
    old.select('API', 'GET', Uri.https('api.example.test', '/other'));
    final seed = storage('upgrade');
    try {
      expect(old.archive().format, 1);
      await seed.write(old.archive());
    } finally {
      await seed.close();
    }
    final client = await open('upgrade');
    expect(client.rules.single.id, manual.id);
    final first = _products(client);
    expect((await _import(client, bytes)).status, MockImportStatus.saved);
    expect(first.adapter.calls, 0);
    final ids = client.rules.map((r) => r.id).toList();
    await _request(first, client);
    expect(await client.close(), isTrue);

    final restored = await open('upgrade');
    final next = _products(restored);
    final again = await _import(restored, bytes);
    expect(again.reason, 'no_changes');
    expect(again.result!.unchanged, 3);
    expect(restored.rules.map((r) => r.id), ids);
    expect(restored.rules.first.remaining, 1);
    expect(restored.rules[1].scenario, 'success');
    expect(restored.rules[1].hits, 1);
    expect(next.adapter.calls, 0);
    expect(restored.records, isEmpty);
    await _request(next, restored);
    expect(restored.rules[1].hits, 2);
  });

  test('E02 原表与重启保留最后一次，耗尽后不复活，新设备默认关闭且可用三次', () async {
    final client = await open('source');
    final model = _products(client);
    final input = _limited(bytes);
    expect((await _import(client, input)).batchSaved, isTrue);
    await _request(model, client);
    await _request(model, client);
    final owner = client.controller;
    final shared = owner.exportMocks(owner.previewMockExport(name: '分享三次'));
    final id = client.rules.single.id;
    expect((await _import(client, shared)).reason, 'no_changes');
    expect(client.rules.single.enabled, isTrue);
    expect(client.rules.single.remaining, 1);
    expect(await client.close(), isTrue);

    final restored = await open('source');
    expect(restored.rules.single.id, id);
    expect(restored.rules.single.remaining, 1);
    expect((await _import(restored, input)).reason, 'no_changes');
    await _request(_products(restored), restored);
    expect(restored.rules.single.remaining, 0);
    expect(await restored.close(), isTrue);

    final exhausted = await open('source');
    expect(exhausted.rules.single.remaining, 0);
    expect((await _import(exhausted, input)).reason, 'no_changes');
    expect(exhausted.rules.single.id, id);
    expect(exhausted.rules.single.hits, 3);
    final blocked = _products(exhausted);
    await blocked.refresh();
    expect(blocked.failed, isTrue);
    expect(blocked.adapter.calls, 0);
    expect(exhausted.records.single.error, NetError.local);

    final other = await open('target');
    expect((await _import(other, shared)).batchSaved, isTrue);
    final copy = other.rules.single;
    expect(copy.enabled, isFalse);
    expect(copy.hits, 0);
    expect(copy.remaining, 3);
    other.controller.toggleRule(copy.id, true);
    final local = _products(other);
    for (var i = 0; i < 3; i++) {
      await _request(local, other);
    }
    expect(other.rules.single.remaining, 0);
    expect(other.records, hasLength(3));
  });

  test('S02 未知格式只允许内存导入，关闭后原元数据与分片保持不变', () async {
    final seed = await open('unknown');
    expect((await _import(seed, bytes)).batchSaved, isTrue);
    expect(await seed.close(), isTrue);
    final db = await databaseFactoryFfi.openDatabase(
      '${directory.path}/net_corgi_unknown.db',
    );
    addTearDown(db.close);
    final metadata = (await db.query('state')).single['metadata'] as String;
    final future = jsonDecode(metadata) as Map<String, dynamic>;
    future['format'] = 99;
    await db.update('state', {'metadata': jsonEncode(future)});
    final before = await db.query('definitions', orderBy: 'part');
    final client = await open('unknown');
    expect(client.controller.storageStatus, RuleStorageStatus.unavailable);
    expect(client.rules, isEmpty);
    expect(
      (await _import(client, _limited(bytes))).status,
      MockImportStatus.unavailable,
    );
    await _request(_products(client), client);
    expect(await client.flushRules(), isFalse);
    expect(await client.close(), isFalse);
    expect((await db.query('state')).single['metadata'], jsonEncode(future));
    expect(await db.query('definitions', orderBy: 'part'), before);
  });
}
