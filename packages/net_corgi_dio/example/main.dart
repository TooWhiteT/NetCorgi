import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

/// 在 Flutter 中验证独立实例的严格模式，全程使用离线合成数据。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final message = NetCorgiController.buildEnabled
      ? await _verify()
      : '请使用 Debug 构建运行演示';
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text(message, textAlign: TextAlign.center)),
    ),
  );
}

/// 即使检查器配置出错，示例也不会把请求交给真实网络。
final class _OfflineAdapter implements HttpClientAdapter {
  /// 创建只负责拦截意外传输的适配器。
  _OfflineAdapter();

  /// 与检查器的规则计数独立。
  int calls = 0;

  /// 记录意外传输并中止本次请求。
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    throw StateError('严格模式不允许传输');
  }

  /// 适配器未持有连接。
  @override
  void close({bool force = false}) {}
}

/// 安装拦截器并检查命中和未命中两个本地分支。
Future<String> _verify() async {
  final sandbox = NetCorgi.create(
    config: const NetCorgiConfig(strictMock: true),
  );
  final adapter = _OfflineAdapter();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'))
    ..httpClientAdapter = adapter;
  final inspector = sandbox.interceptor(name: 'API');
  dio.interceptors.add(inspector);
  try {
    sandbox.mock(method: 'GET', path: '/products', body: {'items': []});
    final response = await dio.get<Map<String, dynamic>>('/products');
    if (response.statusCode != 200 || !sandbox.records.single.local) {
      throw StateError('本地模拟未命中');
    }
    try {
      await dio.get<void>('/missing');
      throw StateError('未匹配请求应被拒绝');
    } on DioException {
      if (sandbox.records.first.error != NetError.local || adapter.calls != 0) {
        rethrow;
      }
    }
    return '本地返回 1 次，本地拒绝 1 次，底层传输 0 次';
  } finally {
    dio.interceptors.remove(inspector);
    dio.close(force: true);
    sandbox.dispose();
  }
}
