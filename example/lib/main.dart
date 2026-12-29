import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'products_adapter.dart';
import 'products_model.dart';
import 'products_page.dart';

/// 运行独立离线演示，不依赖服务端、账号或原生调试配置。
void main() {
  // 与示例的中文业务页面一致，宿主可省略此配置并跟随应用语言。
  NetCorgi.configure(
    const NetCorgiConfig(theme: ThemeConfig(locale: Locale('zh'))),
  );
  runApp(const NetCorgiExample());
}

/// 示例宿主。测试可注入 [adapter] 以直接断言真实传输次数。
class NetCorgiExample extends StatefulWidget {
  /// 允许测试替换内存适配器，并验证不挂载检查器入口的情况。
  const NetCorgiExample({super.key, this.adapter, this.showInspector = true});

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
    _products = ProductsModel(widget.adapter ?? ProductsAdapter());
    unawaited(_products.refresh());
  }

  /// 保留宿主自己的主题与路由。
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'NetCorgi',
    builder: widget.showInspector ? NetCorgi.builder : null,
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: ProductsPage(model: _products),
  );

  /// 以蓝色杯子的釉色作为界面主色。
  ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff254fcb),
      brightness: brightness,
    ),
  );

  /// 退出示例时关闭客户端。
  @override
  void dispose() {
    _products.dispose();
    super.dispose();
  }
}
