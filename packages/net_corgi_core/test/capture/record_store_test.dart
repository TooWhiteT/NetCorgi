import 'dart:convert';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 创建指向同一路径、允许指定来源的模拟请求。
NetRequest _request(String client, {Object? body}) => NetRequest(
  client: client,
  method: 'get',
  uri: Uri.parse('https://api.example.test/products'),
  body: body,
);

/// 验证记录生命周期、快照预算与状态变更通知。
void main() {
  final now = DateTime.utc(2026, 12, 29);
  final request = _request('API');

  test('C01 同路径双客户端乱序结束，原位更新且只发布一次终态', () async {
    final store = RecordStore();
    addTearDown(store.dispose);
    final changes = store.changes.length;
    store.start(1, request, now);
    store.start(2, _request('Files'), now.add(const Duration(seconds: 1)));
    expect(store.start(2, request, now), isFalse);
    final pending = store.records;
    expect(pending.map((e) => e.id), [2, 1]);
    expect(pending.every((r) => r.state == RequestState.pending), isTrue);
    store.finish(2, const Duration(milliseconds: 15), error: NetError.timeout);
    store.finish(
      1,
      const Duration(seconds: 3),
      original: const NetResponse(statusCode: 200, body: {'version': 1}),
      delivered: const NetResponse(statusCode: 200, body: {'version': 2}),
      result: const RuleResult(
        id: 'r',
        version: 1,
        success: true,
        local: false,
      ),
    );
    store.finish(2, Duration.zero, error: NetError.cancelled);
    final records = store.records;
    expect(() => records.clear(), throwsUnsupportedError);
    expect(pending.first.state, RequestState.pending);
    expect(records.first.client, 'Files');
    expect(records.first.state, RequestState.failed);
    expect(records.first.elapsed, const Duration(milliseconds: 15));
    expect(records.first.slow, isFalse);
    expect(records.first.error, NetError.timeout);
    final api = records.last;
    expect(api.client, 'API');
    expect(api.uri.toString(), request.uri.toString());
    expect(api.statusCode, 200);
    expect(api.elapsed, const Duration(seconds: 3));
    expect(api.startedAt, now);
    expect(api.state, RequestState.completed);
    expect(api.slow, isTrue);
    expect(api.result!.id, 'r');
    expect(api.original!.body, {'version': 1});
    expect(api.delivered!.body, {'version': 2});
    store.dispose();
    expect(await changes, 4);
  });

  test('正文估算按紧凑 JSON 的 UTF-8 计算，声明大小优先，流内容保持未知', () {
    final store = RecordStore();
    addTearDown(store.dispose);
    const body = {
      'key': ['杯子😀', true, false, 3, null, '"\n\u0000'],
    };
    store.start(1, _request('Files', body: body), now);
    store.finish(
      1,
      Duration.zero,
      original: const NetResponse(
        headers: {
          'Content-Length': ['1234'],
        },
        body: body,
      ),
      delivered: const NetResponse(metadataOnly: true),
    );
    final record = store.records.single;
    expect(record.request.sizeSource, PayloadSizeSource.estimated);
    expect(record.request.sizeBytes, utf8.encode(jsonEncode(body)).length);
    expect(record.original!.sizeSource, PayloadSizeSource.declared);
    expect(record.original!.sizeBytes, 1234);
    expect(record.delivered!.sizeSource, PayloadSizeSource.unknown);
    expect(record.delivered!.sizeBytes, isNull);
  });

  test('P02 暂停保留已开始的更新，清空隔离旧批次，销毁后忽略迟到的响应', () {
    final store = RecordStore();
    addTearDown(store.dispose);
    final batch = store.generation;
    store.start(1, request, now);
    store.paused = true;
    expect(store.start(2, request, now), isFalse);
    store.finish(1, Duration.zero, error: NetError.cancelled);
    expect(store.records.single.state, RequestState.cancelled);
    store.paused = false;
    expect(store.start(3, request, now), isTrue);
    store.clear();
    store.finish(3, Duration.zero);
    expect(store.records, isEmpty);
    expect(store.generation, greaterThan(batch));
    store.start(4, request, now);
    store.finish(4, Duration.zero, generation: batch);
    expect(store.records.single.state, RequestState.pending);
    store.finish(4, Duration.zero, unknown: true);
    expect(store.records.single.state, RequestState.unknown);
    store.start(5, request, now);
    store.dispose();
    store.finish(5, Duration.zero);
    expect(store.start(6, request, now), isFalse);
    expect(store.records, isEmpty);
    expect(store.historyBytes, 0);
  });

  test('默认容量 200，满额时只替换最旧的已结束请求', () {
    final store = RecordStore();
    addTearDown(store.dispose);
    expect(store.maxBodySize, 256 * 1024);
    expect(store.maxHistoryBytes, 20 * 1024 * 1024);
    for (var id = 1; id <= 200; id++) {
      expect(store.start(id, request, now), isTrue);
    }
    expect(store.start(201, request, now), isFalse);
    store.finish(4, Duration.zero);
    store.finish(2, Duration.zero);
    expect(store.start(202, request, now), isTrue);
    expect(store.records, hasLength(200));
    expect(store.records.last.id, 1);
    expect(store.records.any((record) => record.id == 2), isFalse);
    expect(store.records.first.id, 202);
  });

  test('按 UTF-8 码点截断文本，超限 JSON 不回填不完整结构', () {
    final store = RecordStore(
      maxBodySize: 8,
      privacy: PrivacyConfig(allowText: (uri) => uri.path == '/products'),
    );
    addTearDown(store.dispose);
    store.start(1, _request('API', body: '杯😀子'), now);
    store.finish(
      1,
      Duration.zero,
      original: const NetResponse(body: {'n': '12'}),
    );
    final record = store.records.single;
    expect(record.request.truncated, isTrue);
    expect(record.request.body, '杯😀');
    expect(record.request.bodyBytes, 7);
    expect(record.request.complete, isFalse);
    expect(record.original!.truncated, isTrue);
    expect(record.original!.hidden, isTrue);
    expect(record.original!.body, isNull);
    expect(identical(record.original, record.delivered), isTrue);
  });

  test('请求、原始响应与交付快照共享预算，先释放旧内容并保留记录', () {
    final store = RecordStore(maxHistoryBytes: 9);
    addTearDown(store.dispose);
    store.start(1, _request('API', body: [1]), now);
    store.finish(
      1,
      Duration.zero,
      original: const NetResponse(body: [2]),
      delivered: const NetResponse(body: [3]),
    );
    expect(store.historyBytes, 9);
    store.start(2, _request('API', body: [4]), now);
    expect(store.records.last.request.hidden, isTrue);
    expect(store.records.last.original!.body, [2]);
    expect(store.records.last.delivered!.body, [3]);
    store.finish(2, Duration.zero, original: const NetResponse(body: [5]));
    expect(store.records.last.original!.hidden, isTrue);
    expect(store.records.last.delivered!.body, [3]);
    expect(store.records.first.request.body, [4]);
    expect(store.records.first.delivered!.body, [5]);
    expect(store.historyBytes, 9);
    store.clear();
    expect(store.historyBytes, 0);
  });

  test('零容量只保留允许的元数据，负数配置立即报错', () {
    final empty = RecordStore(maxRecords: 0);
    final store = RecordStore(maxHistoryBytes: 0);
    addTearDown(empty.dispose);
    addTearDown(store.dispose);
    expect(empty.start(1, request, now), isFalse);
    store.start(1, request, now);
    store.finish(
      1,
      Duration.zero,
      original: const NetResponse(statusCode: 200, body: [1]),
    );
    expect(store.historyBytes, 0);
    expect(store.records.single.statusCode, 200);
    expect(store.records.single.original!.body, isNull);
    expect(store.records.single.delivered!.hidden, isTrue);
    expect(() => RecordStore(maxBodySize: -1), throwsArgumentError);
  });
}
