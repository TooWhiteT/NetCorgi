import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';

import 'products_adapter.dart';
import 'products_model.dart';
import 'products_page.dart';

/// 运行离线演示。只有显式启用持久化的调试示例才需要异步初始化。
Future<void> main() async {
  // 与示例的中文业务页面一致，宿主可省略此配置并跟随应用语言。
  const config = NetCorgiConfig(theme: ThemeConfig(locale: Locale('zh')));
  if (kDebugMode && const bool.fromEnvironment('NET_CORGI_PERSIST')) {
    WidgetsFlutterBinding.ensureInitialized();
    final inspector = await NetCorgi.createPersistent(
      config: config,
      storage: SqliteRuleStorage(namespace: 'products'),
    );
    runApp(NetCorgiExample(inspector: inspector));
    return;
  }
  NetCorgi.configure(config);
  runApp(const NetCorgiExample());
}

/// 示例宿主。测试可注入 [adapter] 以直接断言真实传输次数。
class NetCorgiExample extends StatefulWidget {
  /// 允许测试替换内存适配器，并验证不挂载检查器入口的情况。
  const NetCorgiExample({
    super.key,
    this.adapter,
    this.showInspector = true,
    this.inspector,
  });

  /// 可选的持久化实例，交由示例根组件释放。
  final NetCorgiClient? inspector;

  /// 供宿主测试独立核对传输次数。
  final ProductsAdapter? adapter;

  /// 是否挂载浮层，不影响 Dio 的接入。
  final bool showInspector;

  /// 管理示例持有的模型。
  @override
  State<NetCorgiExample> createState() => _ExampleState();
}

/// 跨页面重建保留同一个网络客户端。
class _ExampleState extends State<NetCorgiExample> {
  /// 初始化一次后仅通过按钮触发刷新。
  late final ProductsModel _products;

  /// 首次启动自动加载版本一。
  @override
  void initState() {
    super.initState();
    _products = ProductsModel(
      widget.adapter ?? ProductsAdapter(),
      inspector: widget.inspector,
    );
    unawaited(_products.refresh());
  }

  /// 保留宿主自己的主题与路由。
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'NetCorgi',
    builder: widget.showInspector ? _overlay : null,
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: ProductsPage(model: _products),
  );

  /// 页面和拦截器必须使用同一个实例。
  Widget _overlay(BuildContext context, Widget? child) {
    final inspector = widget.inspector;
    if (inspector == null) return NetCorgi.builder(context, child);
    return NetCorgiOverlay(
      controller: inspector.controller,
      child: child ?? const SizedBox.shrink(),
    );
  }

  /// 以蓝色杯子的釉色作为界面主色。
  ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff254fcb),
      brightness: brightness,
    ),
  );

  /// 退出示例时关闭客户端和独立检查器，正常退出保留持久化规则。
  @override
  void dispose() {
    _products.dispose();
    widget.inspector?.dispose();
    super.dispose();
  }
}
