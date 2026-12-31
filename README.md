# NetCorgi

在 Flutter 应用里查看 Dio 请求，将响应保存为一次性 Mock，或在后续真实响应中只改一个 JSON 字段。默认仅在 Debug 启用。请求历史只留在内存，规则可选用 SQLite 自动保存。

**v0.2.0**　新增 [net_corgi_storage](packages/net_corgi_storage/README.md)，四个包均未发布到 pub.dev。旧版的平台覆盖见 [v0.1.0 验收记录](docs/NetCorgi-验收记录.md)。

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

工作区成员使用 `resolution: workspace`，示例中的 `net_corgi_dio: ^0.2.0` 解析到本地包。使用默认内存模式只需引入一个 NetCorgi 公共入口。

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
- 上传、下载与 SSE 只采集元数据。普通文本需由 `PrivacyConfig.allowText` 显式允许。历史、复制与编辑预填读取脱敏副本，规则请使用合成数据。关闭面板保留采集与规则，停用或释放实例会清理内存。
- 普通 Profile 和 Release 关闭入口、采集与规则。内测开关仅供隔离构建使用，生产流程见[示例说明](example/README.md#构建验证)。

## 批量导入和导出 Mock

在 Android 或 iOS 的 Debug 应用里，打开「规则 → 更多」，选择「导入 Mock 文件」或「粘贴 Mock」。先核对变更、冲突和次数，再确认导入。「导出 Mock」可将复核后的副本另存到所选目录或复制到剪贴板。文件上限 4 MiB，剪贴板上限 256 KiB。可用[商品样本](packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json)完成[八步离线演练](example/README.md#在手机上导入导出-mock)，双端实测范围见 [M4 验收记录](docs/NetCorgi-Mock导入导出-M4验收.md)。

若首个请求就需要命中，请先通过同一实例的 `inspector.controller` 导入样本，给 Dio 安装 `inspector.interceptor(name: 'API')`。示例首个请求返回版本 101，适配器调用 0 次。详见[公开调用与保存结果](packages/net_corgi/README.md#批量导入与导出-mock)和[离线宿主测试](example/test/mock_exchange_test.dart)。

### 从接口文档生成 Mock

工作区提供开发端 [netcorgi-mock Skill](skills/netcorgi-mock/SKILL.md)。可从 Apikit 只读结果、OpenAPI、Swagger 或 Markdown 生成和更新文件。先确认分支、目标地址前缀、Dio 名称与合成数据，再预览差异。连续更新时从首次生成起指定独立的 `--base` 路径。新建和更新都须使用同一次预览的 `revision` 与 `confirm`。参见[生成与校验命令](skills/netcorgi-mock/references/workflow.md)和[M6 验收记录](docs/NetCorgi-Mock导入导出-M6验收.md)。

在仓库根目录用 Python 3.10+ 和工作区 Dart 校验[订单样本](skills/netcorgi-mock/assets/orders.netcorgi.json)。该命令只读，检查文件、文档约束及列表与详情的 ID 和金额。实际命中见[双端演练](example/README.md#验证-skill-订单文件)。

```sh
S=skills/netcorgi-mock
python3 -B "$S/scripts/netcorgi.py" validate "$S/assets/orders.netcorgi.json" \
  --source "$S/assets/orders.openapi.json" --plan "$S/assets/orders.plan.json"
```

## 让规则在重启后生效

在 Debug 中添加 `net_corgi_storage`，首次请求前等待 `NetCorgi.createPersistent(storage: SqliteRuleStorage())`。使用返回实例的拦截器和控制器。规则页的开关、顺序和已用次数自动恢复。回调和敏感规则仅本次有效。详见 [SQLite 接入和清理](packages/net_corgi_storage/README.md)。

在 `example/` 运行 `flutter run --no-pub --dart-define=NET_CORGI_PERSIST=true`。将商品响应保存为持续 Mock，结束进程再打开，首次加载应直接命中。普通示例继续使用内存。

## 包与许可

| 包 | 职责 |
|---|---|
| [net_corgi_core](packages/net_corgi_core/README.md) | 纯 Dart 的记录、匹配、脱敏、整组改写与内存存储 |
| [net_corgi](packages/net_corgi/README.md) | Flutter 控制器、浮层、请求详情、响应编辑器、可嵌入组件 |
| [net_corgi_dio](packages/net_corgi_dio/README.md) | Dio 适配及统一导出界面与核心类型 |
| [net_corgi_storage](packages/net_corgi_storage/README.md) | 仅 Debug 使用的可选 SQLite 规则存储 |
| [example](example/README.md) | 独立 Android、iOS 离线宿主，提供演练、构建探针与性能测试 |

四个库包均采用 MIT 许可，署名 NetCorgi contributors，各包目录包含对应的 LICENSE。

## 本地开发

所有成员共用根目录的 [pubspec.lock](pubspec.lock)。依赖变更后在根目录恢复依赖。提交前按[仓库指南](AGENTS.md)检查对应包。

```sh
flutter pub get
dart pub workspace list
flutter analyze --no-pub
(cd packages/net_corgi_core && dart analyze && dart test)
(cd packages/net_corgi && flutter analyze --no-pub && flutter test --no-pub)
(cd packages/net_corgi_dio && flutter analyze --no-pub && flutter test --no-pub)
(cd packages/net_corgi_storage && flutter analyze --no-pub && flutter test --no-pub)
(cd example && flutter test --no-pub)
```

设备集成测试与性能测量命令见[示例说明](example/README.md)。
