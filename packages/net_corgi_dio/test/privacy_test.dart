import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 通过真实 Dio 处理链验证敏感数据不会流入展示或改写失败原因。
void main() {
  test('P01 原始与交付快照均脱敏，规则回调异常不泄漏业务内容', () async {
    const marker = 'private-synthetic-D71';
    final client = NetCorgi.create();
    addTearDown(client.dispose);
    final adapter = CountingAdapter(
      respond: (options, _) {
        expect(options.headers['Authorization'], marker);
        expect(options.uri.queryParameters['token'], marker);
        return ResponseBody.fromString(
          jsonEncode({
            'products': [
              {'price': 39, 'access_token': marker},
            ],
          }),
          200,
          headers: {
            'content-type': ['application/json'],
            'Set-Cookie': [marker],
          },
        );
      },
    );
    final dio = Dio()..httpClientAdapter = adapter;
    addTearDown(dio.close);
    dio.interceptors.add(client.interceptor());
    client.rewrite(fields: {'products[0].price': 19}, times: 1);
    client.rewrite(onResponse: (_) => throw StateError(marker));
    for (final price in [19, 39]) {
      final response = await dio.post<Map<String, dynamic>>(
        'https://api.example.test/products?token=$marker',
        options: Options(headers: {'Authorization': marker}),
        data: {'password': marker},
      );
      expect(response.headers.value('set-cookie'), marker);
      expect(response.data!['products'][0], {
        'price': price,
        'access_token': marker,
      });
      final record = client.records.first;
      expect(record.uri.toString(), isNot(contains(marker)));
      expect(record.result!.success, price == 19);
      expect(record.result?.reason ?? '', isNot(contains(marker)));
      for (final snapshot in [
        record.request,
        record.original!,
        record.delivered!,
      ]) {
        expect(snapshot.headers.toString(), isNot(contains(marker)));
        expect(jsonEncode(snapshot.body), isNot(contains(marker)));
        expect(snapshot.bodyRedacted, isTrue);
      }
    }
    expect(adapter.calls, 2);
  });
}
