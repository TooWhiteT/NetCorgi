---
title: NetCorgi 实施文档
type: architecture
status: draft
implementation: release-candidate
last_verified: 2026-12-29
---

# NetCorgi 实施文档

Flutter 网络检查、Mock 与响应重写 · 首版目标 v0.1.0

为已有 Dio 的 Flutter 应用提供一个调试库。接入者添加一个依赖，在网络客户端注册拦截器，按需挂载检查器。测试人员可以在手机上把一次真实响应改成下一次请求的测试数据。

> **v0.2.0 增量**　[SQLite 规则存储](../packages/net_corgi_storage/README.md)已独立实现，默认仍为内存模式。下文的首版验收范围保持不变。

> **交付状态**　v0.1.0 已实现三个本地库包和离线示例，尚未发布。实际接口以各包公共入口为准，已测平台和待验项见[验收记录](NetCorgi-验收记录.md)。

### 首版通过标准

1. 在 Android 和 iOS 示例应用里各接入一次。保留宿主的 Dio、路由和状态管理，不要求异步初始化、全局导航键或原生配置。
2. 在同一接口上先加载原始数据，再用 Mock 返回空列表，最后用 Rewrite 只改价格。核对页面结果与底层调用次数。
3. 严格测试模式下未匹配请求在本地失败。普通 Profile 和 Release 构建关闭采集、入口和规则。

### 按任务阅读

- **接入应用**　[01 最小接入](#01-最小接入) · [02 界面与路由](#02-界面与路由)
- **开发库**　[03 包与实例](#03-包与实例) · [04 规则接口](#04-规则接口) · [05 匹配与执行](#05-匹配与执行)
- **实现响应修改**　[06 Dio 适配](#06-dio-适配) · [07 响应编辑](#07-响应编辑)
- **控制风险**　[08 记录与容量](#08-记录与容量) · [09 环境与隐私](#09-环境与隐私)
- **测试与发布**　[10 示例验收](#10-示例验收) · [11 回归矩阵](#11-回归矩阵) · [12 实施与发布](#12-实施与发布)

## 01 最小接入

示例沿用宿主的 Material 导入。已有 Dio 的宿主只需新增 `net_corgi_dio`。在创建客户端时安装一次拦截器。需要悬浮按钮时，再把 `NetCorgi.builder` 交给应用。

### 新增依赖

仓库内的 [example/pubspec.yaml](../example/pubspec.yaml) 通过 workspace 将以下版本约束解析到本地库包。三个库包尚未发布，独立宿主从公共仓库安装仍需等待上游版本可解析。

```yaml
dependencies:
  net_corgi_dio: ^0.1.0
```

### 两处接入

```dart
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

void installInspector(Dio dio) {
  dio.interceptors.add(NetCorgi.interceptor(name: 'API'));
}

Widget buildApp(Widget home) {
  return MaterialApp(
    builder: NetCorgi.builder,
    home: home,
  );
}
```

在第一次请求前调用 `installInspector(dio)`。实际项目把其中一行放到原有客户端工厂即可。不要在 Widget 的 `build` 里反复注册。已有 Retrofit 服务沿用其底层 Dio。

### 第一次验证

1. 在 Debug 下触发一次商品列表请求。悬浮入口应能打开列表，记录从进行中变为完成，显示来源 `API`、方法、路径、状态和耗时。
2. 打开响应，保存一条仅生效一次的空列表 Mock。刷新两次，第一次显示空状态，第二次恢复原数据。完整演练见[示例验收](#10-示例验收)。
3. 去掉 `builder` 后，同一客户端仍能采集和执行规则。没有安装拦截器的客户端不会被自动接管。

## 02 界面与路由

入口只负责展示。采集器、规则与记录跟随检查器实例，关闭面板或切换宿主页面不会清空记录。

### 三种打开方式

| 场景 | 接入方式 | 关闭行为 |
|---|---|---|
| 默认悬浮按钮 | `MaterialApp` 或 `MaterialApp.router` 使用 `NetCorgi.builder` | 关闭检查器后回到原页面，保留表单与滚动位置 |
| 宿主已有调试菜单 | 按钮调用 `NetCorgi.open(context)` | 使用按钮所在的导航栈，重复点击只打开一次 |
| 宿主自行注册路由 | 页面返回 `const NetCorgiPage()` | 宿主管理进退栈，也可只嵌入子组件 |

### 已有 builder 的应用

```dart
TransitionBuilder withInspector(TransitionBuilder existing) {
  return (context, child) => NetCorgiOverlay(
    child: existing(context, child),
  );
}
```

把包装结果传给 `builder`。已有构建器继续处理原始 `child`。Flutter 的 [MaterialApp.builder](https://api.flutter.dev/flutter/material/MaterialApp/builder.html) 在 Navigator 或 Router 上方，浮层应自行承载检查器内部导航。手动入口则使用 [Navigator 下方的 context](https://api.flutter.dev/flutter/widgets/Navigator/of.html)。无需替换宿主的 `navigatorKey`。

### 首版界面契约

- **网络列表**　按路径、域名、方法、客户端及状态筛选。保留进行中、失败、慢请求和 Mock 来源标记。支持暂停采集与清空记录。
- **地址复制**　长按请求行复制不含查询参数的路径，点按进入概览。概览分开展示请求方法、域名、路径和查询参数，支持单独复制域名、路径、查询参数或一键复制完整 URL。复制只读取脱敏记录，路径隐藏时仅提供域名复制。
- **详情与规则**　概览、请求、响应三页签。响应页进入编辑器。规则页提供新增、复制、启停、排序、删除和命中次数。规则生效时持续显示提示。
- **组件**　导出 `NetRequestList`、`NetRequestDetail`、`NetMockRuleList`、`NetJsonViewer`。默认跟随系统明暗主题，提供中英文文案。
- **返回与手势**　悬浮按钮可拖动、吸边和隐藏。检查器关闭时只有按钮区域接收触摸。打开后先退出编辑器、详情和面板，再交还宿主返回事件。

## 03 包与实例

一个仓库管理多个包。首版只发布核心、Flutter 界面和 Dio 适配器。接入者只导入适配器的公共入口，底层包由它依赖并导出。

| 目录 | 责任与依赖 |
|---|---|
| `packages/net_corgi_core/` | 纯 Dart。定义请求模型、规则、匹配器、脱敏、内存记录和事件流。无 Flutter、Dio 或平台依赖 |
| `packages/net_corgi/` | 依赖核心。提供控制器、默认实例、页面、浮层、主题与本地化。UI 通过控制器调用同一套规则 |
| `packages/net_corgi_dio/` | 依赖 Flutter 界面、核心与 Dio。转换响应和异常，提供 `NetCorgi` 静态入口，导出配置、模型与 Widget |
| `example/` 与 `docs/` | 提供可离线演练的 Flutter 应用、接入说明、回归用例和迁移记录 |
| `packages/net_corgi_storage/` | v0.2.0 可选模块。依赖纯 Dart 核心和 sqflite，负责 Debug 规则存储和删除。核心无需引入数据库或平台插件 |

### 一套实例管理方式

```dart
void bindClients(Dio api, Dio files) {
  api.interceptors.add(NetCorgi.interceptor(name: 'API'));
  files.interceptors.add(NetCorgi.interceptor(name: 'Files'));
}
```

`NetCorgi` 静态方法委托给当前 isolate 内的共享实例。不同名称可筛选来源，名称不提供数据隔离。每个客户端创建自己的拦截器，重复经过同一实例时复用本次尝试的记录。

需要隔离时用 `NetCorgi.create()`，从返回的实例获取 `interceptor()`，并把同一实例的 `controller` 交给页面。规则、统计和历史互不共享。测试结束调用 `dispose()`，只清理本实例的任务与订阅，宿主负责移除拦截器和关闭 Dio。

### 依赖边界

核心公开 `NetCorgiAdapter` 契约，输入标准请求、响应和失败事件，输出放行、模拟或改写决定。Dio 类型只在适配包出现。后续 `net_corgi_http` 提供 `NetCorgi.wrapClient(client)`。两种适配器共存时，通过导入前缀区分入口，并显式传入同一控制器。依赖方向参考 [Flutter 包开发指南](https://docs.flutter.dev/packages-and-plugins/developing-packages)。

### 可选规则持久化

首次业务请求前等待 `NetCorgi.createPersistent` 完成。控制器恢复规则定义、顺序、总开关、单条开关和命中数。所有修改都由同一规则表触发，等待中的多次提交合并为最新快照。有限次规则先同步扣次，再等待写入。存储失败会提示并保留内存动作，Mock 不会因写入异常改为真实传输。

规则定义分片与计数按事务更新。读取失败不覆盖原库，正常释放不删除规则，撤回时先停止采集和在途动作、等待写入结束再删除文件。不持久化历史或回调。命名空间独占，正文只使用合成数据，含敏感键或占位符的规则整体跳过。

## 04 规则接口

UI 和代码共用规则。以下示例互相独立，分别演示模拟成功、修改字段和模拟异常。注册只影响后续请求。

### 模拟一次空列表

```dart
NetCorgi.mock(
  method: 'GET',
  host: 'api.example.test',
  path: '/products',
  statusCode: 200,
  delay: const Duration(milliseconds: 300),
  body: {'data': {'items': []}},
  times: 1,
);
```

### 修改真实数据中的一个字段

```dart
NetCorgi.rewrite(
  method: 'GET',
  host: 'api.example.test',
  path: '/products',
  fields: {'data.items[0].name': '超长标题测试'},
);
```

需要动态逻辑时，可将 `fields` 换成 `onResponse`。回调接收独立副本，修改后返回该副本。两者互斥，冲突在注册时直接报错。

### 模拟网络异常

```dart
NetCorgi.mockError(
  method: 'GET',
  host: 'api.example.test',
  path: '/products',
  error: NetError.timeout,
);
```

`mockError` 模拟超时或连接异常。HTTP 503 则通过 `mock(statusCode: 503, ...)` 配置，让宿主按自己的 HTTP 策略处理。延迟只是等待时间，不会自动等价为超时。

`enableMock()` 和 `disableMock()` 切换干预总开关，保留规则和各类能力配置。`clearRules()` 删除规则。清空记录、暂停采集均不改变这些规则。严格测试模式的限制见下一节。

## 05 匹配与执行

每次请求在进入拦截器时确定一条规则，后续按该规则版本执行。慢请求等待期间修改规则，只影响新请求。关闭或释放整个实例按下文的中断规则处理。

### 如何选出一条规则

1. **确定范围**　首版按客户端名、协议、方法、Host、端口、路径和可选 Query 匹配。方法转大写，域名转小写。区分路径大小写和尾斜杠，不将编码斜杠合并为路径分隔符。
2. **比较条件**　已声明的条件全部满足才命中。Query 仅比较指定键，重复值按出现顺序比较。UI 从记录创建时默认带上来源、协议、域名、有效端口、方法和路径。代码省略可选条件表示不限，面板显示实际范围。
3. **解决冲突**　按优先级从高到低，同级按列表顺序。新增规则默认追加，拖动可调整顺序。Mock、异常和 Rewrite 共用排序，一次只执行第一条。
4. **占用次数**　在第一次异步等待前选中规则并原子扣减剩余次数。`times: 1` 最多命中一次，省略则持续生效。取消和改写失败仍计一次命中，另记执行结果。

### 决策表

| 命中情况 | 允许发送 | 终态处理 |
|---|---|---|
| 普通模式，无匹配 | 是 | 原响应或原异常 |
| Mock 或模拟异常 | 否 | 直接产生结果。配置执行失败时返回本地错误，禁止改发真实请求 |
| Rewrite | 是 | 收到可编辑响应后修改。字段失配或回调异常时保留原响应并标明原因 |
| 严格测试模式 | 否 | 只允许能在本地完成的 Mock 和模拟异常。无匹配、仅匹配 Rewrite 或模拟已关闭时返回本地错误 |

### 中断与重试

延迟中的请求收到取消信号时结束等待，只交付一次取消结果。销毁实例后丢弃迟到的记录更新，未完成的本地 Mock 结束为本地取消，已发出的真实请求由宿主管理并跳过改写。重试视为新尝试，重新匹配并单独计次。严格模式只约束已接入的客户端。

## 06 Dio 适配

首版在 [Dio 拦截器](https://pub.dev/documentation/dio/latest/dio/Interceptor-class.html)中处理普通 JSON 与文本。下表描述的是 Inspector 交还给下一处理环节的内容。宿主后续拦截器仍可改变业务最终收到的结果。

### 三个回调的职责

| 回调 | 处理步骤 |
|---|---|
| `onRequest` | 生成本地尝试 ID，记录开始时间并选择规则。放行时调用 `next`。Mock 直接构造绑定原 `RequestOptions` 的结果，跳过底层传输 |
| `onResponse` | 本地 Mock 已处理，直接传递。真实响应先生成脱敏快照，再在独立副本上执行 Rewrite。记录交付快照后继续宿主响应链 |
| `onError` | 区分 HTTP、连接、超时、证书、取消、解析和本地规则错误。记录允许保存的错误分类，保留原异常传递语义 |

### 模拟结果要走正确的分支

- **HTTP 成功与失败**　模拟 HTTP 状态码交给本次请求的 [validateStatus](https://pub.dev/documentation/dio/latest/dio/Options/validateStatus.html) 判定。接受时调用 `handler.resolve(response, true)`，拒绝时构造 `badResponse`，按 [receiveDataWhenStatusError](https://pub.dev/documentation/dio/latest/dio/Options/receiveDataWhenStatusError.html) 决定是否保留数据，再调用 `handler.reject(error, true)`。
- **宿主回调**　[resolve](https://pub.dev/documentation/dio/latest/dio/RequestInterceptorHandler/resolve.html) 和 [reject](https://pub.dev/documentation/dio/latest/dio/RequestInterceptorHandler/reject.html) 的后续处理参数默认关闭。显式打开对应链路，并标记本地结果，避免重复匹配、重复计数或再次 Rewrite。
- **并发与取消**　用私有上下文关联请求，避免覆盖宿主的 `extra`。用同一完成标记协调计时器、取消和回调。每个 handler 只完成一次。采集异常放行原始结果，不能把已命中的 Mock 转成真实请求。

### 安装顺序与能力限制

将检查器放在确定请求地址之后、把响应转换成业务模型之前。可能直接返回结果的缓存拦截器应放在检查器之前，否则完成回调可能被跳过。缺少结束回调的记录到期标为“结果未知”，不得影响原请求。严格测试还要给受测 Dio 安装遇到真实传输就失败的测试适配器，以发现绕行。

首版按 [responseType](https://pub.dev/documentation/dio/latest/dio/ResponseType.html) 返回 JSON 值或字符串，不保证复现底层解压、原始字节或自定义 Transformer。非法 JSON、精确流行为的测试留给 [HttpClientAdapter](https://pub.dev/documentation/dio/latest/dio/HttpClientAdapter-class.html) 层。上传、下载、SSE 只记可获取的元数据，不额外订阅流。

## 07 响应编辑

测试人员打开一条已完成的请求，进入「响应 → 编辑」。保存时选择数据来源和生效次数。保存动作本身不触发网络请求。

| 目标 | 保存内容 | 下一次调用 |
|---|---|---|
| Mock | 独立的测试响应、HTTP 状态、内容类型及可选延迟 | 本地返回完整测试数据，无需后端 |
| Rewrite | 变更字段、操作及目标路径，或一份显式替换的正文 | 先调用服务器，再把变更应用到新响应，未修改的字段随服务端更新 |
| 断点，后续版本 | 临时保留尚未交付的响应 | 编辑当前响应。超时按原值放行，主动取消优先 |

> **真实写操作仍会发生。** 测试下单、支付或删除等接口时，如果需要防止请求到达服务器，应使用 Mock 和严格测试模式。Rewrite 无法撤销服务端操作。

### 编辑器和变更语义

- **视图**　Tree 按值类型提供控件。JSON 视图提供格式化、定位错误和搜索。Raw 只展示允许查看的文本。切换视图共享同一份草稿，语法无效时保留草稿并禁止保存。
- **操作**　支持替换、新增、删除、设为 `null` 和数组编辑。设置 `null` 保留字段，删除才移除键。数组按当前草稿顺序执行，索引从 0 开始。
- **寻址**　`fields` 支持对象点路径和数组下标。内部保存键名与索引组成的路径段，避免含点键名产生歧义。快捷写法遇到歧义时改用树形编辑。
- **原子提交**　先在副本上应用整组修改并验证类型。目标缺失、越界或回调抛错时放弃全部修改，原响应继续交付。编辑器与回调都不能原地污染宿主对象。
- **正文与头**　保留 JSON、字符串类型和空正文的区别。正文变化后清除不再适用的长度、编码、摘要和实体标签。首版使用 Mock 改 HTTP 状态，Rewrite 聚焦正文。
- **历史记录**　分别保留允许展示的原始值和交付值。脱敏占位符永不写回真实字段。截断或隐藏的内容禁止直接保存成完整 Mock，需补入合成测试数据。

## 08 记录与容量

核心维护请求状态和经过脱敏的快照。Flutter 订阅变更，列表只读取摘要，进入详情时才构建 JSON 树和格式化文本。

### 最小数据契约

| 对象 | 必需信息 |
|---|---|
| `RequestRecord` | 尝试 ID、客户端名、方法、脱敏目标、开始时间、耗时、状态、HTTP 码、错误类型、数据来源 |
| `PayloadSnapshot` | 允许显示的头、内容类型、正文预览、大小及其来源、已脱敏或已截断的原因 |
| `Rule` | 稳定 ID、版本、名称、条件、动作、优先级、启用状态、剩余次数与命中次数 |
| `RuleResult` | 本次命中的 ID 和版本、是否执行成功、失败原因、是否在本地结束或继续放行。真实传输次数由测试适配器独立统计 |

用系统时间显示发生时间，用单调计时器计算耗时。进行中记录就地更新为完成、失败或取消。慢请求按阈值额外标记。只在有可靠依据时显示大小，区分声明长度、估算值与未知，避免把格式化 JSON 的长度当作网络流量。

### 建议的初始预算

| 限制 | 初值 | 达到上限时 |
|---|---|---|
| 记录条数 | 200 条 | 优先淘汰最旧的已结束记录。全部进行中时跳过新记录的展示，规则仍执行 |
| 单份正文预览 | 256 KiB | 按 UTF-8 字节限制，不切断字符。无法安全脱敏时只留元数据 |
| 历史内容总量 | 20 MiB | 合并计算请求、原始响应和交付快照。优先淘汰旧快照，禁止无界缓存 |
| 慢请求 | 3 秒 | 标记并支持筛选，不修改 Dio 超时配置 |

这些数值用于第一轮压测。内容预算只覆盖缓存数据，不等于 Dart 堆峰值。规则持有的合成数据也要单独限量，超限时拒绝保存并说明原因。默认不落盘。

### 更新与清理

列表合并同一帧的通知，详细内容按需展开。暂停只停止接收新记录。清空记录时更新批次号，旧请求结束后不得重新插入。没有面板订阅时仍可按上限记录，避免常驻刷新定时器。

## 09 环境与隐私

默认配置只在 Debug 中启用。未注册任何规则时，所有普通请求按宿主原逻辑执行。配置在第一次创建拦截器或挂载 UI 前同步完成，接入者可以完全省略此步骤。

```dart
NetCorgi.configure(
  const NetCorgiConfig(
    maxRecords: 200,
    maxBodySize: 256 * 1024,
    showFloatingButton: true,
    enableMock: true,
    enableRewrite: true,
    slowRequestThreshold: Duration(seconds: 3),
  ),
);
```

常用选项可直接传入。高级选项按 `CaptureConfig`、`StorageConfig`、`PrivacyConfig`、`MockConfig`、`OverlayConfig`、`ThemeConfig` 分组。同一选项重复指定时拒绝配置。

### 构建与开关

| 环境 | 默认行为 | 可配置边界 |
|---|---|---|
| Debug | 采集开启，挂载后显示入口。Mock 与 Rewrite 可用，初始没有规则 | 可分别关掉采集、浮层或某种规则能力 |
| 普通 Profile / Release | 拦截器立即放行，直接返回宿主组件，注册规则无效 | 运行时按钮、配置和历史规则不得越过构建开关 |
| 专用内测构建 | 默认仍关闭 | 由宿主显式加入编译期开关。生产流水线检查并拒绝该开关 |
| 自动化测试 | 使用独立实例 | `strictMock: true` 仅允许本地结果。禁用时测试应提前失败 |

Flutter 的 [kDebugMode](https://api.flutter.dev/flutter/foundation/kDebugMode-constant.html) 决定默认入口。没有启用能力时跳过解析、计时、缓存和 UI 初始化。内测开关使用 `NET_CORGI_INTERNAL`，不从远程配置、链接或本地持久化自动打开。应通过构建验证行为，单独测量包体积。

### 数据在进入历史之前处理

1. **选择范围**　先执行宿主配置的客户端和域名过滤。忽略采集只跳过记录，不能绕过严格模式。需要用户授权的应用由宿主在授权后启用，撤回时停用并清空。
2. **生成展示副本**　默认隐藏 Authorization、Cookie、Set-Cookie、密码及令牌，覆盖请求头、查询参数、嵌套 JSON 和数组。头名称忽略大小写。路径、文本和自定义协议允许宿主指定白名单或完全关闭正文。
3. **限制传播**　记录、搜索、复制、编辑预填和未来导出只使用脱敏副本。凭据、文件内容和完整异常对象不进入历史。无法安全解析的内容仅展示类型和大小，不回退到原文。
4. **销毁**　停用时清除记录、规则、草稿与延迟任务，废弃旧订阅。重新启用后从空实例开始。默认不写磁盘、不上传、不申请系统权限。

## 10 示例验收

用商品列表贯穿演示和自动化测试。示例 Dio 将 `GET https://api.example.test/products` 交给内存适配器。下文的“真实”指调用这个适配器，全程离线。

### 建立基线

适配器每次调用将 `revision` 加一。第一次返回以下 JSON。示例页面显示商品名称、价格与版本号，空数组显示空状态。

```json
{
  "revision": 1,
  "data": {
    "items": [{"name": "蓝色杯子", "price": 39}]
  }
}
```

### 每一步都从业务页面刷新

| 操作 | 页面与检查器预期 | 累计传输次数 |
|---|---|---|
| 1. 无规则，首次加载 | 蓝色杯子，价格 39，版本 1。一条真实记录 | 1 |
| 2. 从响应将 `items` 改为空数组，存为一次性 Mock，刷新 | 页面显示空状态，来源 Mock。规则命中一次 | 1 |
| 3. 再次刷新 | 商品恢复，版本 2。一次性规则已耗尽 | 2 |
| 4. 从最新响应把 `price` 改为 19，保存为持续 Rewrite，刷新 | 页面显示价格 19、版本 3。原始快照仍为 39，交付快照为 19 | 3 |
| 5. 关闭规则，刷新 | 价格恢复 39、版本 4，仍有网络记录 | 4 |

### 证明严格测试不会意外联网

给独立实例启用 `strictMock`。测试适配器一旦收到调用，立即计数并令测试失败。先注册 `/products` 成功 Mock，再请求未注册的 `/missing`。前者返回预设数据，后者携带可断言的本地未匹配错误，传输次数均为 0。

```dart
final sandbox = NetCorgi.create(
  config: const NetCorgiConfig(strictMock: true),
);
```

将 `sandbox.interceptor()` 安装在测试客户端上，用 `sandbox.mock(...)` 注册规则，最后调用 `sandbox.dispose()`。用同一套规则分别从页面和代码执行，断言来源、命中次数和返回值。

## 11 回归矩阵

以下为首版回归要求，执行结果见[验收记录](NetCorgi-验收记录.md#测试和回归)。每个用例同时检查宿主可见结果和检查器状态。测试使用合成数据，日志和测试报告中只保留断言所需的摘要。

| 编号 | 场景与输入 | 通过条件 |
|---|---|---|
| C01 | 双客户端并发同一路径，乱序返回 | ID 不串联，来源和耗时正确。按客户端筛选时无交叉 |
| C02 | 20 个请求争用一次性 Mock | 恰好 1 次 Mock，普通模式其余 19 次放行。相同优先级的规则按顺序处理 |
| C03 | 修改两处，其中一处数组越界。再测试回调抛错 | 两种情况均完整返回原值，只记录改写失败原因。保留真实字段和对象内容 |
| C04 | 延迟 Mock 期间取消，随后计时器到期 | 只返回一次取消。无真实发送、重复结束或迟到记录 |
| D01 | 分别模拟 200、503、超时和连接失败 | 符合宿主的成功与错误分支。自定义接受 503 时进入成功分支，错误数据开关生效 |
| D02 | 与认证、重试、缓存及重复注册组合 | Mock 不进入真实传输。无重复计数，重试生成新尝试，提前终止时无永久挂起记录 |
| D03 | 文件上传、下载、SSE、大型 JSON | 不二次消费流，不改变文件字节。上限生效，界面可以滚动、关闭和继续发请求 |
| U01 | 普通应用、Router、自有 builder、手动入口 | 原路由栈和输入内容保留。软键盘、返回、拖动、明暗主题和中英文切换正常 |
| U02 | 编辑数组、键名含点、删除、设空值、非法 JSON | 树与文本一致，错误可定位。放弃草稿不生效，历史请求不重发 |
| P01 | 头、Query、嵌套数组和异常中插入唯一敏感标记 | 历史、搜索、复制和规则预填中找不到标记。正常业务返回值完整 |
| P02 | 清空、关闭面板、停用或销毁后才收到旧响应 | 清空后旧记录不回流。关闭面板保留采集与规则。实例停用后再开启不残留规则或草稿 |
| R01 | Debug、普通 Profile、普通 Release、显式内测 | 双端逐项验证开关。正式构建即使主动注册规则也不改响应，无浮层、记录或存储初始化 |

### 测量与交付证据

用相同设备、接口和数据分别测量未接入、已接入但关闭、仅采集和展开详情。比较请求耗时分位数、峰值内存、慢帧与包体积。报告写明系统、Flutter、Dio 版本、样本量和未通过项。预算根据首轮基线确定，不能由缓存大小推断。

## 12 实施与发布

按可独立验收的结果推进。优先完成一次从 Dio 请求到业务页面的演练，再增加适配器与持久化。

### 开发顺序

| 阶段 | 交付内容 | 退出条件 |
|---|---|---|
| M1 核心 | 数据契约、状态流转、规则选择、脱敏和内存预算 | 纯 Dart 可运行，使用可控时钟跑通 C01 至 C04 及隐私单测 |
| M2 Dio | 拦截器、成功及错误映射、严格模式和计数适配器 | D01 至 D03 的传输断言通过，示例的五次调用结果正确 |
| M3 界面 | 悬浮与嵌入入口、请求详情、编辑器和规则页 | 用 UI 完成第 10 节，U01、U02 通过，关闭入口后仍可编程控制 |
| M4 发布候选 | 双端示例、接入说明、公开 API 测试、发布预检 | P01、P02、R01 及性能对照完成，兼容范围与实际结果相符 |

### 每个包的检查

核心包运行 `dart analyze`、`dart test`。Flutter 与 Dio 包运行 `flutter analyze`、`flutter test`。在示例工程分别验证 Android 和 iOS，覆盖最低拟支持版本和当前稳定版本。将接入片段编入示例，防止公开 API 与文档分离。

发布前核实包名、许可、最低 SDK 与 Dio 约束。各包准备 README、CHANGELOG、LICENSE 和可运行用例。将开发时的路径依赖换为可解析的版本约束。按核心、界面、Dio 的依赖顺序，在各包目录执行 [dart pub publish --dry-run](https://dart.dev/tools/pub/publishing#test-publishing-your-package)，核对文件清单与依赖。首发上游包可解析后，重新检查下游包。预检不执行发布。

### 后续版本

- **后续候选**　HTTP 客户端包装、响应断点 `breakpoint()`、差异对比、场景切换与规则导入导出。断点要先通过取消、超时放行和应用切后台测试。
- **后续按需扩展**　独立持久化包、HAR 与 cURL 导出、请求重放、统计、WebSocket 和平台通知。原生 SDK 或 WebView 的流量需要独立接入。
- **v1.0 之前**　冻结公开 API 和规则格式，补迁移说明。用全新宿主从发布依赖跑通双端接入及正式构建关闭验证。
