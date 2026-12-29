import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 构造带实体头的真实响应，头字段特意混用大小写。
ResponseBody _product() {
  final bytes = utf8.encode('{"items":[{"price":39,"token":"marker"}]}');
  return ResponseBody.fromBytes(
    bytes,
    200,
    headers: {
      'Content-Type': [Headers.jsonContentType],
      'Content-Length': ['${bytes.length}'],
      'Content-Encoding': ['identity'],
      'ETag': ['tag'],
      'Digest': ['sum'],
      'x-trace': ['original'],
    },
  )..extra['host'] = 42;
}

/// 核对真实传输、原对象、快照与交付正文之间的关系。
void main() {
  test('C03 整组修改失败不改变响应，成功改写只清理失效的实体头', () async {
    final adapter = CountingAdapter(respond: (_, stream) => _product());
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    late Response<dynamic> original;
    final dio = testDio(
      adapter,
      InterceptorsWrapper(
        onResponse: (response, handler) {
          original = response;
          handler.next(response);
        },
      ),
    );
    dio.interceptors.add(client.interceptor());
    client.rewrite(
      fields: {'items[0].price': 19, 'items[1].price': 1},
      times: 1,
    );
    client.rewrite(
      onResponse: (copy) {
        (copy as Map).clear();
        throw StateError('不可记录的错误');
      },
      times: 1,
    );
    client.rewrite(fields: {'items[0].price': 19});
    for (var i = 0; i < 2; i++) {
      final response = await dio.get('/products');
      expect(response, same(original));
      expect(response.data['items'][0], {'price': 39, 'token': 'marker'});
      expect(response.headers.value('etag'), 'tag');
      final record = client.records.first;
      expect(record.result?.success, isFalse);
      expect(record.result?.reason, 'rewriteFailed');
      expect(record.original, same(record.delivered));
    }
    final response = await dio.get<Map<String, dynamic>>('/products');
    expect(original.data['items'][0]['price'], 39);
    expect(original.headers.value('etag'), 'tag');
    expect(response.data?['items'][0], {'price': 19, 'token': 'marker'});
    expect(response.extra, {'host': 42});
    expect(response.headers.value('x-trace'), 'original');
    expect(response.headers.value('Content-Type'), 'application/json');
    for (final key in [
      'content-length',
      'content-encoding',
      'digest',
      'etag',
    ]) {
      expect(response.headers[key], isNull);
    }
    final record = client.records.first;
    expect(record.result?.success, isTrue);
    expect(record.original?.body, {
      'items': [
        {'price': 39, 'token': privacyPlaceholder},
      ],
    });
    expect(record.delivered?.body, {
      'items': [
        {'price': 19, 'token': privacyPlaceholder},
      ],
    });
    expect(client.rules.map((e) => e.hits), [1, 1, 1]);
    expect(adapter.calls, 3);
  });

  test('文本、空正文和 JSON 结构保持各自语义', () async {
    final client = NetCorgi.create(
      config: NetCorgiConfig(privacy: PrivacyConfig(allowText: (_) => true)),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter(
      respond: (options, stream) {
        if (options.path == '/empty') {
          return ResponseBody.fromString(
            '',
            204,
            headers: {
              'content-type': ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '原文',
          200,
          headers: {
            'content-type': ['text/plain'],
          },
        );
      },
    );
    final dio = testDio(adapter, client.interceptor());
    client.rewrite(path: '/text', edits: [JsonEdit.replace([], '新值')]);
    expect((await dio.get<String>('/text')).data, '新值');
    expect(client.records.first.original?.body, '原文');
    expect(client.records.first.delivered?.body, '新值');
    client.rewrite(path: '/invalid', onResponse: (_) => {'value': 2});
    expect((await dio.get<String>('/invalid')).data, '原文');
    expect(client.records.first.result?.reason, 'rewriteFailed');
    final empty = await dio.get('/empty');
    expect(empty.data, isNull);
    expect(client.records.first.statusCode, 204);
    expect(client.records.first.original?.body, isNull);
    expect(adapter.calls, 3);
  });

  test('D03 上传只消费一次，文件内容不进入历史或改写回调', () async {
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    var rewrites = 0;
    client.rewrite(onResponse: (_) => ++rewrites);
    final uploads = <List<int>>[];
    final adapter = CountingAdapter(
      respond: (options, stream) async {
        uploads.add(await stream!.expand((bytes) => bytes).toList());
        return _product();
      },
    );
    final dio = testDio(adapter, client.interceptor());
    final bytes = Uint8List.fromList([0, 255, 98, 77]);
    final upload = Stream<Uint8List>.value(bytes);
    await dio.post('/stream', data: upload);
    expect(uploads.first, bytes);
    await dio.post(
      '/file',
      data: FormData.fromMap({
        'file': MultipartFile.fromBytes(bytes, filename: 'sample'),
      }),
    );
    expect(uploads.last, containsAllInOrder(bytes));
    expect(rewrites, 0);
    expect(client.records.every((r) => r.request.hidden), isTrue);
    expect(client.records.every((r) => r.result?.success == false), isTrue);
    expect(adapter.calls, 2);
  });

  test('D03 字节、文件下载和 SSE 无二次订阅，宿主收到原始字节', () async {
    final directory = await Directory.systemTemp.createTemp('net_corgi_test_');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/sample.bin';
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    client.rewrite(edits: [JsonEdit.replace([], '不允许的文件改写')]);
    final bytes = Uint8List.fromList([0, 255, 10, 97, 98, 99]);
    final adapter = CountingAdapter(
      respond: (options, stream) {
        return ResponseBody.fromBytes(
          bytes,
          200,
          headers: {
            'content-length': ['${bytes.length}'],
            'content-type': [
              options.path == '/sse'
                  ? 'text/event-stream'
                  : 'application/octet-stream',
            ],
          },
        );
      },
    );
    final dio = testDio(adapter, client.interceptor());
    final raw = await dio.get<List<int>>(
      '/bytes',
      options: Options(responseType: ResponseType.bytes),
    );
    expect(raw.data, bytes);
    await dio.download('/download', path);
    expect(await File(path).readAsBytes(), bytes);
    final event = await dio.get<ResponseBody>(
      '/sse',
      options: Options(responseType: ResponseType.stream),
    );
    expect(await event.data!.stream.single, bytes);
    for (final record in client.records) {
      expect(record.delivered?.hidden, isTrue);
      expect(record.delivered?.body, isNull);
      expect(record.delivered?.sizeBytes, bytes.length);
      expect(record.result?.success, isFalse);
    }
    expect(adapter.calls, 3);
  });

  test('D03 预览超限时丢弃大正文，不改变宿主数据或后续调用', () async {
    final client = NetCorgi.create(
      config: const NetCorgiConfig(maxBodySize: 256),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter(
      respond: (options, stream) {
        if (options.path != '/large') return _product();
        return ResponseBody.fromString(
          jsonEncode({'items': List.filled(10000, '大数据')}),
          200,
          headers: {
            'content-type': ['application/json'],
          },
        );
      },
    );
    final dio = testDio(adapter, client.interceptor());
    final response = await dio.get('/large');
    expect(response.data['items'], hasLength(10000));
    expect(client.records.single.delivered?.truncated, isTrue);
    expect(client.records.single.delivered?.bodyBytes, 0);
    expect((await dio.get('/products')).data['items'][0]['price'], 39);
    expect(client.records.first.delivered?.truncated, isFalse);
    expect(adapter.calls, 2);
  });
}
