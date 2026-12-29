import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'products_adapter.dart';

/// 业务页仅解析 Dio 交付的数据，不从检查器读取商品或统计传输次数。
final class ProductsModel extends ChangeNotifier {
  /// 在发出第一次请求之前安装一次拦截器，允许传入已完成规则恢复的 [inspector]。
  ProductsModel(this.adapter, {NetCorgiClient? inspector}) {
    _dio.httpClientAdapter = adapter;
    _dio.interceptors.add(
      inspector?.interceptor(name: 'API') ?? NetCorgi.interceptor(name: 'API'),
    );
  }

  /// 独立于检查器的离线传输层。
  final ProductsAdapter adapter;

  /// 由示例负责关闭的客户端。
  final Dio _dio = Dio();

  /// 当前是否已有未结束的刷新。
  bool loading = false;

  /// 错误时保留重试入口，避免展示异常原文。
  bool failed = false;

  /// 页面呈现的服务端版本。
  int? revision;

  /// 校验后的商品集合。
  List<({String name, num price})> items = const [];

  /// 释放后丢弃迟到结果。
  bool _disposed = false;

  /// 在成功解析完整响应后才替换页面数据。
  Future<void> refresh() async {
    if (loading || _disposed) return;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        ProductsAdapter.url,
      );
      if (_disposed) return;
      if (response.data case {'data': {'items': List<dynamic> rows}}) {
        // 空列表 Mock 可以省略版本，不能把上次传输的版本当成本次结果。
        final version = response.data?['revision'];
        if (version is! int && (rows.isNotEmpty || version != null)) {
          throw const FormatException('商品版本不正确');
        }
        items = rows
            .map((entry) {
              if (entry case {'name': String name, 'price': num price}) {
                return (name: name, price: price);
              }
              throw const FormatException('商品格式不正确');
            })
            .toList(growable: false);
        revision = version as int?;
      } else {
        failed = true;
      }
    } catch (_) {
      failed = true;
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 只关闭示例创建的客户端，检查器的生命周期独立于商品页面。
  @override
  void dispose() {
    _disposed = true;
    _dio.close(force: true);
    super.dispose();
  }
}
