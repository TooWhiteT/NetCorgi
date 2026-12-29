import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 验证 Mock 的本地交付分支与严格模式的传输约束。
void main() {
  test('D01 本地响应与异常遵循宿主状态码策略，执行后续拦截链', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter);
    final options = <RequestOptions>[];
    final successes = <Response<dynamic>>[];
    final failures = <DioException>[];
    dio.interceptors.addAll([
      InterceptorsWrapper(
        onRequest: (request, handler) {
          options.add(request);
          handler.next(request);
        },
      ),
      client.interceptor(),
      InterceptorsWrapper(
        onResponse: (response, handler) {
          successes.add(response);
          handler.next(response);
        },
        onError: (err, handler) {
          failures.add(err);
          handler.next(err);
        },
      ),
    ]);
    client.mock(path: '/ok', body: {'items': []});
    client.mock(path: '/busy', statusCode: 503, body: {'retry': true});
    client.mockError(path: '/timeout', error: NetError.timeout);
    client.mockError(path: '/offline', error: NetError.connection);

    final ok = await dio.get<Map<String, dynamic>>('/ok');
    expect(ok.data, {'items': []});
    expect(ok.headers.value(Headers.contentTypeHeader), 'application/json');
    expect(ok.requestOptions, same(options.first));
    final accepted = await dio.get(
      '/busy',
      options: Options(validateStatus: (s) => s == 503),
    );
    expect(accepted.statusCode, 503);
    expect(accepted.data, {'retry': true});
    for (final retain in [false, true]) {
      await expectLater(
        dio.get('/busy', options: Options(receiveDataWhenStatusError: retain)),
        throwsA(isA<DioException>()),
      );
      final error = failures.last;
      expect(error.requestOptions, same(options.last));
      expect(error.type, DioExceptionType.badResponse);
      expect(error.response?.statusCode, 503);
      expect(error.response?.data, retain ? {'retry': true} : null);
      expect(client.records.first.delivered?.body, error.response?.data);
      expect(client.records.first.error, NetError.http);
    }
    for (final (path, type, category) in [
      ('/timeout', DioExceptionType.receiveTimeout, NetError.timeout),
      ('/offline', DioExceptionType.connectionError, NetError.connection),
    ]) {
      await expectLater(dio.get(path), throwsA(isA<DioException>()));
      expect(failures.last.requestOptions, same(options.last));
      expect(failures.last.type, type);
      expect(client.records.first.error, category);
    }
    expect(successes.map((e) => e.statusCode), [200, 503]);
    expect(failures, hasLength(4));
    expect(client.records, hasLength(6));
    expect(client.records.every((e) => e.local), isTrue);
    expect(client.rules.map((rule) => rule.hits), [1, 3, 1, 1]);
    expect(adapter.calls, 0);
  });

  test('D01 文本请求收到独立字符串，本地处理失败不发出真实请求', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    client.mock(path: '/text', contentType: 'text/plain', body: '示例');
    client.mock(body: {'items': []});
    expect((await dio.get<String>('/text')).data, '示例');
    expect((await dio.get<String>('/json')).data, '{"items":[]}');
    final response = await dio.get<Map<String, dynamic>>('/json');
    response.data!['items'].add(1);
    expect((await dio.get('/json')).data, {'items': []});
    for (final options in [
      Options(validateStatus: (_) => throw StateError('策略执行失败')),
      Options(responseType: ResponseType.stream),
    ]) {
      await expectLater(
        dio.get('/json', options: options),
        throwsA(isA<DioException>().having((e) => e.error, '分类', 'mockFailed')),
      );
      expect(client.records.first.error, NetError.local);
      expect(client.records.first.result?.success, isFalse);
    }
    expect(adapter.calls, 0);
  });

  test('C02 二十个请求并发争用延迟规则，只有一次命中', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter();
    final dio = testDio(adapter, client.interceptor(name: 'API'));
    client.mock(
      client: 'API',
      scheme: 'https',
      host: 'api.example.test',
      port: 443,
      method: 'get',
      path: '/products',
      query: {
        'page': ['1'],
      },
      times: 1,
      body: {'revision': 0},
      delay: const Duration(milliseconds: 10),
    );
    final responses = await Future.wait(
      List.generate(20, (_) => dio.get('/products?page=1')),
    );
    expect(
      responses.map((r) => r.data['revision']),
      unorderedEquals(List.generate(20, (i) => i)),
    );
    expect(client.records.where((r) => r.local), hasLength(1));
    expect(client.records, hasLength(20));
    expect(client.rules.single.hits, 1);
    expect(adapter.calls, 19);
  });

  test('严格模式只交付本地结果，关闭模拟或销毁时也禁止传输', () async {
    final sandbox = NetCorgi.create(
      config: const NetCorgiConfig(strictMock: true),
    );
    addTearDown(sandbox.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, sandbox.interceptor());
    sandbox.mock(path: '/products', body: {'revision': 1});
    sandbox.rewrite(path: '/rewrite', fields: {'price': 19});
    expect((await dio.get('/products')).data, {'revision': 1});
    expect(sandbox.records.single.local, isTrue);
    for (final (path, reason) in [
      ('/missing', 'unmatched'),
      ('/rewrite', 'rewriteBlocked'),
      ('/products', 'mockDisabled'),
      ('/products', 'inactive'),
    ]) {
      if (reason == 'mockDisabled') sandbox.disableMock();
      if (reason == 'inactive') sandbox.dispose();
      await expectLater(
        dio.get(path),
        throwsA(isA<DioException>().having((e) => e.error, '失败原因', reason)),
      );
      if (reason != 'inactive') {
        expect(sandbox.records.first.error, NetError.local);
        expect(sandbox.records.first.state, RequestState.failed);
      }
      expect(adapter.calls, 0);
    }
  });

  test('严格模式忽略采集时仍匹配规则或拒绝放行', () async {
    final client = NetCorgi.create(
      config: const NetCorgiConfig(
        strictMock: true,
        privacy: PrivacyConfig(clients: {}),
      ),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    client.mock(path: '/products', body: 10);
    expect((await dio.get('/products')).data, 10);
    await expectLater(
      dio.get('/missing'),
      throwsA(isA<DioException>().having((e) => e.error, '失败原因', 'unmatched')),
    );
    expect(client.records, isEmpty);
    expect(client.rules.single.hits, 1);
    expect(adapter.calls, 0);
  });
}
