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

## 在手机上导入导出 Mock

从全新的 Debug 内存实例开始，与上面的五步演练分开执行。把[共享商品文件](../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json)原样放到 Android 的下载子目录或 iOS「文件 → 我的 iPhone」的子目录。点爪印进入「规则 → 更多」。所有刷新操作都要先关闭面板。

| 操作 | 核对结果 | 累计传输 |
|---|---|---:|
| 1. 首次加载 | 蓝色杯子，价格 39、版本 1 | 1 |
| 2. 选择「导入 Mock 文件」，从预览返回，再选择同一文件并确认 | 取消后 0 条，确认后 3 条，仅正常项开启。商品页没有自动刷新 | 1 |
| 3. 刷新 | 绿色杯子，价格 19、版本 101，命中本地 Mock | 1 |
| 4. 开启「空一次」并刷新 | 暂无商品，剩余 0 次 | 1 |
| 5. 再次导入同一文件，点「完成」并刷新 | 没有新增或更新，恢复绿色杯子 | 1 |
| 6. 开启「超时」并刷新 | 加载失败，检查器显示本地超时 | 1 |
| 7. 关闭「超时」，选「导出 Mock → 预览导出 → 选择目录另存」。再导出并「复制」，从更多菜单「粘贴 Mock」 | 目录中新建一份 JSON，剪贴板回导仍为 3 条，已耗尽项保持 0 次 | 1 |
| 8. 暂停规则总开关并刷新 | 蓝色杯子，价格 39、版本 2 | 2 |

[组件演练](test/exchange_flow_test.dart)和[移动端集成测试](integration_test/mock_exchange_test.dart)复用同一套页面操作。下列命令在 macOS 的 `example/` 下执行，默认注入文件和剪贴板替身，设备端另用独立 SQLite 命名空间关闭再打开。系统选择、进程重启和对端文件的复测方法见 [M4 验收记录](../docs/NetCorgi-Mock导入导出-M4验收.md)。

```sh
flutter test --no-pub test/exchange_flow_test.dart
SAMPLE=$(base64 -i ../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json | tr -d '\n')
flutter test --no-pub -d "$DEVICE_ID" --dart-define="NET_CORGI_SAMPLE=$SAMPLE" integration_test/mock_exchange_test.dart
```

四组大文件预检可在 `example/` 单独运行 `flutter test --no-pub -r expanded test/import_cost_test.dart`。设备上的商品交换测试会另测帧耗时和 SQLite 实际读写。添加 `--dart-define=NET_CORGI_CHECK_IO=true` 可额外验证系统临时文件及剪贴板。此选项会覆盖系统剪贴板，只在隔离的测试设备上使用。系统选择器、进程重启和互导的开关见 [M4 复测说明](../docs/NetCorgi-Mock导入导出-M4验收.md)。

## 验证 Skill 订单文件

在 macOS 的 `example/` 目录，设置 `DEVICE_ID` 为目标 Android 或 iOS 模拟器。下列命令只向集成测试注入两份合成文件，不在普通应用中注册订单资源。Base64 只用于传输，请勿传入真实业务数据或凭据。

```sh
ORDERS=$(base64 -i ../skills/netcorgi-mock/assets/orders.netcorgi.json | tr -d '\n')
UPDATED=$(base64 -i ../tool/netcorgi_mock/fixtures/orders.updated.netcorgi.json | tr -d '\n')
flutter test --no-pub -d "$DEVICE_ID" --dart-define="NET_CORGI_ORDERS=$ORDERS" \
  --dart-define="NET_CORGI_UPDATED=$UPDATED" integration_test/orders_test.dart
```

[设备测试](integration_test/orders_test.dart)与[离线测试](test/orders_test.dart)共用[严格模式订单流程](test/support/orders_flow.dart)。通过同一控制器首导 5 条、开启 3 条，验证列表、两条详情、未覆盖 ID、空态与超时，再重导并确认改价。全程底层传输为 0。普通商品页请求的是 `/products`，查看订单结果请用此测试。要复现手改名称和改价场景，按 [M6 订单步骤](../docs/NetCorgi-Mock导入导出-M6验收.md#三轮生成和双端订单)生成一对文件，替换上述命令的两个输入路径。

## 用于自己的接口

- 检查器应在地址确定及可能直接返回的缓存处理之后、响应转业务对象之前安装。关闭面板仍采集，暂停采集仍执行规则。
- **Rewrite 会正常发送请求**，服务端写入不会被撤销。测试时需要阻止传输，可参考[严格模式独立实例](../packages/net_corgi_dio/example/main.dart)。未匹配、仅命中 Rewrite 或关闭模拟时本地失败，未安装该拦截器的客户端不受约束。
- 上传、下载和 SSE 只记录元数据。普通文本需通过白名单，编辑器拒绝将脱敏占位符写回规则。请勿用生产凭据或真实用户数据演练。

## 构建验证

[开关探针](lib/build_probe.dart)会尝试启用检查器和注册规则，并在页面显示两次调用的结果。普通 Profile、Release 的版本应为 `[1, 2]`，没有记录、规则、引擎或浮层。Debug 和显式内测应为 `[-1, -2]`，只有一次传输。仅 Debug 的 `exchange` 为真。其他构建还用无效的目录凭证检查原生通道，预期 `noFileChannel` 为真，探测不会读写文件。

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
