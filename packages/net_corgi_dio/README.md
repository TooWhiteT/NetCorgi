# net_corgi_dio

在已有 Dio 的 Flutter 应用中查看请求、模拟响应或改写 JSON。该公共入口同时导出 NetCorgi 的检查器、控制器和核心类型。

## 接入现有客户端

宿主沿用现有 Material 导入。第一次请求前为每个 Dio 安装一次拦截器，在应用构建器中按需启用悬浮入口。

```dart
import 'package:dio/dio.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

/// 在已有客户端工厂里调用一次。
void installInspector(Dio dio) {
  dio.interceptors.add(NetCorgi.interceptor(name: 'API'));
}
```

使用 `MaterialApp(builder: NetCorgi.builder, home: home)` 挂载入口，或从现有调试菜单调用 `NetCorgi.open(context)`。不挂载入口也可以采集与执行规则。

在请求地址确定后、响应转换成业务模型前安装检查器。可能直接返回缓存的拦截器应放在检查器前。认证、重试和后续处理器仍由宿主管理。不同客户端名称只区分来源，需要隔离时用 `NetCorgi.create()`，把返回实例的 `controller` 传给页面。

## 修改后续请求

```dart
/// 先在本地返回一次空列表，以后每次请求只替换价格。
void prepareProducts() {
  NetCorgi.mock(
    host: 'api.example.test',
    method: 'GET',
    path: '/products',
    times: 1,
    body: {'data': {'items': []}},
  );
  NetCorgi.rewrite(
    host: 'api.example.test',
    method: 'GET',
    path: '/products',
    fields: {'data.items[0].price': 19},
  );
}
```

Mock 和 `mockError` 直接在本地完成。模拟 HTTP 状态码仍由请求的 `validateStatus` 判断。模拟超时和连接失败使用 `NetError.timeout` 与 `NetError.connection`。

**Rewrite 仍会触发真实传输。** 需要阻止传输时，为测试客户端安装启用 `strictMock: true` 的独立实例，并使用遇到传输立即失败的测试适配器。严格模式仅约束经过该拦截器的请求。测试结束后由宿主移除拦截器、关闭 Dio 并释放检查器。

## 范围与验证

- 支持普通 JSON 与文本。上传、下载和 SSE 只记可获取的元数据，不复现原始字节、分块或自定义转换器行为。
- 历史默认仅保留脱敏副本。普通文本需通过 `PrivacyConfig.allowText` 显式许可。普通 Profile 与 Release 关闭检查器，生产构建不要传入内测开关。
- [严格模式示例](example/main.dart)独立统计传输次数。在仓库根目录恢复依赖后，进入仓库的 `example/`，执行 `flutter run --no-pub -t ../packages/net_corgi_dio/example/main.dart`。预期命中和拒绝各一次，传输为 0。
- 在本包运行 `flutter test --no-pub`。本包声明 Dart `^3.14.3`、Flutter `>=3.50.3`、Dio `^5.11.1`，依赖 `net_corgi` 与 `net_corgi_core` 的 `^0.2.0` 版本范围。采用 [MIT 许可](LICENSE)。

## 重启恢复

需要 SQLite 时另引入 `net_corgi_storage`，在 Debug 首次请求前调用 `await NetCorgi.createPersistent(storage: SqliteRuleStorage())`。使用返回实例的 `interceptor()` 和 `controller`。规则变更自动保存，`await client.flushRules()` 可确认写入，`await client.close()` 保留存档并关闭连接。
