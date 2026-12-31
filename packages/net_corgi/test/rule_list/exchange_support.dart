import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 复用核心验收样本，变体仅在内存中调整。
Uint8List sample([void Function(List<dynamic> rules)? change]) {
  final data = File(
    '../net_corgi_core/test/fixtures/exchange/products.netcorgi.json',
  ).readAsBytesSync();
  if (change == null) return data;
  final map = jsonDecode(utf8.decode(data)) as Map;
  change(map['rules'] as List);
  return utf8.encode(jsonEncode(map));
}

/// 单条成功规则便于精确触发次数、冲突和容量边界。
Uint8List single({int? times}) => sample((rules) {
  rules.length = 1;
  if (times != null) rules.first['times'] = times;
});

/// 商品成功项的稳定键。
const success = 'demo.products.list.success';

/// 用于判断本地动作和扣次的精确路径。
final uri = Uri.https('api.example.test', '/products');

/// 独立控制文件、剪贴板和保存位置完成的时刻。
final class FakeTransfer extends MockTransfer {
  /// 默认成功，允许指定输入。
  FakeTransfer([this.input]);

  /// 文件取消用空值表示。
  Uint8List? input;

  /// 剪贴板内容。
  String? text;

  /// 已写出的文件或剪贴板内容。
  Uint8List? output;

  /// 等待选择返回。
  Completer<void>? gate;

  /// 主动操作次数。
  int calls = 0;

  /// 是否在写入时抛错。
  bool fail = false;

  /// 系统是否最终确认交付。
  MockSaveStatus result = MockSaveStatus.saved;

  /// 读取文件时可以模拟迟到或失败。
  @override
  Future<Uint8List?> pick() async {
    calls++;
    await gate?.future;
    if (fail) throw StateError('synthetic-secret');
    return input;
  }

  /// 只有主动粘贴才读取。
  @override
  Future<String?> paste() async {
    calls++;
    await gate?.future;
    return text;
  }

  /// 保存复制内容用于回验。
  @override
  Future<void> copy(Uint8List bytes) async {
    calls++;
    if (fail) throw StateError('synthetic-secret');
    output = bytes;
  }

  /// 保存位置返回后才索取字节，失败不保存。
  @override
  Future<MockSaveStatus> save(Uint8List Function() produce) async {
    calls++;
    await gate?.future;
    if (result == MockSaveStatus.cancelled) return result;
    final bytes = produce();
    if (fail) throw StateError('synthetic-secret');
    output = bytes;
    return result;
  }
}

/// 模拟读写失败和提交前后返回。
final class FakeStorage implements RuleStorage {
  /// 暂停保存。
  Completer<void>? gate;

  /// 失败时旧库禁写。
  bool failRead = false;

  /// 失败时内存仍生效。
  bool failWrite = false;

  /// 写入尝试次数。
  int writes = 0;

  /// 已保存快照。
  RuleArchive? saved;

  /// 从可选快照恢复。
  @override
  Future<RuleArchive?> read() async {
    if (failRead) throw const FormatException();
    return saved;
  }

  /// 仅记录成功结果。
  @override
  Future<void> write(RuleArchive archive) async {
    writes++;
    await gate?.future;
    if (failWrite) throw StateError('synthetic-secret');
    saved = archive;
  }

  /// 仅清空测试快照。
  @override
  Future<void> clear() async => saved = null;

  /// 不持有持久资源。
  @override
  Future<void> close() async {}
}

/// 在明暗主题、窄屏或大字体的宿主中嵌入规则列表。
Future<NetCorgiController> mountRules(
  WidgetTester tester,
  FakeTransfer transfer, {
  bool dark = false,
  bool narrow = false,
  bool enabled = true,
  int max = 100,
  FakeStorage? storage,
  PrivacyConfig privacy = const PrivacyConfig(),
  bool strict = false,
}) async {
  if (narrow) {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final config = NetCorgiConfig(
    privacy: privacy,
    strictMock: strict,
    mock: MockConfig(transfer: transfer, maxRules: max, enableMock: enabled),
  );
  final owner = storage == null
      ? NetCorgiController(config: config)
      : await NetCorgiController.createPersistent(
          storage: storage,
          config: config,
        );
  addTearDown(owner.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(narrow ? 1.8 : 1)),
        child: child!,
      ),
      home: Scaffold(body: NetMockRuleList(controller: owner)),
    ),
  );
  return owner;
}

/// 按控件标识定位，并在需要时让目标滑入视口。
Future<void> tap(WidgetTester tester, String id) async {
  final target = find.byKey(Key(id));
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      250,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 15,
    );
  }
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// 打开指定操作，菜单本身不访问文件或剪贴板。
Future<void> menu(WidgetTester tester, [String id = 'mock-file']) async {
  await tap(tester, 'mock-more');
  await tap(tester, id);
}

/// 检查底栏操作是否允许提交。
bool canTap(WidgetTester tester, [String id = 'mock-apply']) =>
    tester.widget<FilledButton>(find.byKey(Key(id))).onPressed != null;

/// 通过系统返回事件离开当前预览。
Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}
