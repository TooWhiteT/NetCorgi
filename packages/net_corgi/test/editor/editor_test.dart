import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 创建宿主路由，便于验证保存和返回时的生命周期。
Future<NetCorgiController> _open(
  WidgetTester tester, {
  PayloadSnapshot snapshot = const PayloadSnapshot(
    contentType: 'application/json',
    body: {'price': 39, 'revision': 1},
  ),
}) async {
  final controller = NetCorgiController();
  addTearDown(controller.dispose);
  final record = RequestRecord(
    id: 1,
    client: 'API',
    method: 'GET',
    uri: Uri.parse('https://api.example.test/products'),
    startedAt: DateTime.utc(2026),
    statusCode: 200,
    state: RequestState.completed,
    request: const PayloadSnapshot(),
    delivered: snapshot,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => NetResponseEditor(
                  controller: controller,
                  record: record,
                  snapshot: snapshot,
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return controller;
}

/// 根据稳定的键匹配编辑器控件。
Finder _key(String key) => find.byKey(Key('nc-editor-$key'));

/// 不依赖搜索框或其他文本控件的出现次序。
TextEditingController _input(WidgetTester tester) =>
    tester.widget<TextField>(_key('json')).controller!;

/// 操作控件前滚动至可见位置，兼容小屏设备。
Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
  }
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// 覆盖编辑、保存、放弃与隐私保护。
void main() {
  testWidgets('U02 无效输入定位、视图切换和取消均不重发请求', (tester) async {
    final controller = await _open(tester);
    await tester.enterText(_key('json'), '{"a": }');
    await tester.pump();
    expect(tester.widget<TextButton>(_key('save')).onPressed, isNull);
    await _tap(tester, _key('error'));
    expect(_input(tester).selection.baseOffset, 6);
    await _tap(tester, find.text('Raw'));
    expect(find.text('{"a": }'), findsOneWidget);
    await _tap(tester, find.text('JSON'));
    expect(_input(tester).text, '{"a": }');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(controller.rules, isEmpty);
    expect(controller.records, isEmpty);
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('U02 格式化和搜索定位共同编辑的 JSON', (tester) async {
    await _open(tester);
    await tester.enterText(_key('json'), '{"price":39}');
    await tester.pump();
    await _tap(tester, _key('format'));
    expect(_input(tester).text, contains('\n'));
    await _tap(tester, _key('search'));
    await tester.enterText(_key('query'), 'price');
    await _tap(tester, _key('next'));
    final input = _input(tester);
    expect(input.selection.textInside(input.text), 'price');
  });

  testWidgets('U02 树操作顺序、含点键、设空和删除与 JSON 保持一致', (tester) async {
    await _open(tester);
    await tester.enterText(_key('json'), '{"a.b":[1,2],"flag":true}');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Tree'));
    await _tap(tester, find.byType(Switch));
    await _tap(tester, find.text('a.b'));
    await _tap(tester, find.byKey(const Key('nc-tree-add')));
    await tester.enterText(find.byKey(const Key('nc-tree-key')), '1');
    await tester.enterText(find.byKey(const Key('nc-tree-value')), '7');
    await _tap(tester, find.byKey(const Key('nc-tree-apply')));
    await _tap(tester, find.byType(PopupMenuButton<String>).first);
    await _tap(tester, find.text('Set null'));
    await _tap(tester, find.byType(PopupMenuButton<String>).last);
    await _tap(tester, find.text('Delete'));
    await _tap(tester, find.byKey(const Key('nc-tree-up')));
    await _tap(tester, find.text('JSON'));
    expect(jsonDecode(_input(tester).text), {
      'a.b': [null, 7],
      'flag': false,
    });
  });

  testWidgets('只注册一次 Mock，支持暗色小屏及自定义模拟选项', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _open(tester);
    await tester.enterText(_key('json'), '{"items":[]}');
    await tester.pumpAndSettle();
    await _tap(tester, _key('save'));
    await tester.enterText(_key('status'), '503');
    await tester.enterText(_key('delay'), '300');
    await _tap(tester, _key('confirm'));
    expect(find.byType(NetResponseEditor), findsNothing);
    expect(controller.rules.single.body, {'items': []});
    expect(controller.rules.single.statusCode, 503);
    expect(controller.rules.single.delay.inMilliseconds, 300);
    expect(controller.rules.single.remaining, 1);
    expect(controller.records, isEmpty);
  });

  testWidgets('持续改写只修改当前字段，下次响应的新版本号保持不变', (tester) async {
    final controller = await _open(tester);
    await tester.enterText(_key('json'), '{"price":19,"revision":1}');
    await tester.pumpAndSettle();
    for (final key in ['save', 'rewrite', 'always', 'confirm']) {
      await _tap(tester, _key(key));
    }
    final rule = controller.rules.single;
    expect(rule.remaining, isNull);
    expect(rule.kind, RuleKind.rewrite);
    expect(rule.rewriteBody({'price': 39, 'revision': 7}), {
      'price': 19,
      'revision': 7,
    });
    expect(controller.records, isEmpty);
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('P01 截断时不预填片段，遮蔽标记不能静默保存为模拟', (tester) async {
    final controller = await _open(
      tester,
      snapshot: const PayloadSnapshot(body: '不完整', truncated: true),
    );
    expect(_input(tester).text, isEmpty);
    expect(tester.widget<TextButton>(_key('save')).onPressed, isNull);
    await tester.enterText(_key('json'), '{"key":"[REDACTED]"}');
    await tester.pump();
    await _tap(tester, _key('save'));
    await _tap(tester, _key('confirm'));
    expect(_key('rule-error'), findsOneWidget);
    expect(controller.rules, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.enterText(_key('json'), '{"key":"synthetic"}');
    await tester.pump();
    await _tap(tester, _key('save'));
    await _tap(tester, _key('confirm'));
    expect(controller.rules.single.body, {'key': 'synthetic'});
  });
}
