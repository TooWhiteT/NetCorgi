import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi/net_corgi.dart';
import 'package:net_corgi/src/exchange/transfer.dart' show readMockInput;

import 'exchange_support.dart';

/// 核对字节边界与原生两阶段授权交接。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('J04 中文、四字节字符按实际 UTF-8 计量，剪贴板超限仍可选文件', () async {
    final transfer = FakeTransfer();
    const limit = MockExchange.maxClipboardBytes;
    final text = '商😀${'a' * (limit - 7)}';
    transfer.text = text;
    expect((await readMockInput(transfer, paste: true))!.length, limit);
    transfer.text = '${text}x';
    final tooLarge = throwsA(
      isA<PlatformException>().having(
        (e) => e.code,
        '原因',
        'clipboard_too_large',
      ),
    );
    await expectLater(readMockInput(transfer, paste: true), tooLarge);
    transfer.input = utf8.encode(transfer.text!);
    expect((await readMockInput(transfer, paste: false))!.length, limit + 1);
    transfer.input = Uint8List(MockExchange.maxBytes);
    expect(
      (await readMockInput(transfer, paste: false))!.length,
      MockExchange.maxBytes,
    );
    transfer.input = Uint8List(MockExchange.maxBytes + 1);
    await expectLater(
      readMockInput(transfer, paste: false),
      throwsA(
        isA<PlatformException>().having((e) => e.code, '原因', 'file_too_large'),
      ),
    );
  });

  test('原生选址取消不消费计划，复核失败释放凭证，系统未确认单独报告', () async {
    const channel = MethodChannel('dev.netcorgi/mock');
    const transfer = MockTransfer();
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    String? token;
    platform.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'folder') return token;
      expect(call.arguments['token'], 'handle');
      return null;
    });
    addTearDown(() => platform.setMockMethodCallHandler(channel, null));
    expect(
      await transfer.save(() => throw StateError('不可调用')),
      MockSaveStatus.cancelled,
    );
    token = 'handle';
    await expectLater(
      transfer.save(() => throw StateError('已过期')),
      throwsStateError,
    );
    expect(await transfer.save(() => single()), MockSaveStatus.handedOff);
    expect(calls, ['folder', 'folder', 'discard', 'folder', 'write']);
  });
}
