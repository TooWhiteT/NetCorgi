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
