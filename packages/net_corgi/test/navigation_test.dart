import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 在宿主已有构建器时保留原始 child。
Widget _builder(BuildContext context, Widget? child) => NetCorgiOverlay(
  child: ColoredBox(color: Colors.white, child: child!),
);

/// 用普通宿主的表单和滚动位置验证检查器不拆卸宿主。
class _Form extends StatelessWidget {
  /// 构建可观察导航栈状态的测试页面。
  const _Form();

  /// 安装表单和手动入口，便于检测重复打开。
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('宿主')),
    body: SingleChildScrollView(
      child: Column(
        children: [
          const TextField(key: Key('form')),
          TextButton(
            key: const Key('manual'),
            onPressed: () {
              unawaited(NetCorgiPage.open(context));
              unawaited(NetCorgiPage.open(context));
            },
            child: const Text('手动打开'),
          ),
          const SizedBox(height: 1800),
        ],
      ),
    ),
  );
}

/// 用于检查 MaterialApp.router 的宿主导航与返回。
class _Router extends RouterDelegate<Object>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<Object> {
  /// 由宿主自己持有的导航键。
  @override
  final navigatorKey = GlobalKey<NavigatorState>();

  /// Router 无外部路径需要解析。
  @override
  Future<void> setNewRoutePath(Object configuration) async {}

  /// 保留声明式路由列表。
  @override
  Widget build(BuildContext context) => Navigator(
    key: navigatorKey,
    pages: const [MaterialPage(child: _Form())],
    onDidRemovePage: (_) {},
  );
}

/// 通过测试绑定触发系统返回，并等待退场动画完成。
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

/// 验证浮层、宿主路由、关闭与停用之间的边界。
void main() {
  final button = find.byKey(const Key('nc-open'));
  final close = find.byKey(const Key('nc-close'));
  final form = find.byKey(const Key('form'));
  tearDown(() => NetCorgiController.shared.dispose());

  testWidgets('U01 普通应用保留上层路由、输入、滚动和触摸，拖动吸边及隐藏', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: _builder,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const _Form())),
              child: const Text('进入表单'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('进入表单'));
    await tester.pumpAndSettle();
    await tester.enterText(form, '保留这段文字');
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();
    final position = tester.getTopLeft(form);
    await tester.drag(button, const Offset(-550, -60));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(button).dx, 12);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(close, findsOneWidget);
    await _back(tester);
    expect(close, findsNothing);
    expect(find.text('保留这段文字'), findsOneWidget);
    expect(tester.getTopLeft(form), position);
    await tester.longPress(button);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    await _back(tester);
    expect(find.text('进入表单'), findsOneWidget);
  });

  testWidgets('U01 Router 和已有 builder 共存，被动关闭面板不影响规则和后续采集', (tester) async {
    final router = _Router();
    addTearDown(router.dispose);
    final owner = NetCorgiController.shared;
    owner.configure(
      const NetCorgiConfig(
        theme: ThemeConfig(locale: Locale('zh'), mode: ThemeMode.dark),
      ),
    );
    await tester.pumpWidget(
      MaterialApp.router(routerDelegate: router, builder: _builder),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('规则'), findsOneWidget);
    expect(Theme.of(tester.element(close)).brightness, Brightness.dark);
    owner.add(Rule.mock(body: 1));
    await _back(tester);
    expect(close, findsNothing);
    expect(form, findsOneWidget);
    final attempt = owner.engine!.start(
      NetRequest(
        client: 'API',
        method: 'GET',
        uri: Uri.https('example.test', '/a'),
      ),
    );
    expect(attempt.local, isTrue);
    attempt.finish(response: const NetResponse(body: 1));
    expect(owner.records.single.local, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('U01 已有菜单连续手动打开只进栈一次，停用自动归还宿主', (tester) async {
    final owner = NetCorgiController.shared;
    await tester.pumpWidget(const MaterialApp(home: _Form()));
    await tester.tap(find.byKey(const Key('manual')));
    await tester.pumpAndSettle();
    expect(find.byType(NetCorgiPage, skipOffstage: false), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(form, findsOneWidget);
    await tester.tap(find.byKey(const Key('manual')));
    await tester.pumpAndSettle();
    owner.setEnabled(false);
    await tester.pumpAndSettle();
    expect(form, findsOneWidget);
    expect(close, findsNothing);
  });

  testWidgets('P02 停用并重新启用会卸载整棵内部路由树', (tester) async {
    final owner = NetCorgiController.shared;
    await tester.pumpWidget(
      const MaterialApp(builder: _builder, home: _Form()),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    owner.add(Rule.mock(body: 1));
    owner.setEnabled(false);
    owner.setEnabled(true);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    expect(close, findsNothing);
    expect(owner.rules, isEmpty);
  });
}
