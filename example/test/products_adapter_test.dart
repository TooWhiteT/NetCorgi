import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_example/products_adapter.dart';

/// 验证离线基线不依赖检查器或任何网络服务。
void main() {
  test('商品接口每次传输独立计数并生成新的合成数据', () async {
    final adapter = ProductsAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    addTearDown(dio.close);
    for (var revision = 1; revision <= 2; revision++) {
      final response = await dio.get<Map<String, dynamic>>(ProductsAdapter.url);
      expect(response.data, {
        'revision': revision,
        'data': {
          'items': [
            {'name': '蓝色杯子', 'price': 39},
          ],
        },
      });
      expect(adapter.calls, revision);
    }
    await expectLater(
      dio.get('https://api.example.test/missing'),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'HTTP 状态码',
          404,
        ),
      ),
    );
    expect(adapter.calls, 3);
  });
}
