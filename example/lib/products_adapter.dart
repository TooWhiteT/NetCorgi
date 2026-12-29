import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// 在内存中提供商品接口，计数只取决于实际进入适配器的请求。
final class ProductsAdapter implements HttpClientAdapter {
  /// 商品页面使用的合成接口。
  static const url = 'https://api.example.test/products';

  /// 本实例累计收到的传输次数，包含未匹配的接口。
  int get calls => _calls;

  /// 每次传输同时推进商品版本，便于观察真实响应与改写结果的区别。
  int _calls = 0;

  /// 对商品查询返回新版本，其他请求在本地返回 404。
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    _calls++;
    if (options.method != 'GET' || options.uri != Uri.parse(url)) {
      return ResponseBody.fromString('', 404);
    }
    return ResponseBody.fromString(
      jsonEncode({
        'revision': _calls,
        'data': {
          'items': [
            {'name': '蓝色杯子', 'price': 39},
          ],
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  /// 内存适配器不持有连接或其他需要释放的资源。
  @override
  void close({bool force = false}) {}
}
