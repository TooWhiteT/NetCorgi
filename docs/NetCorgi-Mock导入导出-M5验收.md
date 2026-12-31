---
title: NetCorgi Mock 导入导出与 AI Skill M5 验收记录
type: verification
last_verified: 2026-12-30
---

# NetCorgi Mock 导入导出与 AI Skill M5 验收记录

对应[开发任务 MOCK-501 至 MOCK-509](NetCorgi-Mock导入导出与AI-Skill任务拆分.md#m5-ai-skill)。本轮使用合成文档和本地离线适配器，未连接线上 Apikit 项目，未调用业务服务。开发端 Skill 随仓库交付，未安装、发布或外发。

## 交付物与复测

| 内容 | 入口与用途 |
|---|---|
| 交换格式 v1 | [核心 Schema](../packages/net_corgi_core/schema/netcorgi.mock.v1.schema.json) 与 [Skill 副本](../skills/netcorgi-mock/references/netcorgi.mock.v1.schema.json) 逐字节一致。改动时从核心同步，[自动测试](../packages/net_corgi_core/test/exchange/cli_test.dart)防止漂移 |
| 独立 Skill | 整个 [netcorgi-mock 目录](../skills/netcorgi-mock/)包含[入口](../skills/netcorgi-mock/SKILL.md)、[来源核对](../skills/netcorgi-mock/references/api-sources.md)、[命令与映射计划](../skills/netcorgi-mock/references/workflow.md)和离线脚本。单独使用时通过 `--validator` 指定受信任的同版 Dart 入口或独立可执行文件 |
| 输入 | [OpenAPI 3](../skills/netcorgi-mock/assets/orders.openapi.json)、[Swagger 2](../tool/netcorgi_mock/fixtures/orders.swagger.json)、[Markdown](../tool/netcorgi_mock/fixtures/orders.md)、[Apikit 合成分页和详情](../tool/netcorgi_mock/fixtures/orders.apikit.json) |
| 产物 | [订单计划](../skills/netcorgi-mock/assets/orders.plan.json)生成[原价文件](../skills/netcorgi-mock/assets/orders.netcorgi.json)，[改价计划](../tool/netcorgi_mock/fixtures/orders.updated.plan.json)生成[改价文件](../tool/netcorgi_mock/fixtures/orders.updated.netcorgi.json)。两者是同一模块不同版本，分别验证 |
| 校验 | [纯 Dart 命令](../packages/net_corgi_core/README.md#一起校验多份文件)校验每个文件并按空表预览整批。Python [助手](../skills/netcorgi-mock/scripts/netcorgi.py)另查选定操作的响应、业务 ID、列表总数与共同字段。输出分列 `file`、`contract`、`business`、`device` |

### 预览、校验和更新

> 以下保留 M5 当时的命令。M6 已改为独立的基准文件，新建和更新都要求同一次预览的 `--expect` 和 `--confirm`。当前命令及旧文件迁移见[离线助手说明](../skills/netcorgi-mock/references/workflow.md)。

在仓库根目录使用 Python 3.10+ 标准库和已完成依赖准备的 Dart 工作区。以下命令仅预览目标并只读校验已有样本。

```sh
S=skills/netcorgi-mock
python3 -B "$S/scripts/netcorgi.py" generate --target mocks/orders.netcorgi.json \
  --source "$S/assets/orders.openapi.json" --plan "$S/assets/orders.plan.json"
python3 -B "$S/scripts/netcorgi.py" validate "$S/assets/orders.netcorgi.json" \
  --source "$S/assets/orders.openapi.json" --plan "$S/assets/orders.plan.json"
```

1. 先核对范围、环境、客户端、合成 ID 与金额单位。Apikit 由 Skill 指导只读检索，脚本只读取整理后的分页和详情。明确的基线用 `null`，缺少分支证据或读不全即停。OpenAPI 和 Swagger 直接读取 JSON，Markdown 支持约定标题和 JSON 围栏。YAML 或自由文本先按原文转录并核对。引用仅限文档内，契约检查覆盖常用结构和约束，复杂分支或不支持的条件须单独确认。
2. 确认预览无误且需要创建文件时，重复首条命令并追加 `--write --expect absent`。保留此次生成的可信独立版本供下次比较。改价时换用改价计划，预览和写入均加 `--base 上次生成版.json`。写入另传 `--write --expect "$REVISION"`，其中 `REVISION` 取刚才预览的 `revision`。不能用含手工修改的当前文件冒充基准。
3. `diff` 以候选序号列出新增、更新、保留和冲突。缺基准且有差异、双改或校验失败时保留原件。写入前锁定同工具的目标，复查目标和 `--with` 文件，使用同目录临时文件提交。每次仅提交一个目标，多个文件不构成同一事务。独立编辑器不受该锁控制，保存时避免同时编辑。
4. 分模块用 `--with` 纳入其余待合并文件，或给 `validate` 一次传入多份文件。默认实例合计最多 100 条、4 MiB 定义。按需减少启用范围与数据量，关闭备选项仍占容量。缺少计划和来源时只验证文件。脚本本身不会发起设备操作。

### 手机与宿主

- **手机操作**　Debug 下进入「规则 → 更多 → 导入 Mock 文件」或「粘贴 Mock」，复核变更与冲突后提交。每份文件最多 4 MiB，剪贴板最多 256 KiB。详见[八步演练](../example/README.md#在手机上导入导出-mock)。导入不会主动刷新页面。
- **首次请求**　持久化宿主先等待 `NetCorgi.createPersistent` 恢复。使用同一实例的 [controller 预览并等待提交](../packages/net_corgi/README.md#批量导入与导出-mock)，给 Dio 安装同实例且名称匹配的拦截器，随后才发首个请求。订单演练使用 `API`、`https://api.example.test/api`、严格模式和独立计数适配器。普通模式未匹配时可能发出真实请求。
- **兼容与重试**　交换格式 v1 与 SQLite 存档版本分开演进。旧库存档只计次仍用格式 1，首次持久化带键定义后升为格式 2。回退旧客户端使用独立命名空间，避免清库或覆盖。读取失败保留原库并禁写，写入失败保留当前内存，调用 `await owner.flushRules()` 重试最新快照。参见[存档兼容与回退](../packages/net_corgi_storage/README.md#存档兼容与回退)和[导入结果与重试](../packages/net_corgi/README.md#导入结果与重试)。
- **隐私**　仅使用合成业务值，文档正文、真实身份和访问凭据不进入规则。导出前核对排除项、敏感条件和作用范围，无法安全展示的规则不导出。已使用的有限次规则导出副本默认关闭，本机计数不随文件迁移。默认过滤无法识别所有业务敏感值，分享前仍需复核。

## 执行结果

- Flutter 3.50.3、Dart 3.14.3 下，工作区枚举、格式、核心严格分析和 Flutter 分析通过。核心 124、界面 77、Dio 44、存储 8、示例 12，共 **265 项**。另在 Android 普通示例完成热重载。
- Skill 通过 `quick_validate.py` 结构检查，两份订单文件通过 Draft 2020-12 Schema 和核心批量校验。每份 5 条、启用 3 条、定义 819 字节。四种来源产生相同的五条规则。仓库外另用不同客户端、前缀、端口和订单 ID 演练，手工改名保留，第二单改价只改列表和该详情。
- 从根目录运行 `python3 -B -m unittest discover -s tool/netcorgi_mock -v`。同一套 **21 项** 测试分别使用默认 Dart 源码和本机编译的校验器通过。可用 `dart compile exe packages/net_corgi_core/bin/netcorgi_validate.dart -o <本地输出路径>` 生成工具，设置 `NETCORGI_VALIDATOR` 为该工具绝对路径供测试使用。

### 两端离线演练

Android 11 和 iOS 18.5 模拟器各通过 4 项 Debug 集成测试，合计 8 次。两端用相同的两份原始文件，经测试参数传入[订单流程](../example/test/support/orders_flow.dart)，由控制器导入。复测命令见[示例说明](../example/README.md#验证-skill-订单文件)。

| 本轮操作 | Android 与 iOS 的相同结果 |
|---|---|
| 首导，发起列表和两条详情 | 新增 5 条，无冲突，正常 3 条开启。10001 为 19900 分，10002 为 6900 分。列表和详情一致 |
| 请求 10003，依次切换列表备选 | 未匹配在本地失败，空态返回 0 条，超时返回接收超时。核对检查器命中来源 |
| 添加手工规则，重导原文件 | 5 条未变，无提交，顺序与已用次数保留 |
| 导入改价文件并主动确认两项 | 默认跳过两个变化项，确认后仅改列表和 10001 详情为 21900 分。10002、手工规则与既有计数保留。合计 9 次请求，底层传输 **0 次** |
| 商品五步、持久化、商品交换 | 各自通过。八步交换累计传输 `1 → 1 → 1 → 1 → 1 → 1 → 2`，导出 1061 字节。同进程重新打开 SQLite 后版本 101，传输 0 次，耗尽项剩 0 次，重导 3 条未变 |

### 构建和性能范围

本轮商品交换复跑使用文件、剪贴板替身，订单用测试控制器。系统文件选择、系统剪贴板、对端互导、进程重启、构建和性能沿用 [M4 实测](NetCorgi-Mock导入导出-M4验收.md)。未做真机验证。

- Android 的 Profile、Release 和显式内测构建通过运行探针，iOS 对应三种仅检查无签名构建和产物。六份产物均无示例 Mock 文件。订单样本没有加入应用资源。
- M4 使用 4,192,667 字节样本，每端三轮。Android 预览 70–78 ms、导出 95–113 ms、进程峰值 513.9 MiB，iOS 分别为 59–73 ms、102–105 ms、495.7 MiB。两端慢构建帧均为 0/10，最长分别为 9.99 ms 和 10.20 ms。采样仅用于模拟器回归。

## 26 个回归用例

对应[实施方案 7.2](NetCorgi-Mock导入导出与AI-Skill实施方案.md#72-回归矩阵)。各项在上文列明的环境和范围内通过。用例编号与测试函数并非一一对应。

| 编号 | 核对结果 | 验证入口 |
|---|---|---|
| J01 | 缺字段、未知版本、重复键、非法组合或过深输入按位置整份拒绝 | [协议](../packages/net_corgi_core/test/exchange/validation_test.dart) · [读取](../packages/net_corgi_core/test/exchange/reader_test.dart) |
| J02 | 尾斜杠、转义路径、端口、重复 Query 和客户端按实际匹配处理，预览不扣次 | [目标](../packages/net_corgi_core/test/exchange/target_test.dart) · [预览](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) |
| J03 | 转义后重键、非法编码、数值越界与浮点次数被拒，正文整数与浮点可区分 | [读取](../packages/net_corgi_core/test/exchange/reader_test.dart) · [往返](../packages/net_corgi_core/test/exchange/batch_products_test.dart) |
| J04 | 文件、节点、深度和剪贴板验证临界值与加一，多字节输入按 UTF-8 计量 | [边界](../packages/net_corgi_core/test/exchange/reader_test.dart) · [传输](../packages/net_corgi/test/rule_list/mock_transfer_test.dart) |
| I01 | 首导一次通知，重导或排版变化无增量、无通知、不恢复次数 | [导入](../packages/net_corgi_core/test/exchange/batch_products_test.dart) |
| I02 | 手工规则保留，竞争与 Rewrite 风险按实际优先级展示 | [竞争](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) |
| I03 | 末项无效、容量不足、取消和重复点击均无部分提交 | [提交](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) · [页面](../packages/net_corgi/test/rule_list/mock_import_test.dart) |
| I04 | 排序或删除使旧计划失效，在途请求用旧版本，后续请求用新版本 | [生命周期](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) · [在途](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| I05 | 并发 20 次只命中一次，重导不退次。普通模式传输 19 次，严格模式 0 次 | [并发](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| I06 | 跨实例、开关往返、过期选择和重复提交被拒 | [控制器](../packages/net_corgi/test/mock_exchange_test.dart) |
| I07 | 提交前又命中时按最新次数拒绝下调上限，恢复耗尽项需单独确认 | [计次](../packages/net_corgi_core/test/exchange/batch_commit_test.dart) |
| I08 | 更新不与旧版竞争，分页交集与勾选变更均重新计算 | [预览](../packages/net_corgi_core/test/exchange/batch_decision_test.dart) · [批次](../packages/net_corgi_core/test/exchange/cli_test.dart) |
| E01 | 只交付可表达的安全副本，已使用的有限次项默认关闭，隐私内容不进剪贴板 | [副本](../packages/net_corgi_core/test/exchange/batch_export_test.dart) · [页面](../packages/net_corgi/test/rule_list/mock_export_test.dart) |
| E02 | 已用 2/3 次时回导或重启剩 1 次，新表关闭，手动开启可用 3 次 | [跨实例](../example/test/mock_exchange_test.dart) |
| E03 | 选址中首次命中后旧字节失效，重新预览副本关闭，本机已用次数保留 | [选址](../packages/net_corgi/test/rule_list/mock_export_test.dart) |
| E04 | 敏感 Query、禁止展示的路径和回调异常安全处理，请求专用策略与响应分离 | [隐私](../packages/net_corgi_core/test/exchange/privacy_test.dart) · [交付](../packages/net_corgi_core/test/exchange/batch_export_test.dart) |
| S01 | 旧库升级和重启后识别外部键，耗尽状态保留，首请求按恢复结果处理 | [宿主](../example/test/mock_exchange_test.dart) |
| S02 | 读取失败保留旧库，写入中断后刷新最新快照，不重复注册 | [保存](../packages/net_corgi/test/mock_exchange_test.dart) |
| S03 | 仅计次保持旧格式，第二分片写入失败回滚，重试完整升级 | [事务](../packages/net_corgi_storage/test/archive_upgrade_test.dart) |
| D01 | 200、503、自定义状态判断、错误正文、超时、断连和未匹配的宿主与记录一致，严格模式零传输 | [Dio](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| D02 | 一次性 Rewrite 优先，第二次命中 Mock。普通模式传输 1 次，严格模式 0 次 | [优先级](../packages/net_corgi_dio/test/mock_exchange_test.dart) |
| U01 | 取消、超限、退出、语言与大字体回归通过。非 Debug 构建检查范围见上文 | [界面](../packages/net_corgi/test/rule_list/) · [构建](NetCorgi-Mock导入导出-M4验收.md) |
| A01 | 同名和分页按 ID 去重，四种来源各得到 2 个操作、5 条规则。缺失示例可用结构补足，缺环境、敏感必填或必填循环报告原因 | [来源](../tool/netcorgi_mock/test_sources.py) · [关联](../tool/netcorgi_mock/test_delivery.py) |
| A02 | 同文档重跑字节和修改时间不变，新增详情字段只改两条详情。单方手改、顺序及无关模块保留，双改保留原件并报告冲突 | [增量](../tool/netcorgi_mock/test_delivery.py) |
| A03 | 分支证据缺失、重复页、第二页失败、目标已变化均阻止替换，不推断删除 | [分页](../tool/netcorgi_mock/test_sources.py) · [写入](../tool/netcorgi_mock/test_delivery.py) |
| A04 | 外部引用和指令不触发访问。工具缺失、版本错误和候选非法可区分，原文件不变 | [文档](../tool/netcorgi_mock/test_sources.py) · [失败恢复](../tool/netcorgi_mock/test_delivery.py) |
