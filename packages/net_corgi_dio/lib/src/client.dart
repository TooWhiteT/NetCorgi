import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:net_corgi/net_corgi.dart';

import 'interceptor.dart';

/// 默认检查器入口。每个 isolate 的所有静态操作委托给同一个控制器。
abstract final class NetCorgi {
  /// 仅在调用时查找默认控制器，避免静态方法持有已释放的实例。
  static const _shared = NetCorgiClient._();

  /// 默认实例与页面共用的控制器。
  static NetCorgiController get controller => _shared.controller;

  /// 作为 MaterialApp 的 builder，非调试构建直接保留宿主的原始组件。
  static Widget builder(BuildContext context, Widget? child) {
    final host = child ?? const SizedBox.shrink();
    if (!NetCorgiController.buildEnabled) return host;
    return NetCorgiOverlay(child: host);
  }

  /// 在按钮所在的导航栈打开默认检查器，不需要全局导航键。
  static Future<void> open(BuildContext context) => NetCorgiPage.open(context);

  /// 创建规则、计数和历史完全隔离的检查器。
  static NetCorgiClient create({
    NetCorgiConfig config = const NetCorgiConfig(),
  }) => NetCorgiClient._(NetCorgiController(config: config));

  /// 在安装拦截器前等待 [storage] 恢复。读取失败时使用内存并通过规则页提示。
  static Future<NetCorgiClient> createPersistent({
    required RuleStorage storage,
    NetCorgiConfig config = const NetCorgiConfig(),
  }) async => NetCorgiClient._(
    await NetCorgiController.createPersistent(storage: storage, config: config),
  );

  /// 在安装拦截器或挂载页面前配置默认实例。
  static final configure = _shared.configure;

  /// 为一个 Dio 客户端创建单独的拦截器，在首次请求前安装一次。
  static final interceptor = _shared.interceptor;

  /// 注册本地 HTTP 响应，参数见 [NetCorgiClient.mock]。
  static final mock = _shared.mock;

  /// 注册本地网络异常，参数见 [NetCorgiClient.mockError]。
  static final mockError = _shared.mockError;

  /// 注册真实响应改写，参数见 [NetCorgiClient.rewrite]。
  static final rewrite = _shared.rewrite;

  /// 读取默认实例的脱敏记录。
  static List<RequestRecord> get records => _shared.records;

  /// 读取默认实例当前的规则快照。
  static List<Rule> get rules => _shared.rules;

  /// 恢复干预总开关，不改变各类规则的配置。
  static final enableMock = _shared.enableMock;

  /// 暂停干预并保留全部规则。
  static final disableMock = _shared.disableMock;

  /// 清空规则并保留历史。
  static final clearRules = _shared.clearRules;

  /// 清空历史并保留规则。
  static final clearRecords = _shared.clearRecords;

  /// 启用或停用整个检查器，停用时清空数据。
  static final setEnabled = _shared.setEnabled;

  /// 释放当前默认实例，宿主自行移除已安装的拦截器。
  static final dispose = _shared.dispose;
}

/// 绑定一个检查器的 Dio 接入口。多个客户端可以共用此实例。
final class NetCorgiClient {
  /// 显式传入控制器时隔离各项状态，省略时使用默认实例。
  const NetCorgiClient._([this._controller]);

  /// 独立实例持有的控制器。
  final NetCorgiController? _controller;

  /// 将该控制器传给检查器页面以展示相同的规则和历史。
  NetCorgiController get controller => _controller ?? NetCorgiController.shared;

  /// 当前实例中的脱敏记录。
  List<RequestRecord> get records => controller.records;

  /// 当前实例中的规则快照。
  List<Rule> get rules => controller.rules;

  /// 为内存实例同步设置 [config]。持久化实例须在创建时提供配置。
  void configure(NetCorgiConfig config) => controller.configure(config);

  /// 固定安装时的控制器。[name] 只表示客户端来源，不隔离历史。
  Interceptor interceptor({String name = 'Dio'}) =>
      CorgiInterceptor(controller, name);

  /// 本地返回 [body]，交由 Dio 请求的状态码策略判定成功或失败。
  Rule? mock({
    String? client,
    String? scheme,
    String? host,
    int? port,
    String? method,
    String? path,
    Map<String, List<String>>? query,
    int? times,
    int priority = 0,
    String? name,
    Object? body,
    int statusCode = 200,
    String contentType = Headers.jsonContentType,
    Duration delay = Duration.zero,
  }) {
    if (!controller.active) return null;
    return controller.add(
      Rule.mock(
        client: client,
        scheme: scheme,
        host: host,
        port: port,
        method: method,
        path: path,
        query: query,
        times: times,
        priority: priority,
        name: name,
        body: body,
        statusCode: statusCode,
        contentType: contentType,
        delay: delay,
      ),
    );
  }

  /// 在本地模拟 [error]。HTTP 错误使用 [mock] 指定状态码。
  Rule? mockError({
    String? client,
    String? scheme,
    String? host,
    int? port,
    String? method,
    String? path,
    Map<String, List<String>>? query,
    int? times,
    int priority = 0,
    String? name,
    required NetError error,
    Duration delay = Duration.zero,
  }) {
    if (!controller.active) return null;
    return controller.add(
      Rule.mockError(
        client: client,
        scheme: scheme,
        host: host,
        port: port,
        method: method,
        path: path,
        query: query,
        times: times,
        priority: priority,
        name: name,
        error: error,
        delay: delay,
      ),
    );
  }

  /// 真实传输后改写正文。[fields]、[edits] 和 [onResponse] 三选一。
  Rule? rewrite({
    String? client,
    String? scheme,
    String? host,
    int? port,
    String? method,
    String? path,
    Map<String, List<String>>? query,
    int? times,
    int priority = 0,
    String? name,
    Map<String, Object?>? fields,
    List<JsonEdit>? edits,
    RewriteCallback? onResponse,
  }) {
    if (!controller.active) return null;
    return controller.add(
      Rule.rewrite(
        client: client,
        scheme: scheme,
        host: host,
        port: port,
        method: method,
        path: path,
        query: query,
        times: times,
        priority: priority,
        name: name,
        fields: fields,
        edits: edits,
        onResponse: onResponse,
      ),
    );
  }

  /// 恢复干预总开关。
  void enableMock() => controller.enableMock();

  /// 暂停干预并保留规则。
  void disableMock() => controller.disableMock();

  /// 清空规则并保留历史。
  void clearRules() => controller.clearRules();

  /// 清空历史并保留规则。
  void clearRecords() => controller.clearRecords();

  /// 通过 [value] 控制整个检查器，停用时清理内存，保留持久化规则。
  void setEnabled(bool value) => controller.setEnabled(value);

  /// 等待规则写入，未启用持久化或保存失败时返回假。
  Future<bool> flushRules() => controller.flushRules();

  /// 在关闭前等待持久化收尾，撤回同意时可用 [clearStorage] 删除存档。
  Future<bool> close({bool clearStorage = false}) =>
      controller.close(clearStorage: clearStorage);

  /// 释放本实例的资源，由宿主自行移除拦截器和关闭 Dio。
  void dispose() => controller.dispose();
}
