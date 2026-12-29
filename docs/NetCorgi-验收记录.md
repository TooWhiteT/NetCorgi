---
title: NetCorgi v0.1.0 验收记录
type: validation
last_verified: 2026-12-29
---

# NetCorgi v0.1.0 验收记录

本次验收到发布预检为止。三个包都保留 `publish_to: none`。验收数据来自离线合成请求，未上传包、安装到真机或配置开发签名。

## 测试和回归

环境为 Apple Silicon、macOS 15.8.3、Xcode 26.0.1、Flutter 3.50.3、Dart 3.14.3、Dio 5.11.1 和 material_ui 1.14.0。根目录执行 `flutter pub get`，五个 workspace 成员共用根锁文件。`dart pub workspace list`、根目录与各库的静态分析通过。按格式化后的 Dart 源码检查了 80 个文件的中文文档注释和行数。最长文件 288 行，最大 Widget 连同 State 为 187 行，均不含空行和纯注释行。

| 范围 | 通过数 | 验证内容 |
|---|---:|---|
| [核心](../packages/net_corgi_core/test/) | 42 | 时钟、记录流、匹配、事务改写、取消、脱敏和容量 |
| [Flutter 界面](../packages/net_corgi/test/) | 37 | 控制器、路由与浮层、筛选、详情、草稿、规则管理 |
| [Dio](../packages/net_corgi_dio/test/) | 32 | HTTP 分支、严格模式、流、重试、取消、清理、隐私 |
| [示例](../example/test/) | 6 | 离线适配器、两种商品演练、无版本空列表、性能入口、生产构建参数 |
| 合计 | **117** | 不含以下五个模拟器的集成测试 |

各包命令见[本地开发](../README.md#本地开发)。当次修复已补入测试，包括零延迟 Mock 生成后、交付前销毁实例应返回一次取消，以及 [04 节](NetCorgi-实施文档.md#04-规则接口)省略版本号的空列表应正常显示。

| [用例](NetCorgi-实施文档.md#11-回归矩阵) | 断言摘要 |
|---|---|
| C01–C02 | 不同来源乱序完成仍按尝试关联。20 个并发请求争用一次性规则，命中 1 次，另外 19 次进入传输层。 |
| C03–C04 | 越界或回调异常时返回完整原响应。延迟中取消和交付前释放均只完成一次，不发生传输。 |
| D01–D02 | 200、503、自定义状态判定、错误正文开关、超时与连接失败进入相应分支。重复安装只记一次，重试另计，缓存跳过完成回调后标记未知。 |
| D03 | 上传、下载和 SSE 不重复读流或改写字节。大型 JSON 按预览上限处理，可在详情滚动、关闭并继续请求。 |
| U01–U02 | 普通应用、Router、已有 builder 和手动入口均有覆盖。验证宿主路由、表单、滚动、键盘、语言与明暗主题。数组、含点键名、删除、设空、语法错误、放弃和保存均有断言。 |
| P01–P02 | 头、查询参数、嵌套数组和异常中的标记未进入历史、搜索、复制或预填，业务数据保留。关闭面板后继续采集并保留规则，清空不回流，停用或释放后废弃旧任务和草稿。 |
| R01 | Android 已运行四种构建。iOS 在下述确认范围内完成，真机运行待验。 |

## 双端商品演练

[集成测试](../example/integration_test/products_test.dart)与[组件测试](../example/test/support/products_flow.dart)使用相同的页面操作。业务客户端只安装公开拦截器，内存适配器单独计数。无需更换 Dio、提供全局导航键或添加检查器专用的原生配置。

| 平台 | 实际运行 | 结果 |
|---|---|---|
| Android | API 24、34、37 模拟器 | 三组均通过。API 37 另实测系统返回键可逐级退出编辑器和详情。 |
| iOS | iPhone 14 模拟器 16.4、iPhone 17 Pro 模拟器 26.0 | 两组均通过。 |
| iOS 待补 | 最低部署目标 15.0、稳定版主线 27 | 本机 Xcode 请求 15.0、15.5、27.0 时均报告该版本不可下载，未运行。 |

Android 示例使用 Flutter 的最低版本设置，实测包含 Android 7.0 和 Android 17，版本对应关系见 [Android API 对照表](https://developer.android.com/guide/topics/manifest/uses-sdk-element)。iOS 目标以工程设置和 [Apple 版本记录](https://support.apple.com/en-us/100100)为依据。按 [Xcode 系统要求](https://developer.apple.com/xcode/system-requirements)，Xcode 27 需要 macOS 26.6 或更新版本。本次未升级系统或 Xcode，未调整部署目标。**M4-01 保留未完成**，仅对表中实际测试的组合给出结论。

首次加载显示蓝色杯子，价格 39、版本 1。一次性空列表 Mock 不增加传输，再次刷新恢复版本 2。持续 Rewrite 后版本 3，原始快照为 39，交付快照及页面为 19。停用规则后价格恢复为 39，版本 4。代码和界面两条路径的适配器累计计数均为 **1 → 1 → 2 → 3 → 4**。编辑器保存或放弃均不重发。独立严格实例在匹配、未匹配、仅 Rewrite、禁用模拟及忽略采集的场景中传输均为 0。

## 构建开关

[构建探针](../example/lib/build_probe.dart)主动启用检查器、注册一次 Mock 和一次 Rewrite 并调用两次接口。检查响应、传输、记录、规则、引擎及浮层，另尝试创建严格实例。表中普通构建都未传入内测开关。

| 构建 | Android API 37 模拟器运行 | iOS 验证 |
|---|---|---|
| Debug | 返回 −1、−2，传输 1 次，2 条记录、2 条规则，有引擎和浮层 | 26.0 模拟器运行，结果一致 |
| Profile | 返回 1、2，传输 2 次，记录和规则均为 0，无引擎和浮层，拒绝严格实例 | 无签名编译通过，Runner.app 23.1 MB |
| Release | 同普通 Profile | 无签名编译通过，Runner.app 15.2 MB |
| Release 显式内测 | 同 Debug | 无签名编译通过，Runner.app 17.4 MB |

内测使用 `--dart-define=NET_CORGI_INTERNAL=true`。按本次确认范围，iOS Profile、Release 和内测构建只运行 `flutter build ios --no-codesign` 对应编译，**三种构建的真机运行结果仍待验证**。表中大小来自 Flutter 构建输出。

[生产构建脚本](../example/tool/build_production.dart)拒绝命令行、环境变量和编码参数携带的内测开关。实测传入 `--dart-define=NET_CORGI_INTERNAL=true` 在调用 Flutter 前返回 64。此检查只覆盖使用该脚本的构建流程。

最终以商品页为入口运行脚本，Android 的 armeabi-v7a、arm64-v8a、x86_64 三个 Release APK 均构建成功，分别为 14.0、16.4、17.6 MB。iOS 无签名 Release 构建成功，Runner.app 为 15.8 MB。Android 示例沿用模板的调试签名，产物只用于本地验证。修复后在 Android API 37 和 iOS 26.0 模拟器复跑五步演练，均通过。

## 性能基线

[测量程序](../example/lib/benchmark.dart)每组单独启动进程，固定同一平台的设备、60 Hz、商品接口和合成数据，每帧调用一次。预热 16 次，正式 120 次，四组分别为未接入、已安装拦截器但停用实例、仅采集、采集并展示最新详情。每组含预热共传输 136 次，历史条数依次为 0、0、136、136。

请求耗时从调用 Dio 到收到结果，排除等待下一帧的时间，按最近秩法统计。峰值 RSS 为 `ProcessInfo.maxRss` 报告的整个进程峰值。慢帧按 `FrameTiming` 的构建或光栅化时间超过一帧预算计数，每帧最多计一次。帧数来自引擎回报，可能与请求数不同。

| 环境与场景 | P50 / P95 / P99（微秒） | 峰值 RSS（字节） | 慢帧 / 总帧 | 包体积 |
|---|---:|---:|---:|---:|
| Android 未接入 | 1,300 / 7,478 / 13,405 | 186,429,440 | 92 / 120 | 16,685,541 B |
| Android 关闭 | 2,904 / 11,457 / 26,501 | 184,954,880 | 112 / 120 | 16,816,685 B |
| Android 采集 | 2,033 / 9,642 / 11,844 | 185,806,848 | 99 / 120 | 16,816,685 B |
| Android 详情 | 2,451 / 7,492 / 14,258 | 192,126,976 | 105 / 121 | 17,668,653 B |
| iOS 未接入 | 642 / 1,424 / 1,836 | 519,372,800 | 0 / 120 | 174,524 KiB |
| iOS 关闭 | 736 / 1,369 / 1,959 | 522,059,776 | 0 / 120 | 174,524 KiB |
| iOS 采集 | 690 / 1,434 / 2,362 | 522,584,064 | 0 / 120 | 174,524 KiB |
| iOS 详情 | 1,181 / 2,602 / 4,433 | 530,317,312 | 1 / 121 | 174,524 KiB |

- Android 为 API 34、arm64、SwiftShader 软件渲染、Release 内测构建，体积为单架构 APK 文件字节数。未接入时已有 92 个慢帧，同期有其他构建负载。此次慢帧偏高且波动大，无法从单轮差异推断检查器的净开销。
- iOS 为 26.0、iPhone 17 Pro 模拟器、Debug，体积为 `du -sk` 统计的模拟器 Runner.app 占用。此值不能推算签名 IPA 大小。两平台的构建模式不同，数据仅供同环境复测。
- **暂定复测预算**　按各端四组中最高 P95 和峰值 RSS 向上留出余量。相同脚本及设备下，Android P95 目标 ≤ 14 ms、RSS ≤ 210 MiB，iOS 模拟器 P95 ≤ 3.2 ms、RSS ≤ 560 MiB。超出时在空闲机器重复三轮分析。慢帧暂记观察项，需独立负载复测。以上仅用于发现回归，不能作为真机性能承诺。
- **容量设置**　保留通过边界测试的默认值，历史 200 条、单份预览 256 KiB、快照合计 20 MiB、慢请求 3 秒。规则独立限制为 100 条和 4 MiB。此轮小数据不支持放宽上限，缓存字节上限不能代替进程内存监测。

## 发布材料

三个库包的目录名、`pubspec.yaml` 包名和公共入口一致，版本均为 `0.1.0`，许可均为 MIT，署名 2026 NetCorgi contributors。逐包检查了 README、CHANGELOG、LICENSE 和 `example/main.dart`。仓库与示例说明涵盖安装顺序、严格模式范围、流式数据限制和 Rewrite 的传输行为。

| 包 | 声明的 SDK 与运行时依赖 | 示例验证 |
|---|---|---|
| [net_corgi_core](../packages/net_corgi_core/) | Dart `^3.14.3`，无运行时包依赖 | `dart run example/main.dart` 通过 |
| [net_corgi](../packages/net_corgi/) | Dart `^3.14.3`、Flutter `>=3.50.3`、material_ui `^1.14.0`、核心 `^0.1.0` | 示例 Flutter bundle 编译通过 |
| [net_corgi_dio](../packages/net_corgi_dio/) | Dart `^3.14.3`、Flutter `>=3.50.3`、Dio `^5.11.1`、核心与界面 `^0.1.0` | 示例 Flutter bundle 编译通过 |

在两个 Flutter 包目录使用 `flutter build bundle --no-pub -t example/main.dart --asset-dir=build/example_bundle` 检查编译。示例运行步骤见各包 README。当前记录仅覆盖上述实测 SDK 和依赖版本。

## 发布预检

2026-12-29 补齐三个包的 `repository` 后，在干净的本地提交 [973d7d4](https://github.com/TooWhiteT/NetCorgi/commit/973d7d45ecb8f21aeab0d9c2445cfa59302c3867) 上按依赖顺序进入各包目录，重新运行 `dart pub publish --dry-run`。下表中的包名链接对应各自的 GitHub 源码目录，访问均返回 HTTP 200。

| 顺序 | 包 | 文件数 | 压缩大小 | 退出码 | 检查结果 |
|---|---|---:|---:|---:|---|
| 1 | [net_corgi_core](https://github.com/TooWhiteT/NetCorgi/tree/main/packages/net_corgi_core) 0.1.0 | 25 | 33 KB | 0 | 通过，0 条警告 |
| 2 | [net_corgi](https://github.com/TooWhiteT/NetCorgi/tree/main/packages/net_corgi) 0.1.0 | 37 | 55 KB | 0 | 通过，0 条警告 |
| 3 | [net_corgi_dio](https://github.com/TooWhiteT/NetCorgi/tree/main/packages/net_corgi_dio) 0.1.0 | 15 | 16 KB | 0 | 通过，0 条警告 |

**结论**　三个包的项目网址警告均已消除。逐项核对归档路径，与各包目录下 Git 跟踪的文件完全一致，不含构建输出或本机配置。三个包均保留 `publish_to: none`，未执行实际发布。本次复查还通过了工作区列表检查、静态分析和 6 项示例测试。

**依赖解析**　工作区内三个包的版本依赖均可解析。另在工作区外用各包清单副本仅去掉 `resolution: workspace` 后重新运行 `flutter pub get`。核心解析成功，界面和 Dio 因 pub.dev 尚无 `net_corgi_core` 均返回 69。此项单独验证首发依赖的可用性，与上表的预检退出码分开记录。

## 待验事项

1. 补跑 iOS 15 与 27 的商品演练，再判定 M4-01。保留 iOS Profile、Release 与内测构建的真机运行检查。
2. 在空闲设备上复测 Android 慢帧，复核暂定性能预算。
3. 首发时，待 pub.dev 可解析核心包后复检界面包，待核心和界面包均可解析后复检 Dio 包。当前三个包均未发布。
