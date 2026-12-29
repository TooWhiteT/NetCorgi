import 'dart:typed_data';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 合成敏感值，断言该值不会流入展示快照。
const _marker = 'unique-value-must-not-escape';

/// 构造仅在内存中处理的请求样本。
NetRequest _request({
  Map<String, dynamic> headers = const {},
  Object? body,
  String url = 'https://api.example.test/products',
  String client = 'API',
}) => NetRequest(
  client: client,
  method: 'post',
  uri: Uri.parse(url),
  headers: headers,
  body: body,
);

/// 验证历史的每个入口都先过滤、再复制，拒绝不安全的回退。
void main() {
  final time = DateTime.utc(2026, 12, 29);

  test('P01 头、地址、嵌套数组、响应与本地交付都只保留脱敏副本', () {
    final store = RecordStore(
      privacy: const PrivacyConfig(sensitiveKeys: {'login_id'}),
    );
    addTearDown(store.dispose);
    final nested = {'password': _marker, 'name': '杯子', 'access_token': _marker};
    final body = {
      'items': [nested],
      'loginId': _marker,
    };
    const headers = {
      'AuThOrIzAtIoN': 'Bearer $_marker',
      'cOoKie': _marker,
      'SET-COOKIE': [_marker],
      'x-api-key': _marker,
      'Accept': 'application/json',
    };
    final request = _request(
      headers: headers,
      url:
          'https://name:$_marker@api.example.test/items%2F1?to%6Ben=$_marker&page=2&page=1#$_marker',
      body: body,
    );
    expect(store.start(1, request, time), isTrue);
    store.finish(
      1,
      const Duration(milliseconds: 1),
      original: NetResponse(headers: headers, body: body),
      delivered: const NetResponse(
        headers: headers,
        contentType: 'application/problem+json; charset=utf-8',
        body: '{"password":"$_marker"}',
      ),
      error: NetError.http,
    );
    final record = store.records.single;
    expect(record.uri.toString(), isNot(contains(_marker)));
    expect(record.uri.path, '/items%2F1');
    expect(record.uri.queryParametersAll['page'], ['2', '1']);
    expect(record.uri.queryParameters['token'], privacyPlaceholder);
    expect(record.error, NetError.http);
    expect(record.method, 'POST');
    for (final snapshot in [
      record.request,
      record.original!,
      record.delivered!,
    ]) {
      expect(snapshot.reason, isNot(contains(_marker)));
      expect(snapshot.headers.toString(), isNot(contains(_marker)));
      expect(snapshot.headers['Accept'], 'application/json');
      expect(snapshot.body.toString(), isNot(contains(_marker)));
      expect(snapshot.bodyRedacted, isTrue);
      expect(snapshot.complete, isFalse);
      expect(() => snapshot.headers.clear(), throwsUnsupportedError);
    }
    expect(nested['password'], _marker);
    expect(request.uri.userInfo, contains(_marker));
    expect(request.headers['cOoKie'], _marker);
    nested['name'] = '原对象被宿主更新';
    final history = record.request.body as Map;
    final list = history['items'] as List;
    expect((list.single as Map)['name'], '杯子');
    expect(() => list.clear(), throwsUnsupportedError);
    expect(() => (list.single as Map).clear(), throwsUnsupportedError);
  });

  test('先过滤客户端和域名，地址白名单可禁止保存路径和查询', () {
    var checked = 0;
    final store = RecordStore(
      privacy: PrivacyConfig(
        clients: const {'API'},
        hosts: const {'API.EXAMPLE.TEST'},
        allowPath: (uri) {
          checked++;
          return false;
        },
      ),
    );
    addTearDown(store.dispose);
    expect(store.start(1, _request(client: 'Files'), time), isFalse);
    expect(store.start(2, _request(url: 'https://other.test'), time), isFalse);
    expect(checked, 0);
    expect(
      store.start(
        3,
        _request(url: 'https://api.example.test/$_marker?q=$_marker'),
        time,
      ),
      isTrue,
    );
    expect(checked, 1);
    final record = store.records.single;
    expect(record.pathHidden, isTrue);
    expect(record.uri.toString(), isNot(contains(_marker)));
  });

  test('非法 JSON、文件字节、循环结构、异常对象和未允许的文本不回落到原文', () {
    final store = RecordStore();
    addTearDown(store.dispose);
    final cycle = <Object?>[];
    cycle.add(cycle);
    final cases = [
      const NetResponse(
        contentType: 'application/json',
        body: '{"token":"$_marker"',
      ),
      const NetResponse(body: _marker),
      const NetResponse(body: {'n': double.infinity}),
      const NetResponse(body: {'value': _marker}, metadataOnly: true),
      NetResponse(body: Uint8List(8)),
      NetResponse(body: cycle),
      NetResponse(body: StateError(_marker)),
    ];
    for (final (id, response) in cases.indexed) {
      store.start(id, _request(), time);
      store.finish(id, Duration.zero, original: response);
      final snapshot = store.records.first.original!;
      expect(snapshot.hidden, isTrue);
      expect(snapshot.body, isNull);
      expect(snapshot.reason, isNot(contains(_marker)));
    }
  });

  test('正文开关和自定义协议限制同时保护请求与响应', () {
    for (final privacy in [
      const PrivacyConfig(),
      const PrivacyConfig(captureBodies: false),
    ]) {
      final store = RecordStore(privacy: privacy);
      addTearDown(store.dispose);
      final url = privacy.captureBodies
          ? 'app://internal/path'
          : 'https://api.example.test';
      const sample = {'content': _marker};
      store.start(1, _request(url: url, body: sample), time);
      store.finish(1, Duration.zero, original: const NetResponse(body: sample));
      expect(store.records.single.request.hidden, isTrue);
      expect(store.records.single.delivered!.hidden, isTrue);
    }
  });

  test('过滤器抛错时无历史副本，原输入不修改', () {
    final store = RecordStore(
      privacy: PrivacyConfig(allowPath: (_) => throw StateError(_marker)),
    );
    addTearDown(store.dispose);
    expect(store.start(1, _request(), time), isFalse);
    expect(store.records, isEmpty);
  });
}
