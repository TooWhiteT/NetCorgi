import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 挂载单独嵌入的规则列表，页面不需要悬浮入口。
Future<NetCorgiController> _mount(
  WidgetTester tester, {
  NetCorgiConfig config = const NetCorgiConfig(),
}) async {
  final source = NetCorgiController(config: config);
  addTearDown(source.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: NetMockRuleList(controller: source)),
    ),
  );
  return source;
}

/// 点击可滚动列表中的操作，等待菜单动画和合并通知完成。
Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// 通过当前行菜单执行操作。
Future<void> _menu(WidgetTester tester, String id, String action) async {
  await _tap(tester, 'actions-$id');
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

/// 在可滚动表单中更新一项。
Future<void> _field(WidgetTester tester, String id, String value) async {
  final finder = find.byKey(Key('rule-$id'));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
  await tester.pumpAndSettle();
}

/// 规则列表与代码共享同一控制器，通过真实核心动作验证界面效果。
void main() {
  testWidgets('拖动手柄后同优先级请求命中新首项', (tester) async {
    final source = await _mount(tester);
    source.add(Rule.mock(body: 'A'));
    source.add(Rule.mock(body: 'B'));
    await tester.pumpAndSettle();
    final handles = find.byIcon(Icons.drag_indicator);
    final first = tester.getCenter(handles.first);
    final second = tester.getCenter(handles.last);
    final drag = await tester.startGesture(first);
    await tester.pump(const Duration(milliseconds: 100));
    // 使首行下缘越过第二行中点，避免一次位移跳过整个交换区。
    await drag.moveBy((second - first) * .75);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    final attempt = source.engine!.start(
      NetRequest(
        client: 'API',
        method: 'GET',
        uri: Uri.parse('https://api.example.test/products'),
      ),
    );
    final result = await attempt.resolveLocal();
    attempt.finish(response: result.response);
    expect(result.response?.body, 'B');
    expect(source.rules.map((r) => r.hits), [1, 0]);
  });

  testWidgets('复制、上下移动、删除和启停作用于同一规则表', (tester) async {
    final source = await _mount(tester);
    final rule = source.add(
      Rule.mock(
        path: '/products',
        query: {
          'page': ['1'],
          'token': ['SECRET_MARKER'],
        },
        times: 3,
      ),
    )!;
    await tester.pumpAndSettle();
    expect(find.text('1 active'), findsOneWidget);
    // 同一受限规则中的其他查询值也不应暴露。
    expect(find.textContaining('page=1'), findsNothing);
    expect(find.textContaining('SECRET_MARKER'), findsNothing);
    expect(find.textContaining(privacyPlaceholder), findsOneWidget);
    await _menu(tester, rule.id, 'Duplicate');
    final clone = source.rules.last;
    expect(clone.id, isNot(rule.id));
    await _menu(tester, rule.id, 'Move down');
    expect(source.rules.first.id, clone.id);
    await _menu(tester, rule.id, 'Move up');
    expect(source.rules.first.id, rule.id);
    await _tap(tester, 'toggle-${rule.id}');
    expect(source.rules.first.enabled, isFalse);
    expect(source.rules.last.enabled, isTrue);
    await _tap(tester, 'toggle-rules');
    expect(source.mockEnabled, isFalse);
    expect(find.text('Rules paused'), findsOneWidget);
    await _tap(tester, 'toggle-rules');
    await _menu(tester, clone.id, 'Delete');
    expect(source.rules.single.id, rule.id);
    expect(find.text('0 active'), findsOneWidget);
  });

  testWidgets('新增一次性 Mock，代码命中后列表同步范围与余量', (tester) async {
    final source = await _mount(tester);
    await _tap(tester, 'add-rule');
    const target = 'https://api.example.test/products?page=1&page=2';
    await _field(tester, 'address', target);
    await _field(tester, 'client', 'API');
    await _field(tester, 'priority', '3');
    await _field(tester, 'body', '{"items":[]}');
    await _tap(tester, 'save-rule');
    expect(source.rules.single.query, {
      'page': ['1', '2'],
    });
    expect(find.text('API · https://api.example.test:443'), findsOneWidget);
    expect(find.text('Priority 3'), findsOneWidget);
    final attempt = source.engine!.start(
      NetRequest(client: 'API', method: 'GET', uri: Uri.parse(target)),
    );
    expect(attempt.local, isTrue);
    final result = await attempt.resolveLocal();
    expect(result.response?.body, {'items': []});
    attempt.finish(response: result.response);
    await tester.pumpAndSettle();
    expect(find.text('Hits 1'), findsOneWidget);
    expect(find.text('0 left'), findsOneWidget);
    expect(find.text('0 active'), findsOneWidget);
    await _menu(tester, source.rules.single.id, 'Duplicate');
    expect(source.rules.last.remaining, 1);
    expect(find.text('1 active'), findsOneWidget);
  });

  testWidgets('字段改写仅注册有效映射，当前版本显示执行失败原因', (tester) async {
    final source = await _mount(tester);
    await _tap(tester, 'add-rule');
    await _tap(tester, 'rule-action-rewrite');
    await _field(tester, 'address', '/products');
    await _field(tester, 'body', '{"price":"[REDACTED]"}');
    await _tap(tester, 'save-rule');
    expect(source.rules, isEmpty);
    expect(find.text('Replace masked values'), findsOneWidget);
    await _field(tester, 'body', '{"price":19}');
    await _tap(tester, 'save-rule');
    final attempt = source.engine!.start(
      NetRequest(
        client: 'Files',
        method: 'GET',
        uri: Uri.parse('https://a.test/products'),
      ),
    );
    expect(attempt.local, isFalse);
    const response = NetResponse(statusCode: 200, body: {'name': 'A'});
    expect(attempt.finish(response: response), same(response));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rewrite failed'), findsOneWidget);
    expect(source.rules.single.host, isNull);
    expect(source.rules.single.hits, 1);
  });

  testWidgets('严格模式可新增本地异常，停用再启用不恢复待保存的输入', (tester) async {
    final source = await _mount(
      tester,
      config: const NetCorgiConfig(strictMock: true),
    );
    await _tap(tester, 'add-rule');
    expect(find.byKey(const Key('rule-action-rewrite')), findsNothing);
    await _tap(tester, 'rule-action-timeout');
    await _field(tester, 'address', '/timeout');
    await _tap(tester, 'save-rule');
    expect(source.rules.single.error, NetError.timeout);
    await _tap(tester, 'add-rule');
    await _field(tester, 'address', '/never');
    source.setEnabled(false);
    source.setEnabled(true);
    await tester.pumpAndSettle();
    expect(find.text('/never'), findsNothing);
    expect(find.byKey(const Key('save-rule')), findsNothing);
    expect(source.rules, isEmpty);
  });

  testWidgets('窄屏深色面板中展示中文规则状态，切换单条规则', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = NetCorgiController(
      config: const NetCorgiConfig(
        theme: ThemeConfig(mode: ThemeMode.dark, locale: Locale('zh')),
      ),
    );
    addTearDown(source.dispose);
    source.add(Rule.mockError(error: NetError.connection, path: '/测试'));
    await tester.pumpWidget(
      MaterialApp(home: NetCorgiPage(controller: source)),
    );
    await _tap(tester, 'nc-rules');
    expect(find.text('1 条规则生效中'), findsOneWidget);
    expect(find.text('模拟连接失败'), findsOneWidget);
    await _tap(tester, 'toggle-rule-1');
    expect(source.rules.single.enabled, isFalse);
    await _tap(tester, 'add-rule');
    expect(find.text('新增规则'), findsOneWidget);
    await _field(tester, 'address', '/products');
    await _field(tester, 'body', '{"price":19}');
    await _tap(tester, 'save-rule');
    expect(source.rules.last.path, '/products');
    expect(tester.takeException(), isNull);
  });
}
