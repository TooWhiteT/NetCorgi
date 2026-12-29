import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/products_adapter.dart';
import 'package:net_corgi_example/products_model.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';

/// 每次打开独立连接，仅操作集成测试专用文件。
SqliteRuleStorage _storage() => SqliteRuleStorage(namespace: 'integration');

/// 验证真实平台插件、Dio 和商品页模型的冷启动行为。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('关闭后首次请求命中一次性规则，再次打开时恢复改写和命中数', (tester) async {
    final storage = _storage();
    await storage.clear();
    final initial = await NetCorgi.createPersistent(storage: storage);
    expect(initial.controller.storageStatus, RuleStorageStatus.saved);
    initial.mock(
      path: '/products',
      times: 1,
      body: {
        'data': {'items': []},
        'large': '大' * 750000,
      },
    );
    initial.rewrite(path: '/products', fields: {'revision': 20});
    expect(await initial.close(), isTrue);
    final adapter = ProductsAdapter();
    for (var index = 0; index < 2; index++) {
      final client = await NetCorgi.createPersistent(storage: _storage());
      final model = ProductsModel(adapter, inspector: client);
      try {
        expect(client.records, isEmpty);
        expect(client.rules.first.remaining, 1 - index);
        await model.refresh();
        expect(model.failed, isFalse);
        expect(model.revision, index == 0 ? null : 20);
        expect(adapter.calls, index);
        expect(client.records.single.local, index == 0);
      } finally {
        model.dispose();
        expect(await client.close(clearStorage: index == 1), isTrue);
      }
    }
    final last = await NetCorgi.createPersistent(storage: _storage());
    expect(last.controller.storageStatus, RuleStorageStatus.saved);
    expect(last.rules, isEmpty);
    expect(await last.close(clearStorage: true), isTrue);
  });
}
