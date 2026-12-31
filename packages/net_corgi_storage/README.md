# net_corgi_storage

NetCorgi v0.2.0 的可选 SQLite 存储，适用于 Android 和 iOS。依赖 `net_corgi_core` 与 `sqflite`，仅在 Flutter Debug 中读写。默认的 `NetCorgi.create()` 仍使用内存。

## 在第一次请求前接入

在 Flutter 绑定就绪且满足宿主的同意要求后初始化。使用 Git 依赖时，让 `net_corgi_dio`、`net_corgi_storage` 以及宿主覆盖的 `net_corgi`、`net_corgi_core` 指向同一提交的对应包目录。

```dart
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';

/// 在首次业务请求前调用。将返回实例的控制器交给 NetCorgiOverlay。
Future<NetCorgiClient?> install(Dio dio) async {
  if (!kDebugMode) return null;
  final inspector = await NetCorgi.createPersistent(
    storage: SqliteRuleStorage(namespace: 'development'),
  );
  dio.interceptors.add(inspector.interceptor(name: 'API'));
  return inspector;
}
```

一个命名空间同时只交给一个活跃实例。使用固定的环境名，允许 1 至 64 个小写英文字母、数字、下划线或连字符。不要使用账号或凭据命名。多个 Dio 可以共用同一实例，每个客户端单独安装拦截器。

## 重启后保留什么

- 自动保存规则的匹配条件、Mock 响应、模拟异常、字段或操作列表改写，以及启停、顺序、版本、优先级、总开关和已用次数。已耗尽的规则不会复活。需要反复命中时选择持续生效。
- 历史、请求上下文、编辑草稿和 Dart 回调不入库。含已知敏感键、宿主额外敏感键或遮蔽标记的规则整条留在内存。规则页显示状态。数据库为应用私有的普通 SQLite 文件，未加密。键名筛选无法识别任意文本、地址或自定义编码里的秘密，请仅保存合成测试数据。
- 默认规则预算为 100 条、合计 4 MiB。SQLite 存档另限 1000 条、定义编码后 8 MiB、元数据 256 KiB。`RuleStoragePreflight.canStore` 在批量导入前检查筛选后的完整快照，无需打开数据库。分片和计数在同一事务提交，仅命中时更新计数。并发编辑会合并尚未开始的写入。有限次请求在交付或发送前等待本次提交。
- `await inspector.flushRules()` 可确认提交。写入失败时维持本轮内存行为，仍可能恢复上一次成功提交的内容。下次变更或主动刷新会重试。读取失败时保留旧库，本轮不覆盖它。强制结束进程可能丢失尚未提交的更改。
- 关闭面板或清空历史不会删除规则。`clearRules()` 后等待 `flushRules()` 可清空规则。普通退出用 `await inspector.close()`，撤回同意时改用 `await inspector.close(clearStorage: true)` 并检查返回值。重新配置持久化实例时先关闭，再创建新实例。

## 存档兼容与回退

旧库存档可直接恢复。只更新命中数或总开关时保持格式 1。首次保存带外部键或场景的规则时，SQLite 在同一事务内重写全部定义分片和格式 2 元数据，表结构版本仍为 1。中途失败会回滚，重试仍写全量。成功后保留格式 2，重启再导入能识别原规则，保留本机开关和已用次数。

**仅支持格式 1 的旧客户端无法读取格式 2。** 测试旧版时使用独立的 `namespace`。未知版本、重复外部键或数据损坏时，控制器保留原库并在本次会话禁写。请勿通过清库自动降级。参见[升级与回滚测试](test/archive_upgrade_test.dart)及[控制器保存结果](../net_corgi/README.md#导入结果与重试)。

## 验证

在工作区根目录执行 `flutter pub get`。进入本包运行 `flutter test --no-pub`，测试通过 FFI 打开临时 SQLite 文件。进入 `example/` 在模拟器执行 `flutter test --no-pub integration_test/storage_test.dart`，直接验证原生插件、首个请求和清理行为。

本包采用 [MIT 许可](LICENSE)。
