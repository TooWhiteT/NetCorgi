import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 组合测试使用的合成敏感值。
const _marker = 'private-fixture-value';

/// 构造指定来源和路径的离线尝试。
NetRequest _request({
  String client = 'API',
  String path = '/products',
  String method = 'GET',
}) => NetRequest(
  client: client,
  uri: Uri.parse('https://api.example.test$path?token=$_marker'),
  method: method,
  headers: const {'Authorization': _marker},
  body: const {'password': _marker},
);

/// 在小屏与深色主题下验证控件，列表自行处理交互和导航。
Future<void> _mount(WidgetTester tester, NetCorgiController controller) async {
  await tester.binding.setSurfaceSize(const Size(360, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: NetRequestList(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();
}

/// 打开指定稳定编号的记录并切换到响应页。
Future<void> _open(WidgetTester tester, int id) async {
  await tester.tap(find.byKey(ValueKey('request-$id')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('response-tab')));
  await tester.pumpAndSettle();
}

/// 记录系统剪贴板的每次写入，[deny] 用于模拟平台拒绝访问。
List<String> _clipboard(WidgetTester tester, {bool deny = false}) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      if (deny) throw PlatformException(code: 'denied', message: _marker);
      writes.add(call.arguments['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

/// 逐层验证摘要、详情、编辑预填和系统复制边界。
void main() {
  late NetCorgiController controller;
  setUp(() => controller = NetCorgiController());
  tearDown(() => controller.dispose());

  testWidgets('C01 同路径来源精确筛选，文本可同时匹配域名、方法和路径', (tester) async {
    final first = controller.engine!.start(_request());
    final second = controller.engine!.start(_request(client: 'API Plus'));
    second.finish(error: NetError.connection);
    first.finish(
      response: const NetResponse(
        statusCode: 200,
        body: {'title': 'not-searched'},
      ),
    );
    final inFlight = controller.engine!.start(
      _request(method: 'POST', path: '/users'),
    );
    await _mount(tester, controller);
    expect(find.text('/products'), findsNWidgets(2));
    expect(find.text('Pending'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('request-client')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('API').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-2')), findsNothing);
    final search = find.byKey(const ValueKey('request-search'));
    await tester.enterText(search, 'products api.example get');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-3')), findsNothing);
    await tester.enterText(search, 'not-searched');
    await tester.pumpAndSettle();
    expect(find.text('No matching requests'), findsOneWidget);
    inFlight.cancel();
    await tester.pumpAndSettle();
    expect(controller.records.first.state, RequestState.cancelled);
  });

  testWidgets('状态筛选、暂停和清空不会删除规则，卸载组件后继续采集', (tester) async {
    final store = controller.engine!.store;
    store.start(1, _request(), DateTime(2026));
    store.finish(1, const Duration(seconds: 4), error: NetError.timeout);
    store.start(2, _request(), DateTime(2026));
    store.finish(2, Duration.zero);
    controller.add(Rule.mock(path: '/products'));
    await _mount(tester, controller);
    final failed = find.byKey(const ValueKey('filter-failed'));
    await tester.ensureVisible(failed);
    await tester.pumpAndSettle();
    await tester.tap(failed);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-2')), findsNothing);
    expect(find.text('Slow'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('pause-capture')));
    await tester.pumpAndSettle();
    expect(controller.paused, isTrue);
    await tester.tap(find.byKey(const ValueKey('clear-records')));
    await tester.pumpAndSettle();
    expect(controller.records, isEmpty);
    expect(controller.rules, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('pause-capture')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    final pending = controller.engine!.start(_request());
    final outcome = await pending.resolveLocal();
    pending.finish(response: outcome.response);
    expect(controller.records.single.local, isTrue);
    expect(controller.rules.single.hits, 1);
  });

  testWidgets('严格模式本地拒绝不计为 Mock，重置实例时丢弃旧搜索和筛选', (tester) async {
    controller.configure(const NetCorgiConfig(strictMock: true));
    final attempt = controller.engine!.start(_request());
    final outcome = await attempt.resolveLocal();
    attempt.finish(error: outcome.error);
    await _mount(tester, controller);
    expect(find.text('Local'), findsOneWidget);
    final mock = find.byKey(const ValueKey('filter-mock'));
    await tester.ensureVisible(mock);
    await tester.pumpAndSettle();
    await tester.tap(mock);
    await tester.pumpAndSettle();
    expect(find.text('No matching requests'), findsOneWidget);
    final search = find.byKey(const ValueKey('request-search'));
    await tester.enterText(search, 'obsolete');
    controller.setEnabled(false);
    controller.setEnabled(true);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('filter-all')))
          .selected,
      isTrue,
    );
  });

  testWidgets('长按请求行复制未缩略的编码路径，点按仍打开对应概览', (tester) async {
    final writes = _clipboard(tester);
    const path = '/products/category%2Fsection/variants/blue/accessories/';
    controller.engine!.start(_request(path: path)).finish();
    await _mount(tester, controller);
    final tile = find.byKey(const ValueKey('request-1'));
    await tester.longPress(tile);
    await tester.pumpAndSettle();
    expect(writes, [path]);
    expect(find.text('Path copied'), findsOneWidget);
    expect(find.byType(NetRequestDetail), findsNothing);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('Overview'), findsOneWidget);
    expect(writes, [path]);
  });

  testWidgets('P01 概览分别复制域名、路径和含端口与脱敏查询的完整地址', (tester) async {
    final writes = _clipboard(tester);
    final uri = Uri.parse(
      'https://user:$_marker@api.example.test:8443/a%2Fb/?page=2&token=$_marker#$_marker',
    );
    controller.engine!
        .start(NetRequest(client: 'API', method: 'POST', uri: uri))
        .finish();
    await _mount(tester, controller);
    await tester.tap(find.byKey(const ValueKey('request-1')));
    await tester.pumpAndSettle();
    expect(find.text('POST'), findsOneWidget);
    expect(find.text('api.example.test'), findsOneWidget);
    expect(find.text('/a%2Fb/'), findsOneWidget);
    expect(find.textContaining('page=2'), findsOneWidget);
    expect(find.textContaining(_marker), findsNothing);
    await tester.tap(find.byTooltip('Copy host'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Copy path'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy full URL'));
    await tester.pumpAndSettle();
    expect(writes, [
      'api.example.test',
      '/a%2Fb/',
      'https://api.example.test:8443/a%2Fb/?page=2&token=%5BREDACTED%5D',
    ]);
  });

  testWidgets('路径被隐藏时只允许复制域名，不把占位符写入剪贴板', (tester) async {
    final writes = _clipboard(tester);
    controller.configure(
      NetCorgiConfig(privacy: PrivacyConfig(allowPath: (_) => false)),
    );
    controller.engine!.start(_request(path: '/$_marker')).finish();
    await _mount(tester, controller);
    await tester.longPress(find.text('Path hidden'));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('Cannot copy a hidden path'), findsOneWidget);
    await tester.tap(find.text('Path hidden'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Copy path'), findsNothing);
    expect(find.text('Copy full URL'), findsNothing);
    expect(find.textContaining(_marker), findsNothing);
    await tester.tap(find.byTooltip('Copy host'));
    await tester.pumpAndSettle();
    expect(writes, ['api.example.test']);
  });

  testWidgets('没有显式路径时，列表和概览都复制根路径', (tester) async {
    final writes = _clipboard(tester);
    controller.engine!.start(_request(path: '')).finish();
    await _mount(tester, controller);
    await tester.longPress(find.text('/'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('/'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Copy path'));
    await tester.pumpAndSettle();
    expect(writes, ['/', '/']);
  });

  testWidgets('中文概览省略相对地址的域名，单独复制查询参数也遵守请求脱敏配置', (tester) async {
    final writes = _clipboard(tester);
    controller.configure(
      const NetCorgiConfig(
        theme: ThemeConfig(locale: Locale('zh')),
        privacy: PrivacyConfig(requestSensitiveKeys: {'ticket'}),
      ),
    );
    final uri = Uri.parse('/orders?ticket=$_marker&tag=1&tag=2');
    controller.engine!
        .start(NetRequest(client: 'API', method: 'GET', uri: uri))
        .finish();
    await tester.pumpWidget(
      MaterialApp(home: NetCorgiPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('/orders'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制域名'), findsNothing);
    expect(find.textContaining(_marker), findsNothing);
    await tester.tap(find.byTooltip('复制查询参数'));
    await tester.pumpAndSettle();
    expect(find.text('已复制查询参数'), findsOneWidget);
    await tester.tap(find.text('复制完整 URL'));
    await tester.pumpAndSettle();
    const query = 'ticket=%5BREDACTED%5D&tag=1&tag=2';
    expect(writes, [query, '/orders?$query']);
  });

  testWidgets('剪贴板拒绝写入时只提示复制失败', (tester) async {
    final writes = _clipboard(tester, deny: true);
    controller.engine!.start(_request()).finish();
    await _mount(tester, controller);
    await tester.longPress(find.text('/products'));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('Copy failed'), findsOneWidget);
    expect(find.textContaining(_marker), findsNothing);
  });

  testWidgets('P01 搜索、复制和编辑预填只使用脱敏交付值，可切换到原始值', (tester) async {
    final writes = _clipboard(tester);
    controller.add(Rule.rewrite(fields: {'items[0].price': 19}));
    final attempt = controller.engine!.start(_request());
    final response = attempt.finish(
      response: const NetResponse(
        statusCode: 200,
        headers: {
          'Set-Cookie': [_marker],
        },
        body: {
          'items': [
            {'price': 39, 'accessToken': _marker},
          ],
        },
      ),
    );
    expect(response!.body.toString(), contains(_marker));
    await _mount(tester, controller);
    await _open(tester, 1);
    await tester.tap(find.byKey(const ValueKey('copy-body')));
    await tester.pumpAndSettle();
    expect(writes.single, isNot(contains(_marker)));
    expect(jsonDecode(writes.single)['items'][0]['price'], 19);
    final search = find.byKey(const ValueKey('body-search'));
    await tester.enterText(search, _marker);
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await tester.enterText(search, 'price');
    await tester.pumpAndSettle();
    expect(find.textContaining('price  19', findRichText: true), findsWidgets);
    await tester.tap(find.text('Original'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('copy-body')));
    await tester.pumpAndSettle();
    expect(jsonDecode(writes.last)['items'][0]['price'], 39);
    await tester.tap(find.byKey(const ValueKey('edit-response')));
    await tester.pumpAndSettle();
    final active = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(active.any((input) => input.controller.text.contains('39')), isTrue);
    expect(
      active.any((input) => input.controller.text.contains(_marker)),
      isFalse,
    );
    expect(controller.records, hasLength(1));
  });

  testWidgets('D03 进行中变为完成，可滚动大数组，返回后继续请求并清空', (tester) async {
    final attempt = controller.engine!.start(_request());
    await _mount(tester, controller);
    await _open(tester, 1);
    expect(find.text('Waiting for response'), findsOneWidget);
    attempt.finish(
      response: NetResponse(
        statusCode: 200,
        body: List.generate(10000, (index) => 'item$index'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-response')), findsOneWidget);
    expect(find.textContaining('item9999', findRichText: true), findsNothing);
    final viewer = find.byType(NetJsonViewer);
    await tester.drag(viewer, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    controller.engine!
        .start(_request())
        .finish(response: const NetResponse(body: {'next': true}));
    await tester.pumpAndSettle();
    await _open(tester, 2);
    expect(find.textContaining('next', findRichText: true), findsWidgets);
    controller.clearRecords();
    await tester.pumpAndSettle();
    expect(find.text('Record removed'), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-response')), findsNothing);
  });

  testWidgets('宿主可嵌入详情和查看器，树形展开按键名区分带点字段', (tester) async {
    controller.engine!
        .start(_request())
        .finish(response: const NetResponse(statusCode: 200));
    await tester.pumpWidget(
      MaterialApp(
        home: NetRequestDetail(
          record: controller.records.single,
          controller: controller,
        ),
      ),
    );
    expect(find.text('Overview'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: NetJsonViewer(
            value: {
              'a.b': {'deep': 7},
              'a': {'b': 8},
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('deep', findRichText: true), findsNothing);
    await tester.tap(find.byKey(const ValueKey('json-node-.0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('deep', findRichText: true), findsWidgets);
    expect(find.byKey(const ValueKey('json-node-.1.0')), findsNothing);
  });
}
