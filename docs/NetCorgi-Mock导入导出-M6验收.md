---
title: NetCorgi Mock 导入导出与 AI Skill M6 验收记录
type: verification
last_verified: 2026-12-30
---

# NetCorgi Mock 导入导出与 AI Skill M6 验收记录

[MOCK-601 至 MOCK-610](NetCorgi-Mock导入导出与AI-Skill任务拆分.md#m6-评审整改) 已完成。按[原 26 项](NetCorgi-Mock导入导出与AI-Skill实施方案.md#72-回归矩阵)和[新增 10 项](NetCorgi-Mock导入导出与AI-Skill实施方案.md#86-m6-回归矩阵)验收，共 36 项。用例编号对应使用场景，一项可能包含多条自动化测试和设备操作。

## 检查环境与结果

- **开发机**　macOS 15.8.5，Apple M2 Pro，Flutter 3.50.3，Dart 3.14.3，Python 3.15.3。按[仓库检查步骤](../README.md#本地开发)复查工作区、各包静态分析及离线测试。格式检查和 `git diff --check` 通过。
- **测试数量**　核心 128、界面 88、Dio 46、SQLite 8、示例 13，合计 283 项通过。另有 30 项 Python 用例，分别用同版 Dart 源码与独立可执行文件运行，每轮均通过。设备测试另计。
- **Skill 分发**　结构检查通过，两份 [v1 Schema](../packages/net_corgi_core/schema/netcorgi.mock.v1.schema.json) 逐字节一致。将 [Skill 目录](../skills/netcorgi-mock/)单独复制到工作区外，指定本地独立校验器，订单校验及预览均通过，识别 2 个操作、5 条规则、开启 3 条，未创建目标或基准。脚本报告保留 `device=not_imported`，实际导入由下方设备测试确认。
- **双端**　Android 11 API 30 ARM64 模拟器和 iPhone 17 iOS 26.0 模拟器，均为 Debug。每端通过[商品五步](../example/integration_test/products_test.dart)、[持久化](../example/integration_test/storage_test.dart)、[商品交换](../example/integration_test/mock_exchange_test.dart)和[订单](../example/integration_test/orders_test.dart)。两个设备串行构建，避免覆盖同一份 Flutter 测试入口。
- **范围**　仅使用合成数据，Apikit 使用离线分页与详情样本。未连接线上项目、测试实体手机、安装 Skill 或发布版本。M6 沿用原构建开关，U01 的非 Debug 部分引用 [M4 构建实测](NetCorgi-Mock导入导出-M4验收.md)，本轮未重新构建 Profile 和 Release。M4 的 iOS 非 Debug 仅检查无签名构建及产物。

在仓库根目录执行以下两轮 Skill 测试。`VALIDATOR` 用本轮编译的独立文件，生成时保持预览与确认使用同一工具。

```sh
python3 -B -m unittest discover -s tool/netcorgi_mock -v
VALIDATOR="$(mktemp -d)/netcorgi_validate"
dart compile exe packages/net_corgi_core/bin/netcorgi_validate.dart -o "$VALIDATOR"
NETCORGI_VALIDATOR="$VALIDATOR" python3 -B -m unittest discover -s tool/netcorgi_mock -v
cmp packages/net_corgi_core/schema/netcorgi.mock.v1.schema.json skills/netcorgi-mock/references/netcorgi.mock.v1.schema.json
```

## 三轮生成和双端订单

1. 按[离线助手说明](../skills/netcorgi-mock/references/workflow.md)使用[订单文档](../skills/netcorgi-mock/assets/orders.openapi.json)和[原计划](../skills/netcorgi-mock/assets/orders.plan.json)。预览时指定独立 `--base` 路径，再以同一次预览的 `--write --expect "$REVISION" --confirm "$CONFIRM"` 创建。将工作文件中 `shop.orders.detail.10002.success` 的 `name` 改为「手改 10002」，保留这份文件作为首版。基准不随手改推进。
2. 将计划替换成[改价版](../tool/netcorgi_mock/fixtures/orders.updated.plan.json)。取得预览后切换到 `stage.example.test:9443`，原确认返回 `confirmation_changed`。恢复原环境，重新预览、确认。`diff.update=[0,1]`，`diff.keep=[2]`。只改列表及 10001 详情，保留 10002 的手改名称。
3. 原样重跑，目标和基准均未写入，字节、顺序及修改时间保持不变。用最终编译的校验器在另一目录重做三轮，两份产物与第一轮演练对应文件逐字节一致。按[基准迁移与恢复](../skills/netcorgi-mock/references/workflow.md#基准迁移和异常恢复)处理旧版 `--base` 或 `baseline_pending`，不把工作文件直接复制成基准。

| 双端共用输入 | UTF-8 字节 | SHA-256 |
|---|---:|---|
| 手改首版 | 2,972 | `ae13db26191446641282d4bc8afcfda95b773aafdc1c16425aa0a2658b286e93` |
| 手改保留的改价版 | 2,972 | `d5ea25d17dd5e5c521fa6909704369207266361645994d38d81dc3203ab008af` |

按[订单集成测试](../example/README.md#验证-skill-订单文件)通过测试参数传入上表原始字节，使用公开控制器和真实 Dio 拦截器。文件摘要按 UTF-8 两空格缩进、保留中文及末尾换行的演练文件计算。两端[订单断言](../example/test/support/orders_flow.dart)结果相同。

| 检查 | Android | iOS |
|---|---|---|
| 初次导入和重导 | 新增 5、开启 3，重导 5 条未变 | 新增 5、开启 3，重导 5 条未变 |
| 改价预览和确认 | 默认跳过 2，确认后更新 2、未变 3 | 默认跳过 2，确认后更新 2、未变 3 |
| 列表与详情，单位分 | 10001 均为 19900 → 21900，10002 均为 6900 | 与 Android 相同 |
| 严格模式和备选场景 | 10003 本地未匹配，空列表、本地超时均命中 | 与 Android 相同 |
| 本机状态 | 手改名称、手建规则、原有 ID 和命中计数保留 | 与 Android 相同 |
| 请求和传输 | 9 次请求，0 次底层传输 | 9 次请求，0 次底层传输 |

## 商品文件与重启

两端分别按 [M4 步骤](NetCorgi-Mock导入导出-M4验收.md)操作系统选择器，先取消，再选择同一份 [1,714 字节商品文件](../packages/net_corgi_core/test/fixtures/exchange/products.netcorgi.json)。首次读取逐字节核对，后续预览取消和重导复用已核对的样本。另存使用系统授权目录，复制与回导使用系统剪贴板。默认自动化另用文件及剪贴板替身，`NET_CORGI_CHECK_IO=true` 额外在临时目录实际读写并经过系统剪贴板。

| 检查 | 两端实测 |
|---|---|
| [商品八步](../example/test/support/exchange_flow.dart) | 累计传输 `1 → 1 → 1 → 1 → 1 → 1 → 1 → 2`。确认后 3 条开启 1 条，绿色杯子版本 101，空一次耗尽，重导未复活，超时本地完成，暂停后返回蓝色杯子版本 2 |
| 另存与互导 | 两端文件均为 1,061 字节，逐字节相同，Dart 校验为 v1、3 条。分别把对端文件的原始字节通过 `NET_CORGI_PEER` 传入新实例，3 条顺序一致，开关为开、关、关，初始计数为零 |
| 同进程重开 | 独立 SQLite 命名空间 `m4_exchange` 写入后关闭再打开，版本 101，传输 0，空一次剩余 0，重导 3 条未变 |
| 结束进程后重启 | 系统文件演练中等待保存完成后结束应用并重新启动。Android 进程 2569 → 3374，iOS 进程 42837 → 43925。两端首请求均为版本 101，传输 0，空一次剩余 0，重导 3 条未变，随后清理测试库 |

## 大文件性能对照

从 `example/` 运行 `flutter test --no-pub -r expanded test/import_cost_test.dart`。使用[同一测量程序](../example/test/support/import_cost.dart)与同一开发机的 Flutter 测试模式，替换商品样本的第一条正文，其余两条不变。长文本为 3,700,000 个 ASCII 字符，多节点为 45,000 个对象，每项 `field` 含 60 个 ASCII 字符。文件分别为 3,701,012 和 3,286,011 字节。

同一份输入解码一次，每次从独立空表发起预览，取消勾选末项，再提交 2 条。每组预热 5 轮，采样 30 轮，按升序取第 15 和第 29 个值。勾选及内存提交各自只有一段连续同步执行。表内为 **P50 / P95，单位微秒**。SQLite 列包含存档容量预检，磁盘写入单列。

| 样本与存储 | 勾选，整改前 | 勾选，整改后 | 提交，整改前 | 提交，整改后 | 整改后初次预览 |
|---|---:|---:|---:|---:|---:|
| 长文本，内存 | 7,960 / 8,280 | 54 / 109 | 7,959 / 8,315 | 52 / 77 | 51 / 90 |
| 长文本，SQLite | 33,509 / 34,915 | 75 / 144 | 33,480 / 35,402 | 76 / 167 | 86 / 160 |
| 多节点，内存 | 42,058 / 43,020 | 28 / 68 | 43,148 / 44,128 | 28 / 62 | 27 / 92 |
| 多节点，SQLite | 103,688 / 105,496 | 37 / 67 | 104,922 / 107,396 | 37 / 53 | 39 / 77 |

- **同步耗时**　四组勾选和提交 P95 均低于 16,670 微秒。最高为 167 微秒。复用不可变定义的计量及正文检查结果，仍复核当前策略、计数、选择和存档元数据。每组末轮的定义长度与完整 UTF-8 编码相等。过滤、分隔符、版本、中文、转义和开关另见[计量对照](../packages/net_corgi_core/test/exchange/review_test.dart)。
- **准备及整组耗时**　两份输入解析分别从 63.320、144.081 ms 变为 59.349、136.766 ms。按表格顺序，整改后 35 轮各耗时 61、24、52、33 ms，含预热、空表预览及末轮全量校验。对应整改前为 854、3,560、4,499、10,979 ms，基线未加末轮全量复核。进程峰值 RSS 分别为整改前 278,036,480 和整改后 288,440,320 字节。整组耗时与进程峰值受预热和垃圾回收影响。
- **单次分段诊断**　长文本和多节点在敏感键变化后首次重查分别耗时 7,824、67,190 微秒，同策略再查为 42、22 微秒。显式开启三项的完整预览产生 3 对冲突，耗时 687、107 微秒。对应存档预检为 37、42 微秒，独立全量编码为 21,454、19,419 微秒。此组只用于定位成本。策略变化仍可能触发全量遍历，不能用常规勾选时间估计首次检查。

[设备测量](../example/integration_test/support/exchange_performance.dart)把勾选和提交安排在帧回调中，SQLite 组另写入、读取和清理专用库。下表取两端系统文件演练当次数据，每格按长文本、多节点排序。帧统计为采样窗口内的构建帧，超过 16.67 ms 计作慢帧。

| 设备指标 | Android 11 | iOS 26.0 |
|---|---|---|
| 解析耗时，ms | 52.283、133.446 | 55.152、126.424 |
| 纯内存勾选与提交 P95，微秒 | 335 / 134、532 / 238 | 762 / 401、653 / 231 |
| SQLite 勾选与提交 P95，微秒 | 514 / 220、757 / 238 | 1,056 / 441、1,055 / 537 |
| 内存组 35 轮总计，ms | 1,221、1,101 | 640、642 |
| SQLite 组 35 轮总计，ms | 1,265、1,423 | 759、911 |
| 实际写入 3,700,852 及 3,285,851 字节，ms | 100、107 | 66、119 |
| 四组慢帧及最长构建帧 | 0 / 141，4.693 ms | 0 / 141，2.825 ms |
| 进程峰值 RSS，字节 | 564,924,416 | 688,046,080 |

另用 4,192,667 字节单条规则各做 3 轮后台预览、取消、导入和导出。Android 预览 95–131 ms，导出 104–126 ms，iOS 预览 67–105 ms，导出 85–95 ms。两端慢帧均为 0 / 10，最长分别为 13.383 和 10.359 ms。这些数据只描述本轮模拟器，真机表现需单独测量。

## 原 26 项复验

以下对应实施方案第 7.2 节。输入与预期沿用原用例，表中记录本轮结果及可执行断言的位置。

| 编号 | 验收结果 | 验证入口 |
|---|---|---|
| J01 | 缺字段、未知版本、重键、非法组合或深度超限时定位到字段，整份拒绝。 | [协议](../packages/net_corgi_core/test/exchange/validation_test.dart) · [读取](../packages/net_corgi_core/test/exchange/reader_test.dart) |
| J02 | 端口、客户端、尾斜杠、编码斜杠和重复查询的预演与实际选择一致，预演零扣次。 | [目标](../packages/net_corgi_core/test/exchange/target_test.dart) · [预览](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) |
| J03 | 转义重键、非法编码、整数溢出和浮点次数被拒，正文整数与浮点往返后类型保留。 | [读取](../packages/net_corgi_core/test/exchange/reader_test.dart) · [往返](../packages/net_corgi_core/test/exchange/batch_products_test.dart) |
| J04 | 文件、剪贴板、节点和深度在上限通过，加一时按类别拒绝。中文按 UTF-8 字节计。 | [边界](../packages/net_corgi_core/test/exchange/reader_test.dart) · [传输](../packages/net_corgi/test/rule_list/mock_transfer_test.dart) |
| I01 | 首导通知一次。原样或仅改排版后重导，增量和通知均为零，计数保持。 | [导入](../packages/net_corgi_core/test/exchange/batch_products_test.dart) |
| I02 | 手建项保留。同范围不同键和 Rewrite 共存时，按实际优先级确认选择，另见 R04。 | [竞争](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) |
| I03 | 非法末项、超限和取消未改变原表。连点确认只提交一次。 | [提交](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) · [页面](../packages/net_corgi/test/rule_list/mock_import_test.dart) |
| I04 | 排序、删除、重建使原计划失效。更新期间在途请求仍使用原定义，后续命中新定义。 | [生命周期](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) · [在途](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| I05 | 20 个并发请求只命中 1 次 Mock，重导不恢复次数，普通模式传输 19 次，严格模式 0 次。 | [并发](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| I06 | 跨实例提交、开关往返、旧选择及重复提交均被拒绝。 | [控制器](../packages/net_corgi/test/mock_exchange_test.dart) |
| I07 | 上限 3 已用 2 后再命中，旧计划不能下调为 2。恢复耗尽项另需确认。 | [计次](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) |
| I08 | 更新项不与原版本竞争，分页交集和重新勾选都按新候选重算。 | [预览](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) · [批次](../packages/net_corgi_core/test/exchange/cli_test.dart) |
| E01 | 导出仅包含兼容且允许分享的规则，用过的有限次副本关闭，敏感内容未进入剪贴板。 | [副本](../packages/net_corgi_core/test/exchange/batch_export_test.dart) · [页面](../packages/net_corgi/test/rule_list/mock_export_test.dart) |
| E02 | 已用 2/3 次的规则在原表回导和重启后剩 1 次。新表默认关闭，手动开启后有 3 次。 | [跨实例](../example/test/mock_exchange_test.dart) |
| E03 | 选址中首次命中使旧副本失效，重做预览后副本关闭，原规则次数不回退。 | [选址](../packages/net_corgi/test/rule_list/mock_export_test.dart) |
| E04 | 敏感查询、拒绝路径及异常均隐藏，匹配条件未被删减，响应不套用请求专用键。 | [隐私](../packages/net_corgi_core/test/exchange/privacy_test.dart) · [交付](../packages/net_corgi_core/test/exchange/batch_export_test.dart) |
| S01 | 旧库升级后仍按外部键识别，耗尽项未复活。设备首请求按恢复结果执行。 | [宿主](../example/test/mock_exchange_test.dart) |
| S02 | 读库失败保留旧库。写入失败时仅重试最新快照，注册次数不增加。 | [保存](../packages/net_corgi/test/mock_exchange_test.dart) |
| S03 | 仅计次保留旧格式，分片写入中断整笔回滚，重试成功升级。 | [事务](../packages/net_corgi_storage/test/archive_upgrade_test.dart) |
| D01 | 200、503、自定义状态判断、异常正文、超时、断连及未匹配的宿主结果与记录逐项相符，严格模式传输 0 次。 | [Dio](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| D02 | 一次性 Rewrite 优先，随后由 Mock 胜出。普通和严格模式传输分别为 1、0 次。 | [优先级](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| U01 | 双端取消、剪贴板、页面退出及语言、大字体验证通过。正式构建入口、输入和资源检查沿用 M4，见上文范围。 | [界面](../packages/net_corgi/test/rule_list/) · [构建](NetCorgi-Mock导入导出-M4验收.md) |
| A01 | 四种来源分别得到 2 个操作和 5 条规则。同名分页按 ID 去重，缺环境、敏感必填及循环引用明确受阻。 | [来源](../tool/netcorgi_mock/test_sources.py) · [关联](../tool/netcorgi_mock/test_delivery.py) |
| A02 | 同文档零写入，单个详情字段变更只更新两条详情。人工顺序、未选模块和单方手改保留，双改冲突停止。 | [增量](../tool/netcorgi_mock/test_delivery.py) |
| A03 | 分支缺证、重复页、第二页失败或目标被他人编辑时拒绝替换，未推断删除。 | [分页](../tool/netcorgi_mock/test_sources.py) · [写入](../tool/netcorgi_mock/test_delivery.py) |
| A04 | 外部引用及嵌入操作指令未触发访问，工具缺失、版本错误和候选非法分类准确且不覆盖原件。 | [文档](../tool/netcorgi_mock/test_sources.py) · [失败恢复](../tool/netcorgi_mock/test_delivery.py) |

## R01 至 R10 复验

| 编号 | 复现与实测结果 | 验证入口 |
|---|---|---|
| R01 | 三轮生成保留 10002 改名，重跑目标及基准零写入。测试覆盖未选模块、手工删除、双方同改与冲突、错误归属和仅补登记基准。 | [三轮与恢复](../tool/netcorgi_mock/test_review.py) · [合并与删除](../tool/netcorgi_mock/test_delivery.py) |
| R02 | 展开前拒绝、展开后抛错、原地修改敏感键、选址期间拒绝均撤销旧操作。规则列表、恢复项、回执、正文及编辑弹窗撤下受限内容，计数不变，未交付旧字节。 | [核心](../packages/net_corgi_core/test/exchange/review_test.dart) · [页面](../packages/net_corgi/test/rule_list/mock_review_test.dart) · [日志](../packages/net_corgi/test/rule_list/mock_import_test.dart) |
| R03 | 新建与更新均需完整确认。目标路径、环境、来源、计划、基准、关联内容或顺序变化后旧确认失效。锁内依赖变化保留外部编辑并清理临时文件。成功交付与候选摘要一致。 | [确认](../tool/netcorgi_mock/test_review.py) · [写入窗口](../tool/netcorgi_mock/test_delivery.py) |
| R04 | 20、10、0 三项重叠，首次只提示一次性 Mock 本地完成。耗尽后 Rewrite 在普通模式传输 1 次，严格模式本地失败且传输 0 次。关闭 Rewrite 后选末项。暂停、分页、同级顺序与零扣次均通过。 | [决策](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) · [界面](../packages/net_corgi/test/rule_list/mock_review_test.dart) · [Dio](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| R05 | 四组同步耗时达到目标，计量与全量编码一致。旧选择、并发命中、超限、迟到解析和页面退出均未提交过时状态。 | [性能对照](#大文件性能对照) · [异步](../packages/net_corgi/test/rule_list/mock_background_test.dart) · [提交](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) · [存储](../packages/net_corgi_storage/test/archive_upgrade_test.dart) |
| R06 | `page=1` 通过，类型、范围、枚举、必填、重复及路径约束错误按原因拒绝。OpenAPI 3.1 金额缺币种失败，不支持的约束为 `incomplete`。仅验文件为 `not_checked`。 | [参数与依赖](../tool/netcorgi_mock/test_review.py) · [只读校验](../tool/netcorgi_mock/test_delivery.py) |
| R07 | 弹窗覆盖时成功与失败均不误关弹窗，返回后只反馈一次。失败重试只追加一次存储写入。关闭页面、换实例、同实例停用再启用均未收到旧回执。 | [遮挡与重建](../packages/net_corgi/test/rule_list/mock_review_test.dart) · [退出](../packages/net_corgi/test/rule_list/mock_import_test.dart) · [队列](../packages/net_corgi/test/mock_exchange_test.dart) |
| R08 | 改写方法、协议、主机大小写并省略 443，Skill 保留原件，核心重导 5 条未变。IPv6 方括号不影响比较，非默认端口、客户端、尾斜杠、编码斜杠及重复值顺序或数量变化可识别，非法转义被拒。 | [Skill](../tool/netcorgi_mock/test_review.py) · [地址](../packages/net_corgi_core/test/exchange/target_test.dart) · [回导](../packages/net_corgi_core/test/exchange/review_test.dart) |
| R09 | 预览展示文件名、缺省来源及 `success → fresh`，增加和移除标签后开关、已用次数不变。导出预览与重新解码的标签一致。 | [标签](../packages/net_corgi_core/test/exchange/review_test.dart) · [预览](../packages/net_corgi/test/rule_list/mock_review_test.dart) · [窄屏与大字体](../packages/net_corgi/test/rule_list/mock_export_test.dart) |
| R10 | 同一批手改首版及改价版分别在两端执行，订单各 9 次请求、0 次传输。商品另测系统文件、剪贴板、互导及进程重启。 | [订单](#三轮生成和双端订单) · [商品](#商品文件与重启) |

## 复测中处理的问题

- 策略收紧时，导出页下层已隐藏，独立弹窗仍保留从路径建议的键。增加弹窗监听、提交前复核和回归断言后，旧键与确认按钮均被撤下。
- 性能测量初次在帧回调内执行测试断言，和测试框架的异步保护冲突。现只在帧内计时，帧后断言。
- 双端同时构建时，示例目录下生成的测试入口会互相覆盖。改为串行运行，分别核对平台、测试名和日志标记。一次互导复测因专用 iOS 模拟器关机而未执行，重新启动后通过。最终复测再次核对两端订单、互导、系统临时文件、剪贴板和同进程重开。Android 离线示例已启动并完成热重载。
