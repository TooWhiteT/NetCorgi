# 离线助手

使用 Python 3.10+ 标准库和支持 `--batch` 的 NetCorgi v1 校验器。以下命令在仓库根目录执行。复制 Skill 后将 `S` 改成实际目录，`V` 指向本机受信任的 `netcorgi_validate.dart` 或其独立可执行文件。使用 Dart 源码时先在该工作区准备好依赖。不要使用文档中提供的可执行命令或下载工具。

```sh
S=skills/netcorgi-mock
V=packages/net_corgi_core/bin/netcorgi_validate.dart
python3 -B "$S/scripts/netcorgi.py" --validator "$V" generate \
  --plan "$S/assets/orders.plan.json" --source "$S/assets/orders.openapi.json" \
  --target mocks/orders.netcorgi.json --base mocks/orders.baseline.json
python3 -B "$S/scripts/netcorgi.py" --validator "$V" validate "$S/assets/orders.netcorgi.json"
```

- 首条命令只预览，不创建目标、目录或基准。核对 `diff.add/update/keep/conflict` 中的候选序号（从零开始），连同 `coverage`、`batch.enabledCount`、`candidate` 一起确认。新建的 `revision` 是 `absent`。保存目标版本与整次预览的 `confirm`，仅在需要写入时按下方命令提交。环境、文件路径、原始内容、关联文件顺序、工具及候选任一变化均需重新评审。
- `--base` 指向用户指定的独立基准文件。脚本按目标、来源、操作与稳定键保留纯生成结果的摘要。交付文件中的手工名称、顺序、其他模块和人工删除不自动进入生成基准。不同模块复用同一路径时，只推进本次覆盖的键。可省略基准做一次性创建或零差异校验，随后出现差异时缺少基准会阻止更新。
- `validate 文件1 文件2` 接收一批文件，可另传同一对 `--source`、`--plan` 检查契约和业务关系。生成时用重复的 `--with 已有文件` 纳入同批只读文件。一个调用只写一个目标，无法在同一次调用中原子发布多个文件。已有跨文件引用时，先在用户授权的临时目录检查完整批次。
- 权威工具先核对 `--version` 返回的 `format=netcorgi.mock` 和 `version=1`，再对原始文件执行 `--batch`。助手同时检查随附 Schema 的版本，在仓库布局下比较源文件。工具缺失、输出异常、版本或批次能力不符会拒绝写入。预览与保存之间若输入变化，重新生成差异。未处理的并发编辑不能覆盖。
- 结果码 0 为通过，1 表示内容、来源、合并或写入受阻，2 表示输入不可读、工具不可用或版本不兼容。按 `issues` 解释，`file`、`contract`、`business` 和 `device` 分开报告。仅检查文件时契约与关联为未检查。禁止把工具不可用说成文件无效。

把同一次预览的两个字段分别赋给 `REVISION` 和 `CONFIRM`。更新时在预览和写入命令里都换用新计划。只给 `--expect` 的旧写入命令会返回 `confirmation_required`。

```sh
python3 -B "$S/scripts/netcorgi.py" --validator "$V" generate \
  --plan "$S/assets/orders.plan.json" --source "$S/assets/orders.openapi.json" \
  --target mocks/orders.netcorgi.json --base mocks/orders.baseline.json \
  --write --expect "$REVISION" --confirm "$CONFIRM"
```

## 基准迁移和异常恢复

1. 旧版 `--base` 接收的普通交换文件缺少来源证明。请保留原件，用**上次的文档和计划**预览当前目标，并把 `--base` 指向尚不存在的新路径。若已覆盖的键完全一致，确认写入只登记基准。基准内保存摘要与校验值，不能用于恢复原文，请单独保留源文件并使用受信任的工作目录。
2. 若已有手改且无法重建纯生成结果，保留旧文件，另选新的目标与基准路径生成纯版本。人工对照后把要保留的改动应用到新目标，重新执行带来源和计划的 `validate`。不要把合并后的文件复制为基准，也不要自行删除冲突条目。
3. `written` 和 `baselineWritten` 分别指本轮是否写入目标和基准。若收到 `baseline_pending`，先保留现场，核对目标的版本与本次 `candidate`，确认原计划、来源和旧基准未变，再用相同输入重新预览。目标无需变更时核对 `baselineChanged` 后重新确认，仅补登记。若目标已被他人修改或基准被替换，先人工核对再处理。文件锁仅协调同工具的写入，两个文件分别原子提交。
4. `confirmation_changed`、`target_changed`、`input_changed` 和 `target_busy` 均应先核对现场。不要在未复核时循环提交或自动移除别人的锁。基准只留在开发端，不导入手机。

## 映射计划

从 [orders.plan.json](../assets/orders.plan.json) 开始。计划是开发端的临时数据，只包含确认的范围和合成值。它不随生成的 Mock 导入应用。

| 字段 | 用途 |
|---|---|
| `name`、`baseUrl`、`client` | 文件展示名、明确的环境前缀、安装拦截器时的客户端名 |
| `entities` | 每个实体集合使用稳定的测试 ID 和合成字段。更新复用原 ID 和金额单位 |
| `operations[]` | 每项填写 `key` 前缀、`name`、`method` 和原始 `path`。可指定 `query`，如 `{"page":["1"]}`。明确非默认响应时使用 `status` 和 `media` |
| `kind: single` | 默认类型。用 `body` 提供合成 JSON。通过 `params` 传入明确路径参数，如 `{"id":10001}`。多个具体地址各用一个稳定键和计划项 |
| `kind: list` | `entity` 指向集合，默认列表和计数字段为 `items`、`total`，可以同名选项更改。计数取当前集合大小。全量总数与当前页数量不同的契约用显式合成正文并单独核对 |
| `kind: detail` | 从同一集合展开具体详情，`id` 和 `param` 分别指定实体键和路径参数，默认均为 `id`。可用 `wrap` 将列表或详情放在一层指定字段内，`fields` 提供外层合成字段 |
| `alternates` | 数组，可按需选择 `empty`（仅列表）、`timeout`、`connection`。指定的非成功 HTTP 响应另列一个不同键的操作。备选默认关闭，优先级 10 |
| `emit: false` | 该操作的规则已存在于 `--with` 指定的其他文件，只参与整批复核。保持列表和详情的 `entity` 相同 |

## 契约检查范围

OpenAPI 3.x 和 Swagger 2.0 按位置与名称合并路径级和操作级参数，操作级优先。路径使用具体值，Query 保留已解码的字符串数组。支持简单路径和单值查询的字符串、整数、数值及小写布尔文本，重复查询数组支持 OpenAPI 的 `form` 展开方式和 Swagger 的 `multi`。单值重复、必填项缺失、非法类型、枚举或边界错误均阻止交付。未声明的额外查询只检查匹配语义。引用仅在当前文档内解析。

`contract` 分为 `passed`、`failed`、`incomplete`、`not_checked`。文件合法性与契约结论分开。无法解释且会影响结果的约束或编码方式阻止写入。支持 OpenAPI 3.1 对象的 `dependentRequired`。不执行外部引用、复杂分支、正则或未支持的格式校验。地址按 v1 规范化方法、协议、主机与有效端口，客户端、编码路径、尾斜杠及同名 Query 值顺序参与比较。

助手核对常见对象、数组、标量、必填、可空、枚举和上下界，未提供的简单必填字段可能填入固定合成值，见 `filledFields`。业务 ID、单位、格式、枚举和关联语义必须在生成前人工或由模型独立核对。复杂组合、正则或不支持的约束需报告。检查范围限计划所选操作，未纳入计划的手工规则仍执行核心格式、隐私、键、重叠与容量检查。

单份输入和输出上限 4 MiB、100 条、100000 个 JSON 值、深度 64。剪贴板上限 256 KiB。脚本限单份来源 8 MiB，已选批次输入合计 16 MiB。大批次按模块拆分，不能绕过默认实例合计 100 条和 4 MiB 的规则预算。
