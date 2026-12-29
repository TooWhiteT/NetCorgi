import 'package:net_corgi_core/net_corgi_core.dart';

/// 纯 Dart 离线演练。首次本地返回，第二次改写合成的传输结果。
Future<void> main() async {
  final engine = NetCorgiEngine();
  try {
    engine.book.add(
      Rule.mock(
        method: 'GET',
        path: '/products',
        times: 1,
        body: {'items': []},
      ),
    );
    engine.book.add(
      Rule.rewrite(
        method: 'GET',
        path: '/products',
        fields: {'items[0].price': 19},
      ),
    );
    final request = NetRequest(
      client: 'API',
      method: 'GET',
      uri: Uri.https('api.example.test', '/products'),
    );

    final first = engine.start(request);
    final mock = await first.resolveLocal();
    first.finish(response: mock.response, error: mock.error);
    if (!first.local || mock.response?.statusCode != 200) {
      throw StateError('首次调用应返回本地响应');
    }

    final second = engine.start(request);
    if (second.local) throw StateError('一次性模拟应已耗尽');
    const original = NetResponse(
      statusCode: 200,
      body: {
        'items': [
          {'price': 39},
        ],
      },
    );
    final delivered = second.finish(response: original);
    final body = delivered?.body as Map;
    final item = (body['items'] as List).single as Map;
    if (item['price'] != 19 || engine.store.records.length != 2) {
      throw StateError('改写结果或记录条数异常');
    }
  } finally {
    engine.dispose();
  }
}
