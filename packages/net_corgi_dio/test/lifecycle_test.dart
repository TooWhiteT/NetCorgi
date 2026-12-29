import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 验证单次完成、组合拦截器和检查器释放之间的行为。
void main() {
  testWidgets('C04 延迟 Mock 取消后只交付一次，计时器到期不再写记录', (tester) async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    final token = CancelToken();
    var errors = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) {
          errors++;
          handler.next(error);
        },
      ),
    );
    client.mock(delay: const Duration(seconds: 30), times: 1);
    final delivery = expectLater(
      dio.get('/delay', cancelToken: token),
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          '宿主错误类型',
          DioExceptionType.cancel,
        ),
      ),
    );
    await tester.pump(Duration.zero);
    expect(client.records.single.state, RequestState.pending);
    token.cancel('测试取消');
    await tester.pump(Duration.zero);
    await delivery;
    final cancelled = client.records.single;
    expect(cancelled.state, RequestState.cancelled);
    expect(cancelled.result?.reason, 'cancelled');
    await tester.pump(const Duration(minutes: 1));
    expect(client.records.single, same(cancelled));
    expect(client.rules.single.hits, 1);
    expect(adapter.calls, 0);
    expect(errors, 1);
  });

  testWidgets('共享取消令牌只结束仍在等待的本地与真实尝试', (tester) async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final pending = Completer<ResponseBody>();
    final adapter = CountingAdapter(respond: (_, stream) => pending.future);
    final dio = testDio(adapter, client.interceptor());
    final token = CancelToken();
    client.mock(path: '/ok', body: 1);
    client.mock(path: '/delay', delay: const Duration(hours: 1));
    final ok = dio.get('/ok', cancelToken: token);
    await tester.pump(Duration.zero);
    expect((await ok).data, 1);
    final responses = [
      for (final path in ['/delay', '/real', '/another'])
        expectLater(
          dio.get(path, cancelToken: token),
          throwsA(
            isA<DioException>().having(
              (error) => error.type,
              '取消类型',
              DioExceptionType.cancel,
            ),
          ),
        ),
    ];
    await tester.pump(Duration.zero);
    expect(adapter.calls, 2);
    token.cancel();
    await tester.pump(Duration.zero);
    await Future.wait(responses);
    pending.complete(ResponseBody.fromString('ok', 200));
    await tester.pump(Duration.zero);
    expect(
      client.records.where((r) => r.state == RequestState.cancelled),
      hasLength(3),
    );
    expect(client.records.last.state, RequestState.completed);
  });

  test('D02 认证先修改路径，重复安装只改写一次，不覆盖宿主附加数据', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter();
    final dio = testDio(adapter);
    final inspector = client.interceptor(name: 'API');
    dio.interceptors.addAll([
      InterceptorsWrapper(
        onRequest: (options, handler) {
          options.path = '/products';
          options.extra['session'] = 'host';
          handler.next(options);
        },
      ),
      inspector,
      inspector,
      client.interceptor(name: 'Duplicate'),
    ]);
    client.rewrite(
      path: '/products',
      onResponse: (body) {
        final data = body as Map;
        data['revision'] = (data['revision'] as int) + 1;
        return data;
      },
    );
    final response = await dio.get('/before');
    expect(response.data, {'revision': 2});
    expect(response.requestOptions.extra, {'session': 'host'});
    expect(adapter.calls, 1);
    expect(client.rules.single.hits, 1);
    expect(client.records.single.client, 'API');
    expect(client.records.single.uri.path, '/products');
  });

  test('D02 重试复用同一请求参数也重新匹配，第二次尝试本地结束', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter(
      respond: (_, stream) => ResponseBody.fromString('error', 503),
    );
    final dio = testDio(adapter, client.interceptor());
    var retries = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) async {
          if (retries++ != 0) {
            handler.next(error);
            return;
          }
          client.mock(path: '/products', times: 1, body: {'retry': true});
          handler.resolve(await dio.fetch(error.requestOptions));
        },
      ),
    );
    final response = await dio.get('/products');
    expect(response.data, {'retry': true});
    expect(retries, 1);
    expect(client.rules.single.hits, 1);
    expect(client.records, hasLength(2));
    expect(client.records.first.local, isTrue);
    expect(client.records.last.error, NetError.http);
    expect(client.records.first.id, isNot(client.records.last.id));
    expect(adapter.calls, 1);
  });

  testWidgets('D02 缓存提前结束不传输，跳过结束回调的记录按期标记未知', (tester) async {
    final client = NetCorgi.create(
      config: const NetCorgiConfig(pendingTimeout: Duration(seconds: 2)),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter);
    final cache = InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: 7),
        );
      },
    );
    dio.interceptors.addAll([cache, client.interceptor()]);
    final before = dio.get('/products');
    await tester.pump(Duration.zero);
    expect((await before).data, 7);
    expect(client.records, isEmpty);
    dio.interceptors.remove(cache);
    dio.interceptors.add(cache);
    final after = dio.get('/products');
    await tester.pump(Duration.zero);
    expect((await after).data, 7);
    expect(client.records.single.state, RequestState.pending);
    await tester.pump(const Duration(seconds: 2));
    expect(client.records.single.state, RequestState.unknown);
    expect(adapter.calls, 0);
  });

  test('立即 Mock 已生成但还未交付时销毁，宿主只收到取消', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    client.mock(body: {'revision': 1});
    // 开始记录的通知排在本地响应交付前，覆盖零延迟的微任务窗口。
    final listener = client.controller.engine!.store.changes.listen((_) {
      client.dispose();
    });
    addTearDown(listener.cancel);
    await expectLater(
      dio.get('/products'),
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          '释放时返回取消',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(client.records, isEmpty);
    expect(adapter.calls, 0);
  });

  test('销毁实例立即取消延迟模拟，不接管或关闭宿主客户端', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter();
    final dio = testDio(adapter, client.interceptor());
    client.mock(delay: const Duration(hours: 1));
    final started = client.controller.engine!.store.changes.first;
    final result = expectLater(
      dio.get('/products'),
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          '取消类型',
          DioExceptionType.cancel,
        ),
      ),
    );
    await started;
    client.dispose();
    await result;
    expect(adapter.calls, 0);
    expect((await dio.get('/products')).data, {'revision': 1});
    expect(client.records, isEmpty);
    expect(client.rules, isEmpty);
  });

  for (final action in ['清空历史', '停用再开启', '销毁']) {
    test('P02 在途真实请求遇到$action，宿主收到结果，旧记录不回流', () async {
      final client = NetCorgi.create();
      addTearDown(client.dispose);
      final entered = Completer<void>();
      final pending = Completer<ResponseBody>();
      final adapter = CountingAdapter(
        respond: (_, stream) {
          entered.complete();
          return pending.future;
        },
      );
      final dio = testDio(adapter, client.interceptor());
      client.rewrite(fields: {'price': 19});
      final response = dio.get('/products');
      await entered.future;
      expect(client.records.single.state, RequestState.pending);
      switch (action) {
        case '清空历史':
          client.clearRecords();
        case '停用再开启':
          client.setEnabled(false);
          client.setEnabled(true);
        case '销毁':
          client.dispose();
      }
      pending.complete(
        ResponseBody.fromString(
          '{"price":39}',
          200,
          headers: {
            'content-type': ['application/json'],
          },
        ),
      );
      expect((await response).data['price'], action == '清空历史' ? 19 : 39);
      expect(client.records, isEmpty);
      expect(client.rules, hasLength(action == '清空历史' ? 1 : 0));
      expect(adapter.calls, 1);
    });
  }
}
