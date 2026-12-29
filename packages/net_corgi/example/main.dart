import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 使用合成数据演示可嵌入的请求列表和响应编辑器。
void main() => runApp(const MaterialApp(home: _Example()));

/// 示例页面独立持有检查器实例。
class _Example extends StatefulWidget {
  /// 创建离线演示页面。
  const _Example();

  /// 在页面存活期间复用控制器。
  @override
  State<_Example> createState() => _ExampleState();
}

/// 使用纯 Dart 事件驱动 Flutter 组件，实际应用也可以改用 Dio 适配包。
class _ExampleState extends State<_Example> {
  /// 仅供本页面使用的规则与记录。
  final _controller = NetCorgiController();

  /// 进入页面时提供一条可编辑记录。
  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 在有匹配规则时本地返回，否则向引擎交付合成响应。
  Future<void> _load() async {
    final engine = _controller.engine;
    if (engine == null) return;
    final attempt = engine.start(
      NetRequest(
        client: 'API',
        method: 'GET',
        uri: Uri.https('api.example.test', '/products'),
      ),
    );
    if (attempt.local) {
      final outcome = await attempt.resolveLocal();
      attempt.finish(response: outcome.response, error: outcome.error);
      return;
    }
    attempt.finish(
      response: const NetResponse(
        statusCode: 200,
        body: {
          'items': [
            {'name': '蓝色杯子', 'price': 39},
          ],
        },
      ),
    );
  }

  /// 通过刷新按钮验证从详情页保存的规则。
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('NetCorgi'),
        actions: [
          if (_controller.active)
            IconButton(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              tooltip: '刷新',
            ),
        ],
      ),
      body: _controller.active
          ? NetRequestList(controller: _controller)
          : const Center(child: Text('请使用 Debug 构建运行演示')),
    );
  }

  /// 取消本实例的监听与在途任务。
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
