import 'package:flutter_test/flutter_test.dart';

import 'support/products_flow.dart';

/// 组件测试可在没有移动设备时验证整条交互路径。
void main() {
  testWidgets('通过界面完成商品五步演练和逐级返回', productsFlow);
}
