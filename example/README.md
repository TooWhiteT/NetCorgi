# NetCorgi 离线商品演练

这是独立的 Android、iOS Flutter 示例。[商品模型](lib/products_model.dart)给自己的 Dio 安装一次 `NetCorgi.interceptor(name: 'API')`，[应用入口](lib/main.dart)通过 `NetCorgi.builder` 挂载浮层，并选择中文界面。省略语言配置时检查器跟随应用。只导入 `package:net_corgi_dio/net_corgi_dio.dart` 即可使用检查器。

## 运行

按[根目录说明](../README.md#本地开发)使用 Flutter 3.50.3。仓库内的版本依赖解析到本地四个库包。先在根目录执行 `flutter pub get`，再进入 `example/` 执行以下命令。多台设备同时在线时用 `-d` 指定模拟器。

```sh
flutter test --no-pub
flutter run --no-pub
```

[内存适配器](lib/products_adapter.dart)只为 `GET https://api.example.test/products` 返回合成数据，实际进入传输层一次就将版本号加一。离线演练不会请求外部服务。示例首页的传输次数由适配器统计，独立于检查器历史和规则命中数。

## 从响应编辑下一次请求

每次保存规则后，先返回请求列表，再关闭面板并刷新商品。保存或放弃草稿都不会自动重发。

| 操作 | 业务页面和检查器 | 累计传输 |
|---|---|---:|
| 1. Debug 首次启动 | 蓝色杯子，价格 39、版本 1 | 1 |
| 2. 点爪印，选最新请求的「响应 → 编辑响应」。在 JSON 中将 `data.items` 改成 `[]`，保存为只生效一次的 Mock，刷新 | 暂无商品，来源为 Mock | 1 |
| 3. 再刷新一次 | 原价 39、版本 2 | 2 |
| 4. 编辑最新响应，将 `data.items[0].price` 改为 19，保存为持续生效的字段 Rewrite，刷新 | 价格 19、版本 3，原始和交付快照分别为 39、19 | 3 |
| 5. 在规则页关闭改价规则，再刷新 | 价格 39、版本 4 | 4 |

[无浮层代码测试](test/app_test.dart)和[界面操作](test/support/products_flow.dart)验证同一流程。执行设备集成测试时，将 `DEVICE_ID` 设为 `flutter devices` 列出的目标模拟器 ID。

```sh
flutter test --no-pub -d "$DEVICE_ID" integration_test/products_test.dart
```

## 用于自己的接口

- 检查器应在地址确定及可能直接返回的缓存处理之后、响应转业务对象之前安装。关闭面板仍采集，暂停采集仍执行规则。
- **Rewrite 会正常发送请求**，服务端写入不会被撤销。测试时需要阻止传输，可参考[严格模式独立实例](../packages/net_corgi_dio/example/main.dart)。未匹配、仅命中 Rewrite 或关闭模拟时本地失败，未安装该拦截器的客户端不受约束。
- 上传、下载和 SSE 只记录元数据。普通文本需通过白名单，编辑器拒绝将脱敏占位符写回规则。请勿用生产凭据或真实用户数据演练。

## 构建验证

[开关探针](lib/build_probe.dart)会尝试启用检查器和注册规则，并在页面显示两次调用的结果。普通 Profile、Release 的版本应为 `[1, 2]`，没有记录、规则、引擎或浮层。Debug 和显式内测应为 `[-1, -2]`，只有一次传输。

```sh
flutter run -d "$DEVICE_ID" -t lib/build_probe.dart
flutter build apk --profile -t lib/build_probe.dart
flutter build apk --release -t lib/build_probe.dart
flutter build apk --release -t lib/build_probe.dart --dart-define=NET_CORGI_INTERNAL=true
flutter build ios --no-codesign --profile -t lib/build_probe.dart
flutter build ios --no-codesign --release -t lib/build_probe.dart
flutter build ios --no-codesign --release -t lib/build_probe.dart --dart-define=NET_CORGI_INTERNAL=true
```

[生产构建脚本](tool/build_production.dart)只接受列出的目标与选项，拒绝内测参数并显式关闭 `NET_CORGI_INTERNAL`。需要这项检查的流水线应从脚本进入。示例 Android 沿用工程模板的调试签名，iOS 命令只编译无签名应用，均不用于上架。切换回 Debug 测试前在工作区根目录再执行一次 `flutter pub get`，恢复测试插件注册。

```sh
dart run tool/build_production.dart apk --split-per-abi
dart run tool/build_production.dart ios --no-codesign
```

## 性能复测

[测量入口](lib/benchmark.dart)每次只运行一组。将 `NC_BENCH` 依次设为 `baseline`、`off`、`capture`、`detail`，逐组冷启动。Android 将下列单架构 APK 安装到同一 arm64 模拟器，iOS 在同一模拟器使用 Debug。读取页面或日志中的 `NC_BENCH_RESULT`，不使用热重载切组。

```sh
flutter build apk --release --target-platform android-arm64 -t lib/benchmark.dart --dart-define=NET_CORGI_INTERNAL=true --dart-define=NC_BENCH=baseline
flutter run -d "$DEVICE_ID" -t lib/benchmark.dart --dart-define=NC_BENCH=baseline
```

参见[验收记录](../docs/NetCorgi-验收记录.md#性能基线)中的原始指标、环境和暂定预算。

## 规则持久化演练

在模拟器执行 `flutter run --no-pub --dart-define=NET_CORGI_PERSIST=true`。保存一条持续 Mock，重启后首次加载应显示本地结果且传输次数为零。删除规则后重新启动，应恢复离线适配器的原始商品。默认启动和既有五步演练仍使用内存。执行 `flutter test --no-pub integration_test/storage_test.dart` 可自动验证分片读写、次数耗尽、重启后的改写与撤回清理。
