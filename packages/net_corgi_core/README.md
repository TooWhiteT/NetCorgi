# net_corgi_core

NetCorgi 的纯 Dart 内核，适合编写离线测试和网络适配器。它负责规则执行、响应副本改写、敏感字段遮蔽和有界的内存历史。使用 Dio 的 Flutter 应用可以直接接入 `net_corgi_dio`。

## 离线模拟一次请求

```dart
import 'package:net_corgi_core/net_corgi_core.dart';

/// 按严格模式处理一次测试请求，不创建网络客户端。
Future<int?> mockStatus() async {
  final engine = NetCorgiEngine(strictMock: true);
  try {
    engine.book.add(Rule.mock(
      method: 'GET',
      path: '/products',
      times: 1,
      body: {'items': []},
    ));
    final attempt = engine.start(NetRequest(
      client: 'API',
      method: 'GET',
      uri: Uri.https('api.example.test', '/products'),
    ));
    final outcome = await attempt.resolveLocal();
    return attempt.finish(response: outcome.response, error: outcome.error)?.statusCode;
  } finally {
    engine.dispose();
  }
}
```

在仓库根目录恢复依赖后，进入本包运行 `dart run example/main.dart`。这个[完整示例](example/main.dart)还会验证一次性规则耗尽后，下一次传输的价格从 39 改为 19。运行 `dart test` 检查并发、取消、容量和脱敏。

## 离线校验 Mock 文件

在仓库根目录恢复依赖后，进入 `packages/net_corgi_core/` 执行以下命令。只需 Dart，无需启动 Flutter、设备或文档服务。

```sh
dart bin/netcorgi_validate.dart --version
dart bin/netcorgi_validate.dart test/fixtures/exchange/products.netcorgi.json
dart bin/netcorgi_validate.dart test/fixtures/exchange/invalid/invalid-query.json
```

[离线工具](bin/netcorgi_validate.dart)向标准输出写入一行 JSON。`version` 表示交换格式版本，独立于包版本。[商品文件](test/fixtures/exchange/products.netcorgi.json)包含正常、空一次、超时三条规则，仅正常项开启。校验成功返回以下结果。

```json
{"format":"netcorgi.mock","version":1,"valid":true,"ruleCount":3}
```

上面的第三条命令刻意传入空查询数组，退出码为 1。下标从 0 开始，指针仅包含协议字段，空字符串表示文件根。部分语法错误另有解码后的 UTF-16 偏移 `offset`。

```json
{"format":"netcorgi.mock","version":1,"valid":false,"issues":[{"code":"invalid_query","path":"/rules/0/match/query","ruleIndex":0,"message":"每个查询参数都要使用非空字符串数组"}]}
```

| 退出码 | 调用方处理 |
|---|---|
| 0 | 校验通过，或成功查询 `--help`、`--version`。自动化校验文件还应确认 `valid` 为 `true` 且格式、版本一致 |
| 1 | 返回 `valid: false` 和 `issues` 时表示文件无效，按字段位置修正后重试 |
| 2 | 文件无法读取，检查路径和权限 |
| 64 | 参数错误，使用 `--help` 查看用法 |

进程无法启动、输出不可解析或版本不符时，按校验工具不可用处理，保留原文件。CLI 使用默认 `PrivacyConfig`，宿主仍需复查本机策略、冲突和剩余容量。

### 一起校验多份文件

在核心包目录执行下列命令。也可只传一个文件，额外检查其中开启项是否重叠。

```sh
dart bin/netcorgi_validate.dart --batch test/fixtures/exchange/products.netcorgi.json \
  ../../skills/netcorgi-mock/assets/orders.netcorgi.json
```

`--batch` 按传入顺序读取文件，用独立空表按原开关执行[导入预览](#批量导入与导出)。关闭的备选项占用容量，不与开启项竞争。默认合计最多 100 条、4 MiB 定义。成功时返回各文件条数 `fileRuleCounts`、总条数 `ruleCount`、启用数 `enabledCount` 和定义字节 `definitionBytes`。文件大小和定义字节分别计算。

遇到第一个失败文件即停止，`fileIndex`、`ruleIndex` 从 0 开始。`duplicate_key` 提供首次出现的位置，`enabled_overlap` 给出竞争对的优先项和另一项，`batch_capacity` 提示整批预算。拆成多个文件仍需控制同一实例的总量。单文件不加 `--batch` 时保留原有输出。业务关系由[开发端助手](../../skills/netcorgi-mock/references/workflow.md)配合来源与计划另行核对。

### 格式与核心入口

- [v1 Schema](schema/netcorgi.mock.v1.schema.json) 是唯一维护的结构定义，供编辑器和生成工具复用。它约束字段白名单、必填项、类型、取值范围、两类动作和空正文条件。[最小文件](test/fixtures/exchange/minimal.netcorgi.json)和[反例](test/fixtures/exchange/invalid/)可用于联调。
- 通过 `package:net_corgi_core/net_corgi_core.dart` 使用 `MockExchange(privacy: ...)`。`decode(bytes)` 或 `decodeStream(chunks)` 接收原始 UTF-8，检查重复键、整数词法、数值范围、稳定键唯一性、实际 URI 与隐私。`jsonDecode` 会丢掉重复键，不能用预先解析的 Map 代替原始文件。
- 每份文件最多 4 MiB、100 条规则、100000 个值，根深度为 0，最深 64。通过后返回不可变的 `MockDocument` 和有序的 `MockRuleDraft`。任一错误抛出 `MockExchangeException`，语法错误立即停止，逐条校验最多报告 50 项。读取文件不会注册规则或写入存储。
- `draft.definition` 是未注册的 `Rule`，其开关与 `draft.enabled` 一致。文件省略开关时默认关闭，手工调用 `Rule.mock` 和 `Rule.mockError` 仍默认开启。省略客户端表示不限，省略端口按 HTTP 80、HTTPS 443 处理。
- `visibilityOf(rule)` 返回 `hidden` 时隐藏原值并排除整条规则，`needsScope` 表示须先在副本补齐范围并重新检查，`allowed` 表示通过隐私检查。分享前仍须人工核对自由文本中的敏感信息。
- `encode(document)` 保留来源和数组顺序，固定协议字段顺序，按键排列查询与正文对象，显式写入开关和有效端口。输出按字节限量并经相同策略重新校验。补齐缺省项后若超出容量，需减少文件内容后重试。

运行 `dart test test/exchange` 复查[交换测试](test/exchange/)。

## 批量导入与导出

M2 在纯 Dart 的 `RuleBook` 上提供预览、一次性内存提交和文件字节输出。使用同一个 `MockExchange` 解码和预览，让输入、本机旧值与输出遵守同一份隐私策略。下例在空表上演练[商品样本](test/fixtures/exchange/products.netcorgi.json)，不接触磁盘或真实请求。

```dart
import 'package:net_corgi_core/net_corgi_core.dart';

/// 在空表导入已确认的商品样本，返回可供另一张表导入的字节。
List<int> roundTripProducts(List<int> bytes) {
  const exchange = MockExchange();
  final book = RuleBook();
  final document = exchange.decode(bytes);
  final plan = book.previewMockImport(document, exchange: exchange);
  if (!plan.canApply) throw StateError('请先处理容量或冲突');
  book.applyMockImport(plan);

  final output = book.previewMockExport(name: '商品联调', exchange: exchange);
  if (!output.canExport) throw StateError('请复核导出选择');
  return book.exportMocks(output);
}
```

### 确认导入

1. 展示 `plan.items` 和 `plan.summary`。按 `Rule.externalKey` 区分新增、更新、未变化、跳过。手建和复制的规则没有外部键。相同手建定义默认跳过，同键变化默认保留本机。文件排序或开关差异通过 `orderDiffers` 和 `switchDiffers` 提示。
2. 按外部键传入选择，例如 `plan.revise({'demo.products.list.success': const MockImportChoice(selected: true)})`。后续使用返回的新计划。新增可指定 `enabled`，同键更新保留本机 ID、排序、开关和计数。范围变化、耗尽后恢复可用分别由 `confirmScope`、`confirmReactivation` 确认。低于已用次数的上限无法提交。
3. 检查 `conflicts`、`conflictCount` 与 `disabledByConflict`。新项与本机生效项重叠时默认关闭。若明确接受当前竞争关系，使用 `plan.confirmConflicts()` 返回的新计划。再次调整选择会撤销并存确认。`plan.preview(client, method, uri, strictMock: true)` 能演算严格模式，`resume: true` 可查看恢复总开关后的结果。运行中的引擎可直接调用 `engine.preview(request)`，预览不会计次。
4. 确认 `tooManyRules`、`tooManyBytes` 和 `storageAccepted`。可选的 `preflight` 回调只同步检查候选存档容量。用户确认后调用 `book.applyMockImport(plan)`，有变更时只通知一次。无变更不通知，取消用 `plan.cancel()`。

每张表只保留最近一次导入和最近一次导出的有效凭证。定义、排序、开关变动、相关有限次数变化或计划已消费时，旧计划会失效。收到 `MockPlanException` 的 `stale_plan` 时重新预览。无关命中会在提交时合并，已发出的请求继续使用原版本。

导入预览的 `name`、`source` 用于展示文件信息。`plan.checkVisibility()` 在展开定义或恢复页面时复查当前策略，拒绝或回调异常后应丢弃预览。纯 Dart 宿主原地更改隐私策略时调用 `book.invalidateMockPreviews()` 并清理已有展示。Flutter 宿主调用控制器的 `notifyPrivacyChanged()` 即可。普通规则列表可使用 `MockExchange.canDisplay(rule)` 判断可见性，分享时仍按导出计划过滤。

### 选择导出项

- `previewMockExport` 的 `ids` 使用本机 ID，省略时全选。输出按本机顺序排列。`options` 按 ID 传入 `MockExportOptions`，可修改手建规则的候选键或补齐缺少的范围。缺失端口必须明确填写。修改后重新预览。
- 只输出 `ready` 项。未补齐的 `needsScope`、敏感或不兼容的 `excluded` 项跳过。非法或重复键需先处理。用过的有限次规则导出时关闭，保留初始次数。回导原表保留本机开关和已用次数，导入新表从零开始。
- 移动端可以先执行 `await output.prepareLargeFile()`。定义预算达到 512 KiB 时，在后台 isolate 中编码并回验，计划最多保留一份有界结果。此时没有交付字节，取消时调用 `output.cancel()`。
- 在实际交付前调用 `book.exportMocks(output)`。预编码结果仍需通过隐私、选择和计数复核。传入 `clipboard: true` 会额外限制为 256 KiB，遇到 `clipboard_too_large` 可用同一计划改为文件输出。内核不读写系统剪贴板或目标文件。

纯 Dart 往返见[商品测试](test/exchange/batch_products_test.dart)。Flutter 宿主可通过[控制器](../net_corgi/README.md#批量导入与导出-mock)导入并保存，在重启后按同一外部键识别规则。

## 编写适配器

1. 每次尝试先调用 `engine.start(request)`。按优先级和同级顺序选择一条规则，在首次异步等待前扣减次数。重试必须重新调用。
2. `attempt.local` 为真时，只处理 `resolveLocal()` 的结果。严格模式下未命中、仅命中 Rewrite 或模拟关闭都会在本地失败。
3. 其他请求按宿主策略发出。调用 `finish` 时传入响应或错误类别，把返回的响应交付给宿主。Rewrite 在独立副本上执行，任一步失败都交付原值。取消时调用 `attempt.cancel()`。
4. 读取 `engine.store.records` 或订阅 `engine.store.changes` 获取脱敏历史。停止使用时取消订阅并调用 `engine.dispose()`。

## 数据边界

`PrivacyConfig` 可限定客户端、域名、敏感键名和路径。普通文本只在 `allowText` 许可时展示。无法安全解析的内容只留元数据。自定义协议需配置 `bodySchemes`。业务凭据不要写入规则、名称或错误原因。

默认最多 200 条记录、单份正文预览 256 KiB、历史快照总量 20 MiB。规则表默认限制为 100 条、合计 4 MiB。内容预算不代表进程内存峰值。独立使用纯 Dart 核心时由调用方控制启用时机。

## 版本与许可

Dart SDK 声明范围为 `^3.14.3`，无 Flutter 或 Dio 运行时依赖。采用 [MIT 许可](LICENSE)。

## 规则存档

通过 `RuleBook.archive(privacy: ...)` 获取不可变的可保存规则快照，用全新规则表的 `restore` 恢复。回调和包含敏感字段的规则留在内存。`PrivacyConfig.requestSensitiveKeys` 仅遮蔽请求字段和查询条件，不影响同名响应。自定义存储实现 `RuleStorage`，通过 `RuleArchive.toJson()` 和 `RuleArchive.fromJson()` 往返。

内部存档兼容格式 1 和 2，与交换文件 v1 独立。旧规则没有外部键。含导入身份的可保存快照采用格式 2，每条定义显式写入 `externalKey` 和 `scenario`，无值写 `null`。不支持的版本、缺失字段和重复的非空外部键会导致整份恢复失败。分开存储定义和元数据时，`format` 或 `revision` 任一变化都要在同一事务重写两部分。

存储可选实现 `RuleStoragePreflight`。其 `canStore(archive)` 同步检查过滤后的完整快照，不能写盘或修改规则。控制器在预览和提交前都会检查。仅实现 `RuleStorage` 的存储保持原有调用方式，容量以实际写入结果为准。 可用 `archive.definitionBytes` 获取定义数组的实际 UTF-8 编码长度，元数据需单独计量。
