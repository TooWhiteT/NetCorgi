import 'package:fake_async/fake_async.dart';
import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 测试显示时钟可以倒退，耗时只依赖虚拟单调时间。
final class _Clock extends NetClock {
  /// 使用 [async] 提供的可控单调时间。
  _Clock(this.async);

  /// 单元测试的调度环境。
  final FakeAsync async;

  /// 模拟时钟回拨。
  @override
  DateTime now() => DateTime.utc(2026).subtract(async.elapsed);

  /// 虚拟时间不需要真实等待。
  @override
  Duration elapsed() => async.elapsed;
}

/// 统一构造合成请求，避免测试接触真实网络。
NetRequest _request([String client = 'API']) => NetRequest(
  client: client,
  method: 'GET',
  uri: Uri.https('api.example.test', '/products'),
);

/// 通过纯 Dart 公共入口验证规则、历史与计时器协作。
void main() {
  test('C01 乱序成功和失败分别计时，过期记录不影响宿主', () {
    fakeAsync((time) {
      final engine = NetCorgiEngine(
        clock: _Clock(time),
        pendingTimeout: const Duration(seconds: 5),
      );
      final NetCorgiAdapter adapter = engine;
      final first = adapter.start(_request());
      time.elapse(const Duration(seconds: 1));
      final second = adapter.start(_request('Files'));
      final missing = adapter.start(_request());
      second.finish(error: NetError.connection);
      time.elapse(const Duration(seconds: 2));
      const ok = NetResponse(statusCode: 200, body: {'value': 2});
      expect(first.finish(response: ok), same(ok));
      final records = engine.store.records;
      expect(records.last.elapsed.inSeconds, 3);
      expect(records.last.client, 'API');
      expect(records.last.slow, isTrue);
      expect(records[1].error, NetError.connection);
      expect(records[1].client, 'Files');
      expect(records[1].startedAt.isBefore(records.last.startedAt), isTrue);
      time.elapse(const Duration(seconds: 3));
      expect(missing.finish(response: ok), same(ok));
      expect(engine.store.records.first.state, RequestState.unknown);
      engine.dispose();
      expect(time.nonPeriodicTimerCount, 0);
    });
  });

  test('严格模式拒绝未匹配、仅改写和关闭干预的请求，允许本地异常', () async {
    final engine = NetCorgiEngine(strictMock: true);
    addTearDown(engine.dispose);

    /// 各种失败只产生一次本地结果。
    Future<void> reject(String reason) async {
      final attempt = engine.start(_request());
      expect(attempt.local, isTrue);
      final result = await attempt.resolveLocal();
      expect(result.reason, reason);
      attempt.finish(error: result.error);
      expect(engine.store.records.first.error, NetError.local);
      expect(engine.store.records.first.local, isTrue);
    }

    await reject('unmatched');
    engine.book.add(Rule.rewrite(fields: {'price': 1}));
    await reject('rewriteBlocked');
    engine.book.enabled = false;
    await reject('mockDisabled');
    engine.book.clear();
    engine.book.enabled = true;
    engine.book.add(Rule.mockError(error: NetError.timeout));
    final local = engine.start(_request());
    final result = await local.resolveLocal();
    expect(result.error, NetError.timeout);
    local.finish(error: result.error);
    expect(engine.store.records.first.result!.success, isTrue);
  });

  test('C02 满额或暂停仍执行规则，旧版本只影响已选中的尝试', () async {
    final engine = NetCorgiEngine(store: RecordStore(maxRecords: 1));
    addTearDown(engine.dispose);
    final inFlight = engine.start(_request());
    final rule = engine.book.add(Rule.mock(body: 1, times: 1));
    final attempts = List.generate(20, (_) => engine.start(_request()));
    expect(attempts.where((a) => a.local), hasLength(1));
    engine.book.replace(rule.id, Rule.mock(body: 2));
    expect((await attempts.first.resolveLocal()).response!.body, 1);
    for (final attempt in attempts) {
      attempt.finish(response: const NetResponse(statusCode: 200));
    }
    expect(engine.store.records.single.id, inFlight.id);
    engine.clearRecords();
    inFlight.finish();
    engine.store.paused = true;
    final local = engine.start(_request());
    expect((await local.resolveLocal()).response!.body, 2);
    local.finish();
    expect(engine.store.records, isEmpty);
  });

  test('C03 改写只交付副本，失败整体回退且不保存异常原文', () {
    final engine = NetCorgiEngine();
    addTearDown(engine.dispose);
    final original = NetResponse(
      body: {'price': 39},
      statusCode: 200,
      headers: {'ETAG': 'old', 'Content-Length': '3', 'x-extra': 'ok'},
    );
    engine.book.add(Rule.rewrite(fields: {'price': 19}, times: 1));
    final result = engine.start(_request()).finish(response: original)!;
    expect(result.body, {'price': 19});
    expect(result.headers, {'x-extra': 'ok'});
    expect(original.body, {'price': 39});
    expect(original.headers, hasLength(3));
    engine.book.add(Rule.rewrite(onResponse: (_) => throw '秘密', times: 1));
    expect(engine.start(_request()).finish(response: original), same(original));
    expect(engine.book.rules.last.remaining, 0);
    expect(engine.store.records.first.result!.reason, 'rewriteFailed');
  });

  test('C04 延迟取消和实例释放都唤醒等待且只完成一次', () {
    fakeAsync((time) {
      final engine = NetCorgiEngine(clock: _Clock(time));
      engine.book.add(Rule.mock(delay: const Duration(seconds: 5)));
      final first = engine.start(_request());
      final second = engine.start(_request());
      final results = <NetError?>[];
      for (final attempt in [first, second]) {
        attempt.resolveLocal().then((value) => results.add(value.error));
      }
      first.cancel();
      first.cancel();
      first.finish(response: const NetResponse(statusCode: 200));
      time.flushMicrotasks();
      expect(engine.store.records.last.state, RequestState.cancelled);
      expect(engine.store.records.last.result!.success, isFalse);
      expect(engine.book.rules.single.hits, 2);
      engine.dispose();
      expect(time.nonPeriodicTimerCount, 0);
      time.elapse(const Duration(seconds: 6));
      expect(results, [NetError.cancelled, NetError.cancelled]);
      expect(engine.store.records, isEmpty);
    });
  });

  test('P02 释放后迟到的真实响应不再改写', () {
    final engine = NetCorgiEngine();
    engine.book.add(Rule.rewrite(fields: {'price': 12}));
    final pend = engine.start(_request());
    engine.dispose();
    const original = NetResponse(body: {'price': 39});
    expect(pend.finish(response: original), same(original));
    expect(engine.book.rules, isEmpty);
    expect(engine.store.records, isEmpty);
  });
}
