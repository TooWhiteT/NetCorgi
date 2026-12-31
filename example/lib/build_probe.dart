import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'products_adapter.dart';

/// 独立的 R01 验收入口。用实际 HTTP 结果和存储状态判断能力是否启用。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const internal = bool.fromEnvironment('NET_CORGI_INTERNAL');
  const expected = kDebugMode || internal;
  final adapter = ProductsAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  try {
    NetCorgi.configure(const NetCorgiConfig());
    NetCorgi.setEnabled(true);
    dio.interceptors.add(NetCorgi.interceptor(name: 'API'));
    NetCorgi.mock(path: '/products', times: 1, body: {'revision': -1});
    NetCorgi.rewrite(path: '/products', fields: {'revision': -2});
    final values = <int>[];
    for (var i = 0; i < 2; i++) {
      final response = await dio.get<Map<String, dynamic>>(ProductsAdapter.url);
      values.add(response.data!['revision'] as int);
    }
    var strictRejected = false;
    try {
      NetCorgi.create(config: const NetCorgiConfig(strictMock: true)).dispose();
    } on StateError {
      strictRejected = true;
    }
    final store = NetCorgi.controller.engine != null;
    final exchange = NetCorgi.controller.canExchangeMocks;
    final noFileChannel = !kDebugMode && await _fileChannelAbsent();
    final data = <String, Object>{
      'mode': kDebugMode
          ? 'debug'
          : kProfileMode
          ? 'profile'
          : 'release',
      'internal': internal,
      'values': values,
      'transfers': adapter.calls,
      'records': NetCorgi.records.length,
      'rules': NetCorgi.rules.length,
      'store': store,
      'exchange': exchange,
      if (!kDebugMode) 'noFileChannel': noFileChannel,
      'strictRejected': strictRejected,
    };
    final valid =
        listEquals(values, expected ? [-1, -2] : [1, 2]) &&
        adapter.calls == (expected ? 1 : 2) &&
        NetCorgi.records.length == (expected ? 2 : 0) &&
        NetCorgi.rules.length == (expected ? 2 : 0) &&
        store == expected &&
        exchange == kDebugMode &&
        (kDebugMode || noFileChannel) &&
        strictRejected != expected;
    runApp(_Report(valid: valid, data: data));
  } finally {
    dio.close(force: true);
  }
}

/// 用无效凭证探测原生通道。即使注册错误也不会打开选择器或读写文件。
Future<bool> _fileChannelAbsent() async {
  try {
    await const MethodChannel('dev.netcorgi/mock')
        .invokeMethod<void>('discard', {'token': 'unused-probe'});
  } on MissingPluginException {
    return true;
  } on PlatformException {
    return false;
  }
  return false;
}

/// 将运行验证摘要同时显示在设备上并输出单行可采集结果。
class _Report extends StatelessWidget {
  /// [valid] 为网络及存储验证结果，[data] 仅含计数与合成数据。
  const _Report({required this.valid, required this.data});

  /// 网络及存储能力是否与构建类型一致。
  final bool valid;

  /// 可核对的检查数据。
  final Map<String, Object> data;

  /// 检查 builder 是否原样交回宿主，避免只查编译常量。
  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(body: SafeArea(child: Text(jsonEncode(data)))),
    builder: (context, child) {
      final wrapped = NetCorgi.builder(context, child);
      final overlay = wrapped is NetCorgiOverlay;
      final validEntry = NetCorgiController.buildEnabled
          ? overlay
          : identical(wrapped, child);
      final summary = {
        ...data,
        'overlay': overlay,
        'passed': valid && validEntry,
      };
      debugPrint('NC_BUILD_RESULT ${jsonEncode(summary)}');
      return wrapped;
    },
  );
}
