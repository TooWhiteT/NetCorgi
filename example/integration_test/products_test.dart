import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/products_flow.dart';

/// 在真实移动端渲染和原生键盘环境中复验商品示例。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('移动端商品页五步演练', productsFlow);
}
