import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/import_cost.dart';

/// 计时受机器负载影响，输出分布供同环境比较，不以单次时长判断功能正确性。
void main() {
  test('大正文与多节点的四组勾选和存储预检', () async {
    await measureImport(
      File(
        '../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json',
      ).readAsBytesSync(),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
