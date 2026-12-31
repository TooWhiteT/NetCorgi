import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/orders_flow.dart';

/// 直接读取分发目录中实际生成的文件，避免测试自行拼装成功响应。
void main() {
  test('M5 订单列表与详情、严格模式、备选切换和改价重导', () async {
    final orders = File('../skills/netcorgi-mock/assets/orders.netcorgi.json');
    final updated = File(
      '../tool/netcorgi_mock/fixtures/orders.updated.netcorgi.json',
    );
    await ordersFlow(await orders.readAsBytes(), await updated.readAsBytes());
  });
}
