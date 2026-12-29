# net_corgi

Flutter 应用内的网络检查器，提供控制器、悬浮入口、请求详情、响应编辑器和规则管理页。通过公共入口同时导出 `net_corgi_core`。已有 Dio 的应用可直接使用 `net_corgi_dio` 注册拦截器。

## 嵌入宿主页面

```dart
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 从绑定网络适配器的同一实例查看记录和规则。
Widget inspectorButton(NetCorgiController controller) {
  return Builder(
    builder: (context) => TextButton(
      onPressed: () => NetCorgiPage.open(context, controller: controller),
      child: const Text('查看请求'),
    ),
  );
}
```

手动入口需要 Navigator 下方的 `context`。宿主也可以在路由里返回 `NetCorgiPage(controller: controller)`，或在现有应用构建器外包裹 `NetCorgiOverlay(controller: controller, child: child)`。按钮可拖动吸边，长按隐藏。关闭面板仍会继续采集。

| 组件 | 用途 |
|---|---|
| `NetRequestList` | 按路径、域名、方法、客户端和状态筛选，长按请求行复制路径，支持暂停和清空 |
| `NetRequestDetail` | 在概览复制域名、路径、查询参数或完整 URL，查看请求与响应，切换原始快照和交付快照 |
| `NetJsonViewer` | 展开、搜索和复制传入的 JSON 值。只传入允许展示的脱敏数据 |
| `NetResponseEditor` | 从脱敏响应创建草稿，保存的 Mock 或 Rewrite 仅影响后续请求 |
| `NetMockRuleList` | 新增、复制、排序、启停或删除规则，核对命中次数 |

例如，长按 `GET https://api.example.test:8443/products?page=2` 对应的请求行会复制 `/products`。点按进入概览后，域名旁的按钮只复制 `api.example.test`，「复制完整 URL」会保留协议、端口和脱敏后的查询参数。隐私策略隐藏路径时，只能复制域名。

## 实例与构建

适配器与界面需绑定同一份 `NetCorgiController`。默认实例通过 `NetCorgiController.shared` 获取。独立实例由创建方在不再使用时调用 `dispose()`。清空记录和暂停采集均保留规则，停用整个实例则清除数据。

默认在 Debug 开启，普通 Profile 和 Release 关闭。显式内测开关 `NET_CORGI_INTERNAL` 仅供隔离测试构建使用。编辑器拒绝把脱敏标记原样保存到规则。隐藏或截断的内容需另填合成数据。Rewrite 仍会发出真实请求。

## 示例与检查

[离线示例](example/main.dart)以合成事件驱动请求列表。在仓库根目录恢复依赖后，进入仓库的 `example/`，运行 `flutter run --no-pub -t ../packages/net_corgi/example/main.dart`。打开第一条请求，进入响应页编辑并保存，再回到列表点刷新。包内测试使用 `flutter test --no-pub`。

本包声明 Dart `^3.14.3`、Flutter `>=3.50.3`、`material_ui ^1.14.0` 和 `net_corgi_core ^0.2.0`。采用 [MIT 许可](LICENSE)。

## 规则持久化

使用 `await NetCorgiController.createPersistent(storage: storage)` 在绑定页面前加载规则。规则页显示保存状态、临时规则数量和读写错误。默认构造函数继续使用内存。关闭持久化实例时用 `await controller.close()`，撤回时使用 `clearStorage: true`。
