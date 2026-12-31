# net_corgi

Flutter 应用内的网络检查器，提供控制器、悬浮入口、请求详情、响应编辑器和规则管理页。通过公共入口同时导出 `net_corgi_core`。已有 Dio 的应用可直接使用 `net_corgi_dio` 注册拦截器。

## 嵌入宿主页面

```dart
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi/net_corgi.dart';

/// 从绑定网络适配器的同一实例查看记录和规则。
Widget inspectorButton(NetCorgiController controller) {
  return Builder(
    builder: (context) => TextButton(
      onPressed: () => NetCorgiPage.open(context, controller: controller),
      child: const Text('查看请求'),
    ),
  );
}
```

手动入口需要 Navigator 下方的 `context`。宿主也可以在路由里返回 `NetCorgiPage(controller: controller)`，或在现有应用构建器外包裹 `NetCorgiOverlay(controller: controller, child: child)`。按钮可拖动吸边，长按隐藏。关闭面板仍会继续采集。

| 组件 | 用途 |
|---|---|
| `NetRequestList` | 按路径、域名、方法、客户端和状态筛选，长按请求行复制路径，支持暂停和清空 |
| `NetRequestDetail` | 在概览复制域名、路径、查询参数或完整 URL，查看请求与响应，切换原始快照和交付快照 |
| `NetJsonViewer` | 展开、搜索和复制传入的 JSON 值。只传入允许展示的脱敏数据 |
| `NetResponseEditor` | 从脱敏响应创建草稿，保存的 Mock 或 Rewrite 仅影响后续请求 |
| `NetMockRuleList` | 新增、复制、排序、启停或删除规则，核对命中次数，在 Debug 中导入导出 Mock |

例如，长按 `GET https://api.example.test:8443/products?page=2` 对应的请求行会复制 `/products`。点按进入概览后，域名旁的按钮只复制 `api.example.test`，「复制完整 URL」会保留协议、端口和脱敏后的查询参数。隐私策略隐藏路径时，只能复制域名。

## 实例与构建

适配器与界面需绑定同一份 `NetCorgiController`。默认实例通过 `NetCorgiController.shared` 获取。独立实例由创建方在不再使用时调用 `dispose()`。清空记录和暂停采集均保留规则，停用整个实例则清除数据。

默认在 Debug 开启，普通 Profile 和 Release 关闭。显式内测开关 `NET_CORGI_INTERNAL` 仅供隔离测试构建使用。编辑器拒绝把脱敏标记原样保存到规则。隐藏或截断的内容需另填合成数据。Rewrite 仍会发出真实请求。

## 示例与检查

[离线示例](example/main.dart)以合成事件驱动请求列表。在仓库根目录恢复依赖后，进入仓库的 `example/`，运行 `flutter run --no-pub -t ../packages/net_corgi/example/main.dart`。打开第一条请求，进入响应页编辑并保存，再回到列表点刷新。包内测试使用 `flutter test --no-pub`。

本包声明 Dart `^3.14.3`、Flutter `>=3.50.3`、`material_ui ^1.14.0` 和 `net_corgi_core ^0.2.0`。采用 [MIT 许可](LICENSE)。

## 规则持久化

使用 `await NetCorgiController.createPersistent(storage: storage)` 在绑定页面前加载规则。规则页显示保存状态、临时规则数量和读写错误。默认构造函数继续使用内存。关闭持久化实例时用 `await controller.close()`，撤回时使用 `clearStorage: true`。

## 批量导入与导出 Mock

### 手机操作

Android 和 iOS 上，完整面板和独立嵌入的 `NetMockRuleList` 共用「规则 → 更多」。仅 Debug、实例启用且允许 Mock 时显示交换菜单。暂停干预仍可编辑，导入不会恢复总开关或重发请求。

- **导入 Mock 文件** 使用系统文档选择器。**粘贴 Mock** 只在点按后读取剪贴板。文件最多 4 MiB，剪贴板最多 256 KiB，均按 UTF-8 计量。大文件在后台解析，再由当前实例检查隐私、冲突和容量。
- 预览中「勾选导入」决定是否写入。「导入后开启」只控制新增项。更新已有项会保留本机开关、位置和已用次数。范围变化、耗尽项重新生效和规则重叠需要分别确认。超限可减少勾选。返回会放弃未提交的预览。
- 提交后点「查看本次变更」可定位新增和更新项。请留意列表顶部的保存状态。保存失败时点「重试保存」即可，内存变更仍然有效。
- **导出 Mock** 可在副本中补齐目标、编辑手建项的外部键。检查排除原因、开关和正文，再点「预览导出 → 选择目录另存」或「复制」。目标目录内新建 `mock-<UUID>.netcorgi.json`，不覆盖同名文件。选址期间若规则首次命中影响开关，需要重新预览。剪贴板超限可直接改用文件。

默认 [MockTransfer](lib/src/exchange/transfer.dart) 只使用系统授予本次操作的文档或目录，无需申请广泛存储权限。宿主可通过 `MockConfig(transfer: ...)` 注入替代实现。保存时先取得目的地，在真正写入前调用一次 `produce()`。复核抛错时应释放选择并停止写入。未得到保存确认时返回 `MockSaveStatus.handedOff`。参见[双端商品演练](../../example/README.md#在手机上导入导出-mock)。

**动态隐私策略**　如果宿主原地更改敏感键集合或 `PrivacyConfig.allowPath` 依赖的状态，更改后立即调用 `owner.notifyPrivacyChanged()`。当前规则列表和打开的预览会重查，旧确认和预编码字节失效。权限放宽后需重新预览。自定义页面在展开原值或恢复前台时调用 `plan.checkVisibility()`，返回假时清除已展开的正文和搜索状态。已交给系统的文件和剪贴板副本无法撤回。

预览会显示文件展示名、来源和场景标签差异。竞争提示依据拟提交的整张表和所列请求示例，额外查询条件或不同客户端可能改变结果。保存期间若宿主打开弹窗，关闭后原页面只交付一次结果。保存失败只重试最新快照。

### 通过控制器调用

在 Debug 中，先用 `NetCorgi.create()` 或 `await NetCorgi.createPersistent(storage: storage)` 创建实例。Dio、页面和批量操作共用这个实例。下面的宿主示例只需导入 Dio 适配包，输入为[商品样本](../net_corgi_core/test/fixtures/exchange/products.netcorgi.json)的原始 UTF-8 字节。传入已由宿主确认的文件，首次请求前等待导入完成。

```dart
import 'package:net_corgi_dio/net_corgi_dio.dart';

/// 选择前记录实例代数，取消时保留原表。
Future<MockImportOutcome?> importProducts(
  NetCorgiClient inspector,
  Future<List<int>?> Function() readProducts,
) async {
  final owner = inspector.controller;
  if (!owner.canExchangeMocks) return null;
  final generation = owner.generation;
  final bytes = await readProducts();
  if (bytes == null) return null;
  final plan = owner.previewMockImport(bytes, expectedGeneration: generation);
  if (!plan.canApply) {
    plan.cancel();
    throw StateError('请复核容量、冲突与更新选择');
  }
  return owner.applyMockImport(plan);
}

/// 仅导出已确认的本地规则，得到可写入文件的字节。
List<int> exportProducts(NetCorgiClient inspector, Set<String> ids) {
  final owner = inspector.controller;
  final plan = owner.previewMockExport(name: '商品联调', ids: ids);
  if (!plan.canExport) throw StateError('请复核分享范围和外部键');
  return owner.exportMocks(plan);
}
```

交互式宿主应展示 `plan.items`、`plan.summary` 和 `plan.conflicts`。同键变更默认保留本机定义。对需更新的项调用 `plan.revise({key: const MockImportChoice(selected: true)})`，范围变化和重新启用耗尽项需分别确认。用户决定允许重叠时调用 `plan.confirmConflicts()`。这两种调用均返回新预览，只提交最新对象一次。预览和提交本身都不发请求。

### 导入结果与重试

`await owner.applyMockImport(plan)` 返回 `MockImportOutcome`。`committed` 表示本批已改变内存，`batchSaved` 表示包含本批的快照已写入。后续保存进度读取 `owner.storageStatus`。

| `status` | 宿主如何处理 |
|---|---|
| `notCommitted` | 规则未改变。根据 `reason` 区分 `no_changes`、`cancelled`、`inactive`、`stale_plan`、`import_blocked`、`invalid_document`。过期后重新预览，校验问题见 `issues` |
| `memory` | 本次会话生效，未配置存储 |
| `unavailable` | 读取旧库失败，已在内存生效。本次会话禁写并保留旧库 |
| `saving` | 本批已保存，仍有后续快照在写入 |
| `saved` | 本批已保存 |
| `failed` | 已在内存生效。重试时调用 `await owner.flushRules()` 刷新最新快照，避免重复导入或覆盖后续命中 |

文件校验失败时，`previewMockImport` 抛出 `MockExchangeException`，可展示 `issues` 中的字段位置和修正建议。实例关闭、重建或失去能力时丢弃迟到的选择结果。导出前检查 `plan.items` 中的排除项，交付时再次核对隐私、计数和容量。遇到 `StateError` 或 `MockPlanException` 时停止交付并复核计划。文件上限 4 MiB，调用 `exportMocks(plan, clipboard: true)` 时另限 256 KiB。控制器只返回字节。完整演练见[离线宿主测试](../../example/test/mock_exchange_test.dart)。
