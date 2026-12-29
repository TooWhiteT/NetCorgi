# NetCorgi 仓库指南

NetCorgi 是 Flutter 应用内的网络检查库。先看 [README](README.md) 了解实现进度，再按任务查阅[实施文档](docs/NetCorgi-实施文档.md)。文档中的 API 和回归用例是设计目标，实际可用接口以各包的公共入口为准。修改设计时编辑 Markdown，PDF 用于评审。

## Git 提交信息

生成或执行 Git 提交时，提交信息首行统一使用 `<类型> <版本号> <本次提交内容>`。三部分之间各用一个半角空格分隔，实际提交时去掉尖括号，类型后不加冒号。

- 类型使用下表中的小写标识。一次提交涉及多类改动时，按主要目的选择一个类型。
- 从本次提交对应的 `pubspec.yaml` 读取 `version`，去掉 `+` 及其后的构建号，不加 `v` 前缀。若本次提交更新了版本号，使用更新后的版本号。
- 本次提交内容用简体中文简明说明具体改动。为暂存区生成提交信息时，只描述已暂存的改动。

| 类型 | 适用场景 |
| --- | --- |
| `feat` | 新增功能 |
| `fix` | 修复缺陷 |
| `perf` | 性能优化 |
| `refactor` | 重构代码 |
| `docs` | 编辑文档或代码注释 |
| `test` | 新增或修改测试 |
| `build` | 修改构建脚本或依赖 |
| `ci` | 修改持续集成配置 |
| `chore` | 其他杂项，如修改 `.gitignore` |
| `revert` | 回滚某次提交 |

示例

```text
feat 1.0.0 增加自选照片拼图功能
fix 1.0.0 修复屏幕旋转后拼片落点偏移的问题
docs 1.0.0 为 lib 目录补充中文文档注释
```

## 中文文档注释

- 在本项目中新增或修改代码时，必须为涉及的类型、构造函数、函数、方法和属性补充或更新简体中文文档注释，包括私有成员。
- Dart 代码使用 `///`，写在声明及其 `@override` 等注解之前。其他语言使用各自的文档注释格式。
- 首句概括用途或行为。按需说明参数含义、返回值、边界条件、副作用和异常。Dart 中用 `[参数名]` 引用参数。
- 对难以从代码直接看出的实现细节，用中文行内注释解释原因，例如坐标换算的单位、拼图吸附的判定依据或动画时序。避免逐行复述代码。
- 完成前检查本次改动，确保注释与实现一致。不要为了补注释而改动无关代码或工具自动生成的文件。

## 包与依赖

- `packages/net_corgi_core/` 保持纯 Dart。请求记录、规则匹配、脱敏与内存存储放在这里，避免引入 Flutter、Dio 或平台依赖。
- `packages/net_corgi/` 负责控制器、页面、浮层和可嵌入组件。界面与代码调用共用核心规则，关闭面板不应中断采集。
- `packages/net_corgi_dio/` 负责 Dio 拦截器、响应和异常转换。通过 `lib/net_corgi_dio.dart` 导出界面与核心公共类型，保持宿主只需导入一个 NetCorgi 包。
- `example/` 是独立的 Android 和 iOS 宿主。通过公开入口验证接入，使用合成数据，保持示例可离线运行。

## 功能分包与代码可读性

- 遵循 [Flutter 架构指南](https://docs.flutter.dev/app-architecture/case-study#package-structure)和 [Dart 包布局规范](https://dart.dev/tools/pub/package-layout#implementation-files)，按功能和职责划分包。各库包在 `lib/src/` 下按功能组织实现，跨包只通过公共入口访问。
- 遵循[单一职责原则](https://docs.flutter.dev/app-architecture/recommendations#separation-of-concerns)。每个文件、类和 Widget 聚焦一项职责。Widget 负责展示和交互，业务逻辑交给控制器或核心模块。
- 本项目规定每个文件的功能代码不超过 **500 行**，每个 Widget 不超过 **200 行**。`StatefulWidget` 与对应的 `State` 合并计数。按格式化后的代码统计，空行和纯注释行不计入。
- 保持代码精简易读。职责混杂或超过行数上限时，按职责提取独立模块或子 Widget，避免为压缩行数合并语句或删减必要注释。

## 开发与检查

按 [.fvmrc](.fvmrc) 使用 Flutter 3.50.3 和同一 SDK 中的 Dart 3.14.3。所有成员共用根目录的 `pubspec.lock`。首次设置或依赖变更后，在根目录运行 `flutter pub get`。

从根目录执行以下检查。

```sh
dart pub workspace list
flutter analyze --no-pub
(cd example && flutter test --no-pub)
```

- 遵循 `analysis_options.yaml` 中的 `flutter_lints`。对改动的 Dart 文件运行 `dart format`。文档、注释和测试描述沿用中文。
- **防止内存泄漏和内存溢出（OOM）。** 新增或修改代码时，检查资源的生命周期。组件或实例销毁时，取消其持有的订阅和定时器，移除监听器，释放自建控制器。为历史记录、正文快照和规则数据设置容量上限，按需解析大响应，避免重复复制完整正文。
- 当前的 `example/test/app_test.dart` 只验证离线启动。新增行为时，在对应包的 `test/` 下添加 `*_test.dart`。在核心包目录运行 `dart test`，在界面或 Dio 包目录运行 `flutter test --no-pub`。首次添加测试时补齐相应的测试依赖。
- 手动验证时在 `example/` 运行 `flutter run --no-pub`。按实施文档第 10–11 节选择验收步骤与回归用例。

## 实现网络功能时

- 每次请求尝试最多选一条规则。若规则限制了生效次数，在首次异步等待前原子扣减剩余次数。Mock 和模拟异常在本地完成。严格模式下，未匹配或仅匹配 Rewrite 的请求也必须在本地失败。
- Rewrite 会触发底层传输。在独立副本上应用整组修改，任一修改失败时交付原响应。测试用内存适配器独立统计传输次数，同时断言宿主结果和检查器状态。
- 历史记录、搜索、复制与编辑预填只使用脱敏副本。无法安全脱敏时仅保留元数据。普通 Profile 和 Release 构建关闭采集、规则和界面入口。
