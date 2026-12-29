import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../tool/build_production.dart';

/// 不发起实际构建，单独验证生产脚本拒绝内测参数的逻辑。
void main() {
  test('R01 生产构建拒绝直接、环境和编码形式的内测开关', () {
    const key = 'NET_CORGI_INTERNAL';
    const android = ['apk'];
    expect(productionAllowed(android, {}), isTrue);
    expect(productionAllowed(['ios', '--no-codesign'], {}), isTrue);
    expect(productionAllowed(['apk', '--dart-define=$key=true'], {}), isFalse);
    expect(
      productionAllowed(['apk', '--dart-define-from-file=x'], {}),
      isFalse,
    );
    expect(productionAllowed(android, {key: 'true'}), isFalse);
    expect(
      productionAllowed(android, {
        'DART_DEFINES': base64.encode(utf8.encode('$key=true')),
      }),
      isFalse,
    );
  });
}
