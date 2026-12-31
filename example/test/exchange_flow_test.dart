import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/exchange_flow.dart';

/// 在离线组件测试中使用共享商品文件，保留原有五步演练。
void main() {
  testWidgets('商品文件八步演练，取消、保存、复制与重导均不触发请求', (tester) async {
    final file = File(
      '../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json',
    );
    await exchangeFlow(tester, ProductsTransfer(file.readAsBytesSync()));
  });
}
