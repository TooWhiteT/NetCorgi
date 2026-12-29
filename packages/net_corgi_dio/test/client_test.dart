import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 用公共入口验证无界面接入、并发来源和异常映射。
void main() {
  test('停用时跳过规则参数处理和采集，宿主独立完成请求', () async {
    final client = NetCorgi.create(
      config: const NetCorgiConfig(enabled: false),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter();
    final dio = testDio(adapter, client.interceptor());
    expect(client.mock(statusCode: 1, times: 0), isNull);
    expect(client.mockError(error: NetError.parse), isNull);
    expect(client.rewrite(), isNull);
    expect((await dio.get('/products')).data, {'revision': 1});
    expect(client.records, isEmpty);
    expect(client.rules, isEmpty);
    expect(client.controller.engine, isNull);
    expect(adapter.calls, 1);
  });

  test('C01 同一路径乱序结束时按尝试关联客户端，保留宿主 extra', () async {
    NetCorgi.configure(const NetCorgiConfig());
    addTearDown(NetCorgi.dispose);
    final pending = Completer<ResponseBody>();
    final entered = Completer<void>();
    final apiTransport = CountingAdapter(
      respond: (options, stream) {
        entered.complete();
        return pending.future;
      },
    );
    final fileTransport = CountingAdapter();
    final api = testDio(apiTransport, NetCorgi.interceptor(name: 'API'));
    final files = testDio(fileTransport, NetCorgi.interceptor(name: 'Files'));
    final opaque = Object();
    final waiting = api.get<String>(
      '/products',
      options: Options(extra: {'host': opaque}),
    );
    await entered.future;
    final first = NetCorgi.records.single;
    expect(first.client, 'API');
    expect(first.state, RequestState.pending);
    final second = await files.get('/products');
    expect(second.data, {'revision': 1});
    expect(NetCorgi.records.first.client, 'Files');
    expect(NetCorgi.records.first.state, RequestState.completed);
    expect(NetCorgi.records.last.state, RequestState.pending);
    pending.complete(ResponseBody.fromString('OK', 201));
    final response = await waiting;
    expect(response.data, 'OK');
    expect(response.requestOptions.extra, {'host': same(opaque)});
    final records = NetCorgi.records;
    expect(records.map((e) => e.id).toSet(), hasLength(2));
    expect(records.last.id, first.id);
    expect(records.last.statusCode, 201);
    expect(records.first.statusCode, 200);
    expect(records.last.elapsed, greaterThanOrEqualTo(records.first.elapsed));
    expect((apiTransport.calls, fileTransport.calls), (1, 1));
  });

  test('独立客户端、默认实例和未安装拦截器的请求各自独立', () async {
    final sandbox = NetCorgi.create();
    addTearDown(sandbox.dispose);
    addTearDown(NetCorgi.dispose);
    final transport = CountingAdapter();
    final dio = testDio(transport, NetCorgi.interceptor());
    final privateDio = testDio(transport, sandbox.interceptor());
    final bare = testDio(transport);
    NetCorgi.mock(body: 100);
    expect((await dio.get('/')).data, 100);
    expect((await privateDio.get('/')).data, {'revision': 1});
    expect((await bare.get('/')).data, {'revision': 2});
    expect(NetCorgi.records.single.local, isTrue);
    expect(sandbox.records.single.local, isFalse);
    expect(sandbox.rules, isEmpty);
    NetCorgi.dispose();
    NetCorgi.mock(body: 200);
    expect((await dio.get('/')).data, {'revision': 3});
    expect(NetCorgi.records, isEmpty);
    expect(transport.calls, 3);
  });

  for (final (type, expected) in [
    (DioExceptionType.connectionError, NetError.connection),
    (DioExceptionType.badCertificate, NetError.certificate),
    (DioExceptionType.connectionTimeout, NetError.timeout),
    (DioExceptionType.receiveTimeout, NetError.timeout),
    (DioExceptionType.sendTimeout, NetError.timeout),
    (DioExceptionType.transformTimeout, NetError.timeout),
    (DioExceptionType.unknown, NetError.parse),
  ]) {
    test('真实 ${type.name} 分类并保留宿主异常对象', () async {
      final client = NetCorgi.create();
      addTearDown(client.dispose);
      late DioException original;
      final adapter = CountingAdapter(
        respond: (options, stream) {
          original = DioException(
            requestOptions: options,
            type: type,
            error: const FormatException('敏感文本'),
          );
          throw original;
        },
      );
      final dio = testDio(adapter, client.interceptor());
      try {
        await dio.get('/');
        fail('应返回原始 Dio 异常');
      } on DioException catch (error) {
        expect(error, same(original));
      }
      expect(client.records.single.error, expected);
      expect(client.records.single.state, RequestState.failed);
      expect(adapter.calls, 1);
    });
  }

  test('真实 HTTP 失败记录状态和响应正文，错误链仍收到原内容', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter(
      respond: (options, stream) => ResponseBody.fromString(
        '{"unavailable":true}',
        503,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );
    final dio = testDio(adapter, client.interceptor());
    await expectLater(
      dio.get('/products'),
      throwsA(
        isA<DioException>().having((e) => e.response?.data, '错误正文', {
          'unavailable': true,
        }),
      ),
    );
    final record = client.records.single;
    expect(record.error, NetError.http);
    expect(record.statusCode, 503);
    expect(record.original?.body, {'unavailable': true});
    expect(adapter.calls, 1);
  });
}
