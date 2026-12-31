import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi/net_corgi.dart';

import 'exchange_support.dart';

/// 将同一合法文件补上 JSON 空白以触发移动端后台路径。
Uint8List _large() {
  final bytes = single();
  return Uint8List(MockExchange.maxClipboardBytes + 1)
    ..setAll(0, bytes)
    ..fillRange(bytes.length, MockExchange.maxClipboardBytes + 1, 32);
}

/// 验证后台只做纯数据处理，预览仍受当前实例生命周期与策略限制。
void main() {
  test('后台解析后在本机复核隐私，错误对象跨 isolate 保留字段诊断', () async {
    var allowed = true;
    final owner = NetCorgiController(
      config: NetCorgiConfig(privacy: PrivacyConfig(allowPath: (_) => allowed)),
    );
    addTearDown(owner.dispose);
    final input = _large();
    final pending = owner.previewMockImportAsync(input);
    allowed = false;
    await expectLater(pending, throwsA(isA<MockExchangeException>()));
    allowed = true;
    final valid = await owner.previewMockImportAsync(input);
    expect(valid.summary.added, 1);
    input.last = 33;
    await expectLater(
      owner.previewMockImportAsync(input),
      throwsA(
        isA<MockExchangeException>().having((e) => e.issues, '诊断', isNotEmpty),
      ),
    );
    expect(valid.isCurrent, isTrue);
    expect(owner.rules, isEmpty);
  });

  test('迟到的大文件不能覆盖更新的预览，取消或重建后不签发计划', () async {
    final owner = NetCorgiController();
    addTearDown(owner.dispose);
    final input = _large();
    final old = owner.previewMockImportAsync(input);
    final latest = owner.previewMockImport(sample());
    await expectLater(old, throwsStateError);
    expect(latest.isCurrent, isTrue);
    var left = false;
    final cancelled = owner.previewMockImportAsync(
      input,
      cancelled: () => left,
    );
    left = true;
    await expectLater(cancelled, throwsStateError);
    expect(latest.isCurrent, isTrue);
    final stale = owner.previewMockImportAsync(input);
    owner.setEnabled(false);
    owner.setEnabled(true);
    await expectLater(stale, throwsStateError);
    expect(owner.rules, isEmpty);
  });
}
