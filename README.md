# NetCorgi

在 Flutter 应用里查看 Dio 请求，将响应保存为一次性 Mock，或在后续真实响应中只改一个 JSON 字段。默认仅在 Debug 启用，记录和规则保存在内存中。

**v0.1.0 本地候选版**　三个库包和双端离线示例已实现，尚未发布。Android API 24、34、37 与 iOS 16.4、26.0 已通过模拟器演练。iOS 15、27 和真机运行待验。发布预检结果与限制见[验收记录](docs/NetCorgi-验收记录.md)。

[五步演练](example/README.md) · [实施文档](docs/NetCorgi-实施文档.md) · [任务清单](docs/NetCorgi-任务拆分.md) · [PDF 评审版](docs/NetCorgi-实施文档.pdf)

| 离线商品页 | 采集与筛选 | 编辑响应 |
|---|---|---|
| ![商品页显示原价 39 和版本 1](docs/screenshots/home.png) | ![请求列表显示 API 来源](docs/screenshots/list.png) | ![编辑合成响应的 JSON 草稿](docs/screenshots/editor.png) |

## 启动离线示例

使用 [.fvmrc](.fvmrc) 指定的 Flutter 3.50.3 和同一 SDK 的 Dart 3.14.3。启动 Android 或 iOS 模拟器，在仓库根目录执行以下命令。

```sh
flutter pub get
cd example
flutter run --no-pub
```

点击爪印，打开 `GET /products`，从「响应 → 编辑响应」保存规则。回到商品页点「刷新商品」才会产生下一次请求。底层计数来自内存适配器，演练无需服务器。

## 接入已有 Dio

工作区成员使用 `resolution: workspace`，示例中的 `net_corgi_dio: ^0.1.0` 解析到本地包。三个包尚未在 pub.dev 发布。已有 Dio 的宿主只需引入一个 NetCorgi 公共入口。

```dart
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

/// 在宿主客户端工厂中、第一次请求前安装一次。
void installInspector(Dio dio) {
  dio.interceptors.add(NetCorgi.interceptor(name: 'API'));
}

/// 浮层可选，不影响采集和规则执行。
Widget buildApp(Widget home) => MaterialApp(
  builder: NetCorgi.builder,
  home: home,
);
```

- 地址处理和可直接返回的缓存拦截器放在检查器前，响应转换成业务模型的处理放在其后。每个 Dio 单独安装。已有 builder 可以用 `NetCorgiOverlay` 包裹原结果，手动入口使用 `NetCorgi.open(context)`。
- **Rewrite 仍会发送真实请求**，只改交付给后续处理器的响应。要禁止传输，给测试客户端安装 `NetCorgi.create(config: const NetCorgiConfig(strictMock: true))` 创建的独立实例，并用收到传输即失败的测试适配器兜底。严格模式仅约束经过该实例拦截器的请求。
- 上传、下载与 SSE 只采集元数据。普通文本需由 `PrivacyConfig.allowText` 显式允许。历史、复制与编辑预填读取脱敏副本，规则请使用合成数据。关闭面板保留采集与规则，停用或释放实例会清理数据。
- 普通 Profile 和 Release 关闭入口、采集与规则。内测开关仅供隔离构建使用，生产流程见[示例说明](example/README.md#构建验证)。

## 包与许可

| 包 | 职责 |
|---|---|
| [net_corgi_core](packages/net_corgi_core/README.md) | 纯 Dart 的记录、匹配、脱敏、整组改写与内存存储 |
| [net_corgi](packages/net_corgi/README.md) | Flutter 控制器、浮层、请求详情、响应编辑器、可嵌入组件 |
| [net_corgi_dio](packages/net_corgi_dio/README.md) | Dio 适配及统一导出界面与核心类型 |
| [example](example/README.md) | 独立 Android、iOS 离线宿主，提供演练、构建探针与性能测试 |

三个库包均采用 MIT 许可，署名 NetCorgi contributors，各包目录包含对应的 LICENSE。

## 本地开发

所有成员共用根目录的 [pubspec.lock](pubspec.lock)。依赖变更后在根目录恢复依赖。提交前按[仓库指南](AGENTS.md)检查对应包。

```sh
flutter pub get
dart pub workspace list
flutter analyze --no-pub
(cd packages/net_corgi_core && dart analyze && dart test)
(cd packages/net_corgi && flutter analyze --no-pub && flutter test --no-pub)
(cd packages/net_corgi_dio && flutter analyze --no-pub && flutter test --no-pub)
(cd example && flutter test --no-pub)
```

设备集成测试与性能测量命令见[示例说明](example/README.md)。
