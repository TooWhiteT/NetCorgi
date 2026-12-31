import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/orders_flow.dart';

/// 仅向本次设备测试传入同一对合成文件，避免在普通应用内注册测试资源。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('M5 双端导入 Skill 订单文件并验证真实 Dio 交付', (tester) async {
    const orders = String.fromEnvironment('NET_CORGI_ORDERS');
    const updated = String.fromEnvironment('NET_CORGI_UPDATED');
    expect(orders, isNotEmpty, reason: '请传入订单文件的 Base64');
    expect(updated, isNotEmpty, reason: '请传入改价文件的 Base64');
    await ordersFlow(base64.decode(orders), base64.decode(updated));
  });
}
