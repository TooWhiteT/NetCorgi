import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi/net_corgi.dart';

/// 构造无宿主依赖的商品请求，验证控制器只管理本实例。
NetRequest _request() => NetRequest(
  client: 'API',
  method: 'GET',
  uri: Uri.https('api.example.test', '/products'),
);

/// 控制器配置、生命周期和帧合并的行为契约。
void main() {
  test('分组和常用选项冲突时维持原实例', () {
    final controller = NetCorgiController();
    addTearDown(controller.dispose);
    final engine = controller.engine;
    expect(
      () => controller.configure(
        const NetCorgiConfig(
          maxRecords: 10,
          storage: StorageConfig(maxRecords: 20),
        ),
      ),
      throwsArgumentError,
    );
    expect(
      () => controller.configure(
        const NetCorgiConfig(
          enableRewrite: true,
          mock: MockConfig(enableRewrite: true),
        ),
      ),
      throwsArgumentError,
    );
    expect(controller.engine, same(engine));
    expect(
      () => NetCorgiController(
        config: const NetCorgiConfig(enabled: false, strictMock: true),
      ),
      throwsStateError,
    );
  });

  test('默认实例共享，重建后不继承已释放实例的历史', () {
    final original = NetCorgiController.shared;
    final other = NetCorgiController();
    addTearDown(other.dispose);
    original.add(Rule.mock(body: 1));
    expect(NetCorgiController.shared.rules, hasLength(1));
    expect(other.rules, isEmpty);
    other.add(Rule.mock(body: 2));
    original.dispose();
    final fresh = NetCorgiController.shared;
    addTearDown(fresh.dispose);
    expect(fresh, isNot(same(original)));
    expect(fresh.rules, isEmpty);
    expect(other.rules.single.body, 2);
  });

  test('P02 停用取消本地等待并丢弃迟到的响应，恢复后从空状态开始', () async {
    final controller = NetCorgiController();
    addTearDown(controller.dispose);
    final remote = controller.engine!.start(_request());
    controller.add(Rule.mock(delay: const Duration(minutes: 1)));
    final local = controller.engine!.start(_request()).resolveLocal();
    controller.setEnabled(false);
    expect(controller.engine, isNull);
    expect(controller.add(Rule.mock()), isNull);
    expect((await local).error, NetError.cancelled);
    controller.setEnabled(true);
    remote.finish(response: const NetResponse(statusCode: 200));
    expect(controller.rules, isEmpty);
    expect(controller.records, isEmpty);
  });

  testWidgets('界面在同一帧只收到一次通知，清空和暂停不删除规则', (tester) async {
    final controller = NetCorgiController();
    var signals = 0;
    controller.addListener(() => signals++);
    controller.add(Rule.mock(body: 3));
    controller.disableMock();
    controller.engine!.start(_request()).finish();
    controller.clearRecords();
    controller.paused = true;
    controller.enableMock();
    await tester.pump();
    expect(signals, 1);
    expect(controller.rules, hasLength(1));
    expect(controller.records, isEmpty);
    expect(controller.paused, isTrue);
    controller.clearRules();
    controller.dispose();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
