import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只连接内存适配器，自动在用例结束时释放客户端。
Dio testDio(CountingAdapter adapter, [Interceptor? interceptor]) {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'))
    ..httpClientAdapter = adapter;
  if (interceptor != null) dio.interceptors.add(interceptor);
  addTearDown(dio.close);
  return dio;
}

/// 用合成数据代替网络传输，并在拦截器之外核对调用次数。
final class CountingAdapter implements HttpClientAdapter {
  /// 默认返回递增的版本号，也允许通过 [respond] 控制响应或消费上传流。
  CountingAdapter({this.respond}) : _strict = false;

  /// 严格模式下即使宿主拦截器吞掉异常，测试结束时也会检查是否发生传输。
  CountingAdapter.strict() : respond = null, _strict = true {
    addTearDown(() => expect(calls, 0, reason: '严格模式应始终在本地结束'));
  }

  /// 接收未被拦截的请求及 Dio 生成的字节流。
  final FutureOr<ResponseBody> Function(RequestOptions, Stream<Uint8List>?)?
  respond;

  /// 禁止进入传输层时使用。
  final bool _strict;

  /// 已进入传输层的次数，包含失败请求。
  int calls = 0;

  /// 先递增计数，再返回测试结果或立即拒绝意外的传输。
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    if (_strict) fail('检测到意外的底层传输');
    if (respond != null) return respond!(options, requestStream);
    return ResponseBody.fromString(
      jsonEncode({'revision': calls}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  /// 无外部连接需要关闭。
  @override
  void close({bool force = false}) {}
}
