import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 固定读写时序，验证 Dio 在首次等待前已经完成扣次。
final class _Store implements RuleStorage {
  /// 模拟跨会话共享的内容。
  RuleArchive? data;

  /// 控制本次提交的完成时机。
  Completer<void>? gate;

  /// 通知测试已经开始写入。
  final writing = Completer<void>();

  /// 模拟磁盘故障。
  bool failed = false;

  /// 读取前次提交结果。
  @override
  Future<RuleArchive?> read() async => data;

  /// 仅在允许后提交。
  @override
  Future<void> write(RuleArchive archive) async {
    if (!writing.isCompleted) writing.complete();
    await gate?.future;
    if (failed) throw StateError('磁盘已满');
    data = archive;
  }

  /// 清空提交结果。
  @override
  Future<void> clear() async => data = null;

  /// 保留只读快照。
  @override
  Future<void> close() async {}
}

/// 用独立适配器核对首个请求、并发、取消和存储故障均不改变选定的动作。
void main() {
  test('冷启动首个请求可命中，耗尽后恢复 Rewrite，历史和回调不恢复', () async {
    final store = _Store();
    final first = await NetCorgi.createPersistent(storage: store);
    first.mock(path: '/a', times: 1, body: {'revision': 8});
    first.rewrite(path: '/a', fields: {'revision': 42});
    first.rewrite(onResponse: (body) => body);
    await first.close();
    final adapter = CountingAdapter();
    final next = await NetCorgi.createPersistent(storage: store);
    expect(next.rules.length, 2);
    final dio = testDio(adapter, next.interceptor());
    expect((await dio.get('/a')).data, {'revision': 8});
    expect(adapter.calls, 0);
    expect(store.data!.rules.first.remaining, 0);
    await next.close();
    final last = await NetCorgi.createPersistent(storage: store);
    addTearDown(last.dispose);
    expect(last.records, isEmpty);
    final restored = testDio(adapter, last.interceptor());
    expect((await restored.get('/a')).data, {'revision': 42});
    expect(adapter.calls, 1);
    expect(last.records.single.result?.id, last.rules.last.id);
  });

  test('提交阻塞时并发请求不会重复占用最后一次，严格模式始终零传输', () async {
    final store = _Store()
      ..data = (RuleBook()..add(Rule.mock(body: 12, times: 1))).archive()
      ..gate = Completer();
    final client = await NetCorgi.createPersistent(
      storage: store,
      config: const NetCorgiConfig(strictMock: true),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    var delivered = false;
    final first = dio.get('/').whenComplete(() => delivered = true);
    await store.writing.future;
    expect(client.rules.single.remaining, 0);
    await expectLater(dio.get('/'), throwsA(isA<DioException>()));
    expect(delivered, isFalse);
    store.gate!.complete();
    expect((await first).data, 12);
    expect(store.data!.rules.single.remaining, 0);
    expect(client.rules.single.hits, 1);
    expect(adapter.calls, 0);
  });

  test('有限次改写在提交期间取消，仍然扣次且没有底层传输', () async {
    final store = _Store()
      ..data =
          (RuleBook()..add(Rule.rewrite(fields: {'revision': 3}, times: 1)))
              .archive()
      ..gate = Completer();
    final client = await NetCorgi.createPersistent(storage: store);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    final token = CancelToken();
    final request = expectLater(
      dio.get('/', cancelToken: token),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          '取消',
          DioExceptionType.cancel,
        ),
      ),
    );
    await store.writing.future;
    token.cancel();
    store.gate!.complete();
    await request;
    await client.flushRules();
    expect(store.data!.rules.single.remaining, 0);
    expect(client.records.single.state, RequestState.cancelled);
    expect(adapter.calls, 0);
    await client.close();
  });

  test('持久化失败不将模拟异常转为真实请求', () async {
    final store = _Store()..failed = true;
    final client = await NetCorgi.createPersistent(storage: store);
    addTearDown(client.dispose);
    client.mockError(error: NetError.timeout, times: 1);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor());
    await expectLater(dio.get('/'), throwsA(isA<DioException>()));
    expect(client.controller.storageStatus, RuleStorageStatus.failed);
    expect(client.records.single.local, isTrue);
    expect(adapter.calls, 0);
  });
}
