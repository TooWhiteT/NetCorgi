import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_example/products_adapter.dart';
import 'package:net_corgi_example/products_model.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';

import '../test/support/exchange_flow.dart';
import 'support/exchange_performance.dart';

/// 只在本测试使用独立的持久化命名空间。
Future<NetCorgiClient> _open() => NetCorgi.createPersistent(
  storage: SqliteRuleStorage(namespace: 'm4_exchange'),
);

/// 启动后首个请求核对已耗尽项和本机身份，成功后清理该测试库。
Future<void> _restore(NetCorgiClient client, List<int> bytes) async {
  final model = ProductsModel(ProductsAdapter(), inspector: client);
  try {
    expect(client.rules[1].remaining, 0);
    await model.refresh();
    expect(model.revision, 101);
    expect(model.items.single.name, '绿色杯子');
    expect(model.adapter.calls, 0);
    final owner = client.controller;
    final again = await owner.applyMockImport(owner.previewMockImport(bytes));
    expect(again.result!.unchanged, 3);
    expect(client.rules, hasLength(3));
    expect(client.rules[1].remaining, 0);
    debugPrint('NC_M4_RESTORED revision=101 calls=0 remaining=0 unchanged=3');
  } finally {
    model.dispose();
    expect(await client.close(clearStorage: true), isTrue);
  }
}

/// 原生文件选择需要按演练说明操作。自动化默认使用内存传输与真实 SQLite。
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (Platform.isIOS) {
    // iOS 会在首屏挂载时更新系统语义树。先绘制空白帧，再让测试记录句柄基线。
    setUpAll(() async {
      final policy = binding.framePolicy;
      binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
      try {
        runApp(const SizedBox.shrink());
        await binding.waitUntilFirstFrameRasterized.timeout(
          const Duration(seconds: 10),
        );
        await binding.endOfFrame;
      } finally {
        binding.framePolicy = policy;
      }
    });
  }
  testWidgets('移动端商品交换与 SQLite 冷启动', (tester) async {
    const system = bool.fromEnvironment('NET_CORGI_SYSTEM_FILES');
    const sample = String.fromEnvironment('NET_CORGI_SAMPLE');
    expect(sample, isNotEmpty, reason: '请通过 NET_CORGI_SAMPLE 传入共享商品文件的 Base64');
    final bytes = base64.decode(sample);
    if (const bool.fromEnvironment('NET_CORGI_CHECK_IO')) {
      await _checkLocalFiles(bytes);
    }
    final client = await _open();
    addTearDown(client.close);
    expect(client.controller.storageStatus, RuleStorageStatus.saved);
    if (client.rules.isNotEmpty) {
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pumpAndSettle();
      await _restore(client, bytes);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('已恢复绿色杯子，传输 0 次'))),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      return;
    }

    const peer = String.fromEnvironment('NET_CORGI_PEER');
    if (peer.isNotEmpty) await _verifyPeer(base64.decode(peer), bytes);

    if (system) {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('请取消首次文件选择'))),
      );
      await tester.pumpAndSettle();
      debugPrint('NC_M4_CANCEL');
      expect(await const MockTransfer().pick(), isNull);
      await tester.pump(const Duration(seconds: 1));
      expect(client.rules, isEmpty);
      debugPrint('NC_M4_PICK');
    }

    await exchangeFlow(tester, ProductsTransfer(bytes, system: system));
    if (system &&
        Platform.isAndroid &&
        const bool.fromEnvironment('NET_CORGI_REMOVE_DIRECTORY')) {
      await _missingDirectory(bytes);
    }
    final owner = client.controller;
    final result = await owner.applyMockImport(owner.previewMockImport(bytes));
    expect(result.status, MockImportStatus.saved);
    final model = ProductsModel(ProductsAdapter(), inspector: client);
    try {
      await model.refresh();
      expect(model.revision, 101);
      owner.toggleRule(client.rules[1].id, true);
      await model.refresh();
      expect(model.revision, 102);
      expect(model.items, isEmpty);
      expect(client.rules[1].remaining, 0);
      expect(model.adapter.calls, 0);
      expect(await client.flushRules(), isTrue);
    } finally {
      model.dispose();
      expect(await client.close(), isTrue);
    }
    await measureExchange(tester, bytes);
    debugPrint('NC_M4_SAVED remaining=0');
    // 真机演练保留独立命名空间，第二次启动同一个测试应用时验证进程重建。
    if (!system && !const bool.fromEnvironment('NET_CORGI_RESTART')) {
      await _restore(await _open(), bytes);
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}

/// 在新内存表导入对端实际保存的文件，按明确的相对顺序、开关和原始定义验收。
Future<void> _verifyPeer(List<int> peer, List<int> sample) async {
  final owner = NetCorgiController();
  try {
    final imported = await owner.applyMockImport(owner.previewMockImport(peer));
    expect(imported.result!.added, 3);
    expect(owner.rules.map((r) => r.enabled), [true, false, false]);
    expect(owner.rules.map((r) => r.hits), [0, 0, 0]);
    final comparison = owner.previewMockImport(sample);
    expect(comparison.orderDiffers, isFalse);
    expect(comparison.summary.unchanged, 3);
    comparison.cancel();
    debugPrint('NC_M4_PEER order=true switches=100 unchanged=3');
  } finally {
    owner.dispose();
  }
}

/// 仅在独立的 Android 演练中给外部测试工具留出移走空目录的时间，模拟外部存储断开。
Future<void> _missingDirectory(List<int> bytes) async {
  debugPrint('NC_M4_CHOOSE_EMPTY');
  await expectLater(
    const MockTransfer().save(() {
      debugPrint('NC_M4_MOVE_EMPTY');
      sleep(const Duration(seconds: 3));
      return Uint8List.fromList(bytes);
    }),
    throwsA(isA<PlatformException>().having((e) => e.code, '写入错误', 'io')),
  );
  debugPrint('NC_M4_WRITE_FAILED original=true');
}

/// 在专用模拟器显式启用。使用临时目录和系统剪贴板，无需授予宿主其他目录的访问权限。
Future<void> _checkLocalFiles(Uint8List sample) async {
  final folder = await Directory.systemTemp.createTemp('nc-m6-');
  final owner = NetCorgiController();
  try {
    final source = await File('${folder.path}/input.json').writeAsBytes(sample);
    final outcome = await owner.applyMockImport(
      owner.previewMockImport(await source.readAsBytes()),
    );
    expect(outcome.result!.added, 3);
    final saved = owner.exportMocks(owner.previewMockExport(name: '商品'));
    final target = await File('${folder.path}/out.json')
        .writeAsBytes(saved, flush: true);
    final raw = await target.readAsBytes();
    expect(raw, saved);
    const transfer = MockTransfer();
    await transfer.copy(raw);
    final pasted = await transfer.paste();
    expect(pasted, utf8.decode(saved));
    expect(owner.previewMockImport(utf8.encode(pasted!)).summary.unchanged, 3);
    debugPrint('NC_M6_IO localFile=${raw.length} clipboard=true unchanged=3');
  } finally {
    owner.dispose();
    await folder.delete(recursive: true);
  }
}
