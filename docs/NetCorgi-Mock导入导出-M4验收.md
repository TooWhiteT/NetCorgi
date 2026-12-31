---
title: NetCorgi Mock 导入导出 M4 验收记录
type: verification
last_verified: 2026-12-30
---

# NetCorgi Mock 导入导出 M4 验收记录

对应[开发任务 MOCK-401 至 MOCK-410](NetCorgi-Mock导入导出与AI-Skill任务拆分.md#m4-手机操作)。使用 Flutter 3.50.3、Dart 3.14.3 和 Xcode 26.0.1。业务请求只经过 [ProductsAdapter](../example/lib/products_adapter.dart)，所用数据均为合成数据。

## 双端运行结果

| 检查 | Android | iOS |
|---|---|---|
| 环境 | Pixel 8 ARM64 模拟器，Android 11，API 30，Debug | iPhone 16 模拟器，iOS 18.5，Debug |
| 系统导入 | 文档选择器首次取消，再选择下载目录下的商品文件，读到 1,714 字节 | 系统文档选择器首次取消，再选择「我的 iPhone」中的商品文件，读到 1,714 字节 |
| 文件与剪贴板 | 在授权子目录新建文件，系统复制和粘贴回导成功 | 在本机文件夹新建文件，系统复制和粘贴回导成功 |
| [八步演练](../example/README.md#在手机上导入导出-mock)的累计传输 | `1 → 1 → 1 → 1 → 1 → 1 → 1 → 2` | `1 → 1 → 1 → 1 → 1 → 1 → 1 → 2` |
| 实际文件回验 | 1,061 字节，CLI 返回 v1、有效、3 条 | 1,061 字节，CLI 返回 v1、有效、3 条 |
| 在空表导入对端文件 | 新增 3 条，顺序一致，开关为开、关、关，均未命中 | 新增 3 条，顺序一致，开关为开、关、关，均未命中 |
| SQLite 跨进程恢复 | 结束应用后重新启动，版本 101，传输 0 次，空一次剩 0 次 | 结束应用后重新启动，版本 101，传输 0 次，空一次剩 0 次 |

两端分别使用原生选择器读取[同一个商品样本](../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json)，逐字节比对。随后预览取消和重复导入复用已核对的样本。初次确认只开启正常项，商品从蓝色杯子 39 元变为绿色杯子 19 元。开启「空一次」得到空列表，重导不恢复次数。开启超时后业务页显示失败，检查器记录本地超时。关闭超时，保存并通过剪贴板回导，仍为 3 条。暂停干预才产生第二次传输，版本变为 2。

实际保存的两端文件逐字节相同。对端导出的原始字节经测试参数传入各自的新实例，导入后与原样本比较，`orderDiffers=false`、`unchanged=3`。跨进程测试单独使用应用私有库 `m4_exchange`，耗尽并等待保存后结束进程。恢复后的首个请求命中绿色杯子，再次导入 3 条均无变化，验证完成后清除测试库。

## 取消、失败与资源

- Android 另选一个专用空目录，在授权后、写入前将目录移走。系统返回 `io`，未生成文件，之前的文件保持完整。iOS 实测了选择取消和成功写入，未对系统文档提供方注入写入故障。
- [适配层测试](../packages/net_corgi/test/rule_list/mock_transfer_test.dart)包含中文和四字节字符、大小边界、取消、复核失败时丢弃凭证、系统未确认交付。[导入](../packages/net_corgi/test/rule_list/mock_import_test.dart)和[导出](../packages/net_corgi/test/rule_list/mock_export_test.dart)覆盖敏感项、范围和次数确认、冲突、容量、迟到回调、离开时的保存以及失败重试。选址期间首次命中一次性规则会阻断交付。
- [后台处理测试](../packages/net_corgi/test/rule_list/mock_background_test.dart)验证旧解析结果无法替换新预览。预览返回时取消计划并释放查看器，重复进出后的帧回调计数为 0。iOS 集成测试先绘制空白首帧，等待平台初始化语义树，再由测试框架记录资源基线。完整流程和冷启动均通过框架的退出检查。
- Android 使用系统文档授权，关闭输入输出流并在引擎卸载时停止执行器。iOS 协调文件读写并结束安全作用域访问。两个实现都不保留持久目录授权，不写自建临时文件，失败时只尝试删除本次新建的文件。未覆盖真机、云盘和异常断电。

## 构建与权限

从 `example/` 按[构建验证](../example/README.md#构建验证)执行。显式内测使用 Release 加 `NET_CORGI_INTERNAL=true`。检查 APK 中的 Manifest、DEX 和资源，以及 iOS 的 Runner、Info.plist 与包内资源。

| 构建 | Android ARM64 实际运行 [探针](../example/lib/build_probe.dart) | iOS 无签名设备包 |
|---|---|---|
| Profile | 版本 1、2，传输 2 次，入口关闭，无原生文件通道 | 编译通过，原生通道标识不存在 |
| Release | 版本 1、2，传输 2 次，入口关闭，无原生文件通道 | 编译通过，原生通道标识不存在 |
| 显式内测 | 版本 -1、-2，传输 1 次，检查器启用，文件交换关闭，无原生文件通道 | 编译通过，原生通道标识不存在 |

Android 三次均返回 `passed=true`、`exchange=false`、`noFileChannel=true`。Profile 的插件 `DEBUG` 标记也可为真，DEX 中保留通道常量。[Android 插件](../packages/net_corgi/android/src/main/java/dev/netcorgi/exchange/NetCorgiPlugin.java)额外核对构建类型，[iOS 插件](../packages/net_corgi/ios/net_corgi/Sources/net_corgi/NetCorgiPlugin.swift)仅在 Debug 注册。没有新增存储或媒体权限，Profile 保留 Flutter 调试所用的网络声明。六个非 Debug 产物均未发现示例 Mock 文件或集成测试插件。iOS 的非 Debug 构建未在签名真机上运行。

## 大文件复测

[测量程序](../example/integration_test/support/exchange_performance.dart)保留一条正常商品规则，把正文换成长字符串，生成 4,192,667 字节的输入。每端三轮，每轮预览并取消，再预览、提交到内存、导出回验、清空。单独计时第一次预览和导出，包含后台调度与校验，不含系统选址、磁盘操作和 SQLite 写入。

| Debug 模拟器 | 预览耗时，毫秒 | 导出耗时，毫秒 | 起始常驻内存 / 进程历史峰值 | 慢构建帧 / 采样帧 | 最长构建 |
|---|---|---|---|---|---|
| Android | 78、70、75 | 113、97、95 | 480.2 / 513.9 MiB | 0 / 10 | 9.99 ms |
| iOS | 73、67、59 | 102、105、103 | 450.9 / 495.7 MiB | 0 / 10 | 10.20 ms |

上表来自保留测试库、等待进程重启的那一轮。另按示例中的默认 `flutter test` 命令各复跑一次，同一进程内重新打开 SQLite，两个平台均通过。Android 采到 11 帧，最长 12.42 ms，iOS 采到 10 帧，最长 9.54 ms，两端仍无超阈值构建帧。

原先在主线程同步解析时，Android 和 iOS 各采到 3 个超过 16.67 ms 的构建帧，最长约 66 ms。现在超过 256 KiB 的文件在后台解析，定义预算达到 512 KiB 的导出在后台预编码并按 v1 回验。选择目录后仍在当前实例同步核对规则、隐私与次数。后台处理增加了调度开销，耗时与帧耗时应分开看。

以上内存取自 `ProcessInfo.currentRss` 与 `maxRss`，包含 Flutter 引擎、测试和此前的商品演练。慢帧按 `FrameTiming.buildDuration` 大于 16,667 微秒统计。测试只采样运算期间的帧，不代表滚动大正文、复杂嵌套 JSON、光栅化或低内存真机的性能，不能用进程峰值推断单文件增量或排除所有泄漏。

## 仓库回归

工作区枚举、改动文件格式检查、纯 Dart 严格分析、Flutter 工作区与分包静态检查均通过。核心 120、界面 77、Dio 44、存储 8、示例 11，合计 260 项。相比 M3 新增 25 项，其中核心 3 项、界面 21 项、示例 1 项。另在 Android、iOS 两端分别复跑原有[商品五步演练](../example/integration_test/products_test.dart)和[SQLite 集成测试](../example/integration_test/storage_test.dart)，均通过。移动端集成测试单列，未计入上述 260 项。

## 复测方法

常规自动化见[示例说明](../example/README.md#在手机上导入导出-mock)。下面是需要手动操作系统选择器的独立测试包，在 macOS 的 `example/` 中按目标平台构建。使用专用模拟器，确保不影响已有应用和剪贴板。

```sh
SAMPLE=$(base64 -i ../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json | tr -d '\n')
ARGS=(-t integration_test/mock_exchange_test.dart --dart-define="NET_CORGI_SAMPLE=$SAMPLE" --dart-define=NET_CORGI_SYSTEM_FILES=true)
flutter build apk --debug --target-platform android-arm64 "${ARGS[@]}"
flutter build ios --debug --simulator "${ARGS[@]}"
```

1. 把样本放入系统文件目录，另建一个可写子目录。安装对应的 Debug 测试应用，打开应用并观察 `NC_M4_` 日志。首次选择时取消，第二次选样本。预览和商品操作由[测试程序](../example/integration_test/mock_exchange_test.dart)执行。导出时选择可写子目录并确认授权。应用会主动复制并粘贴本次的合成数据。
2. 等待 `NC_M4_SAVED` 和测试通过，结束进程。直接再次启动同一安装，保留应用数据。确认 `NC_M4_RESTORED revision=101 calls=0 remaining=0 unchanged=3` 和测试通过。若只想复测跨进程恢复，改用 `NET_CORGI_RESTART=true` 替代 `NET_CORGI_SYSTEM_FILES=true`，输入与保存使用内存替身。
3. 取出两次实际保存的 `mock-*.netcorgi.json`，分别执行 `dart ../packages/net_corgi_core/bin/netcorgi_validate.dart "$FILE"`。将对端文件的 Base64 用 `--dart-define="NET_CORGI_PEER=$PEER"` 附加到下一轮构建，确认 `NC_M4_PEER order=true switches=100 unchanged=3`。
4. Android 写失败测试可另加 `--dart-define=NET_CORGI_REMOVE_DIRECTORY=true`。出现 `NC_M4_CHOOSE_EMPTY` 时只选单独创建的空测试目录，在 `NC_M4_MOVE_EMPTY` 后的三秒内重命名该目录。应记录 `NC_M4_WRITE_FAILED`。常规演练无需启用这个选项。
