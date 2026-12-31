import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/main.dart';
import 'package:net_corgi_example/products_adapter.dart';

/// 自动化时以内存代替系统选择器。在设备上可切换为真实系统输入与输出。
final class ProductsTransfer extends MockTransfer {
  /// 使用同一份商品样本作为可重复输入。
  ProductsTransfer(this.sample, {this.system = false});

  /// 共享样本字节，不打入演示应用资源。
  final Uint8List sample;

  /// 设备验收时启用真实选择器与剪贴板。
  final bool system;

  /// 记录成功交付的输出用于回验。
  Uint8List? output;

  /// 仅首次文件选择需要操作系统界面，重导复用同一文件。
  bool _picked = false;

  /// 首导通过系统选择器，重复导入复用已核对的文件。
  @override
  Future<Uint8List?> pick() async {
    if (system && !_picked) {
      final file = await super.pick();
      if (file == null) return null;
      // 平台回调可能发生在 tester.pump 仍等待期间，不在回调里启动测试断言。
      final same = listEquals(file, sample);
      debugPrint('NC_M4_INPUT bytes=${file.length} equal=$same');
      if (!same) throw StateError('请选择共享商品文件');
      _picked = true;
      return file;
    }
    return sample;
  }

  /// 设备测试只读本次主动复制的数据。
  @override
  Future<String?> paste() async =>
      system ? super.paste() : utf8.decode(output!);

  /// 只复制真实导出副本。
  @override
  Future<void> copy(Uint8List bytes) async {
    if (system) await super.copy(bytes);
    output = bytes;
  }

  /// 在系统确认选址后才取出最终字节。
  @override
  Future<MockSaveStatus> save(Uint8List Function() produce) async {
    if (system) return super.save(() => output = produce());
    output = produce();
    return MockSaveStatus.saved;
  }
}

/// 按实际页面操作执行八步演练，对照业务结果、规则、请求来源及传输次数。
Future<void> exchangeFlow(
  WidgetTester tester,
  ProductsTransfer transfer,
) async {
  final adapter = ProductsAdapter();
  final client = NetCorgi.create(
    config: NetCorgiConfig(
      theme: const ThemeConfig(locale: Locale('zh')),
      mock: MockConfig(transfer: transfer),
    ),
  );
  addTearDown(client.close);
  await tester.pumpWidget(NetCorgiExample(inspector: client, adapter: adapter));
  final totals = <int>[];

  /// 对每步独立断言，避免末尾累计数掩盖提前请求。
  void step(int calls) {
    totals.add(adapter.calls);
    expect(totals.last, calls);
  }

  /// 等待系统回调、合并通知和本地模拟延迟，失败时记录目标控件。
  Future<void> waitFor(Finder finder) async {
    for (var i = 0; i < (transfer.system ? 2400 : 80); i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (finder.evaluate().isNotEmpty) {
        await tester.pumpAndSettle();
        return;
      }
    }
    fail('等待控件超时 $finder');
  }

  /// 只在必要时滚动到目标。
  Future<void> tap(String id) async {
    final finder = find.byKey(Key(id));
    if (finder.evaluate().isEmpty) await waitFor(finder);
    if (finder.hitTestable().evaluate().isEmpty) {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// 进入绑定当前检查器的规则页。
  Future<void> rules() async {
    await tap('nc-open');
    await tap('nc-rules');
  }

  /// 从更多菜单进入交换流程。
  Future<void> menu(String id) async {
    await tap('mock-more');
    await tap(id);
  }

  /// 重新发出业务请求，额外等待可控的模拟延迟。
  Future<void> refresh(String label) async {
    await tap('nc-close');
    await tap('refresh');
    await waitFor(find.text(label));
  }

  await waitFor(find.text('版本 1'));
  expect(find.text('蓝色杯子'), findsOneWidget);
  expect(find.text('¥39'), findsOneWidget);
  step(1);
  await rules();
  await menu('mock-file');
  await tap('mock-cancel');
  expect(client.rules, isEmpty);
  await menu('mock-file');
  await tap('mock-apply');
  expect(client.rules, hasLength(3));
  expect(client.rules.where((r) => r.enabled), hasLength(1));
  expect(client.records, hasLength(1));
  step(1);
  await refresh('版本 101');
  expect(find.text('绿色杯子'), findsOneWidget);
  expect(find.text('¥19'), findsOneWidget);
  expect(client.records.first.local, isTrue);
  step(1);
  await rules();
  final empty = client.rules[1].id;
  await tap('toggle-$empty');
  await refresh('暂无商品');
  expect(client.rules[1].remaining, 0);
  step(1);
  await rules();
  await menu('mock-file');
  expect(find.text('完成'), findsOneWidget);
  await tap('mock-apply');
  await refresh('绿色杯子');
  expect(client.rules[1].remaining, 0);
  step(1);
  await rules();
  final timeout = client.rules[2].id;
  await tap('toggle-$timeout');
  await refresh('加载失败，请刷新重试');
  expect(client.records.first.error, NetError.timeout);
  expect(client.records.first.local, isTrue);
  step(1);
  await rules();
  await tap('toggle-$timeout');
  await menu('mock-export');
  await tap('mock-review');
  await tap('mock-save');
  await waitFor(find.byKey(const Key('mock-more')));
  final saved = transfer.output!;
  final doc = const MockExchange().decode(saved);
  expect(doc.rules.map((r) => r.enabled), [true, false, false]);
  expect(doc.rules.map((r) => r.key), client.rules.map((r) => r.externalKey));
  await menu('mock-export');
  await tap('mock-review');
  await tap('mock-copy');
  await waitFor(find.byKey(const Key('mock-more')));
  expect(listEquals(saved, transfer.output), isTrue);
  await menu('mock-paste');
  await waitFor(find.text('完成'));
  await tap('mock-apply');
  expect(client.rules, hasLength(3));
  expect(client.rules[1].remaining, 0);
  expect(client.records, hasLength(5));
  step(1);
  await tap('toggle-rules');
  await refresh('版本 2');
  expect(find.text('蓝色杯子'), findsOneWidget);
  expect(find.text('¥39'), findsOneWidget);
  step(2);
  expect(totals, [1, 1, 1, 1, 1, 1, 1, 2]);
  debugPrint('NC_M4_FLOW $totals bytes=${saved.length}');
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}
