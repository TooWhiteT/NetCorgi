import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import 'config.dart';

export 'config.dart';

/// 在当前 isolate 内管理一组客户端的生命周期，并按帧合并面板通知。
final class NetCorgiController extends ChangeNotifier {
  /// 创建完全隔离的实例。正式构建不创建核心对象或订阅。
  NetCorgiController({NetCorgiConfig config = const NetCorgiConfig()})
    : _config = config {
    _validate(config);
    if (buildEnabled && config.enabled) _start();
  }

  /// 内测能力必须由宿主编译时显式开启。
  static const buildEnabled =
      kDebugMode || bool.fromEnvironment('NET_CORGI_INTERNAL');

  /// 默认实例按需创建，释放后不复用历史状态。
  static NetCorgiController? _shared;

  /// 同一个 isolate 内共享的检查器。
  static NetCorgiController get shared => _shared ??= NetCorgiController();

  /// 最近一次成功的同步配置。
  NetCorgiConfig _config;

  /// 当前配置。
  NetCorgiConfig get config => _config;

  /// 生命周期内持有的引擎，停用时释放。
  NetCorgiEngine? _engine;

  /// 供网络适配器在每次请求入口获取。
  NetCorgiEngine? get engine => _engine;

  /// 当前可否采集、展示或注册规则。
  bool get active => _engine != null;

  /// 停用或重建后使旧编辑器和内部路由失效。
  int _generation = 0;

  /// 界面所绑定的实例代数。
  int get generation => _generation;

  /// 已释放的实例不能重新激活。
  bool _disposed = false;

  /// 历史存储的唯一订阅。
  StreamSubscription<void>? _subscription;

  /// 同一帧最多安排一次通知。
  int? _frame;

  /// 最新请求排在最前。
  List<RequestRecord> get records => _engine?.store.records ?? const [];

  /// 规则按面板顺序排列。
  List<Rule> get rules => _engine?.book.rules ?? const [];

  /// 仅暂停记录，无需停止规则执行。
  bool get paused => _engine?.store.paused ?? true;

  /// 控制后续尝试是否进入记录。
  set paused(bool value) => _engine?.store.paused = value;

  /// 当前干预总开关。
  bool get mockEnabled => _engine?.book.enabled ?? false;

  /// 是否可在当前环境中执行该规则，严格模式禁止依赖传输的改写。
  bool isRuleActive(Rule rule) =>
      mockEnabled &&
      rule.enabled &&
      rule.remaining != 0 &&
      (rule.kind == RuleKind.rewrite
          ? config.enableRewrite && !config.strictMock
          : config.enableMock);

  /// 严格测试必须及早发现当前构建禁用，避免产生真实传输。
  void _validate(NetCorgiConfig config) {
    config.validate();
    if (config.strictMock && (!buildEnabled || !config.enabled)) {
      throw StateError('严格测试要求启用检查器');
    }
  }

  /// 重配前先校验。新配置不继承旧规则、订阅或在途任务。
  void configure(NetCorgiConfig config) {
    if (_disposed) throw StateError('检查器已释放');
    _validate(config);
    _stop();
    _config = config;
    if (buildEnabled && config.enabled) _start();
    _signal();
  }

  /// 切换整个检查器。重新启用总是创建空实例。
  void setEnabled(bool value) {
    if (!buildEnabled || _disposed || active == value) return;
    if (value) {
      _start();
    } else {
      _stop();
    }
    _signal();
  }

  /// 建立核心对象，不依赖 Flutter 绑定或应用导航器。
  void _start() {
    final store = RecordStore(
      maxRecords: config.maxRecords,
      maxBodySize: config.maxBodySize,
      maxHistoryBytes: config.maxHistoryBytes,
      slowRequestThreshold: config.slowRequestThreshold,
      privacy: config.privacy,
    )..paused = !config.capture.enabled;
    final book = RuleBook(
      maxRules: config.mock.maxRules,
      maxBytes: config.mock.maxBytes,
      enableMock: config.enableMock,
      enableRewrite: config.enableRewrite,
      onChanged: _signal,
    );
    _engine = NetCorgiEngine(
      store: store,
      book: book,
      pendingTimeout: config.pendingTimeout,
      strictMock: config.strictMock,
    );
    _subscription = store.changes.listen((_) => _signal());
  }

  /// 界面没有订阅时不请求新帧，也不设置轮询定时器。
  void _signal() {
    if (_disposed || !hasListeners || _frame != null) return;
    _frame = SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frame = null;
      if (!_disposed) notifyListeners();
    });
  }

  /// 通过同一规则表添加 [rule]，停用时忽略调用。
  Rule? add(Rule rule) => _engine?.book.add(rule);

  /// 恢复干预总开关。
  void enableMock() => _engine?.book.enabled = true;

  /// 禁止所有干预但保留规则，严格模式仍禁止传输。
  void disableMock() => _engine?.book.enabled = false;

  /// 切换单条规则的开关。
  void toggleRule(String id, bool value) => _engine?.book.setEnabled(id, value);

  /// 复制一份可独立启停的新规则。
  Rule? duplicateRule(String id) => _engine?.book.duplicate(id);

  /// 删除指定规则，不影响已经选中它的尝试。
  void removeRule(String id) => _engine?.book.remove(id);

  /// 使用移动后的目标下标排序，同优先级按新顺序选择。
  void moveRule(int from, int to) => _engine?.book.move(from, to);

  /// 删除规则并保留记录。
  void clearRules() => _engine?.book.clear();

  /// 清空记录并使旧批次回调失效。
  void clearRecords() => _engine?.clearRecords();

  /// 在销毁引擎前切断旧订阅，防止旧响应更新新面板。
  void _stop() {
    _generation++;
    unawaited(_subscription?.cancel());
    _subscription = null;
    final previous = _engine;
    _engine = null;
    previous?.dispose();
  }

  /// 撤销所有后台资源和帧回调，宿主仍持有自己的网络客户端。
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (identical(_shared, this)) _shared = null;
    _stop();
    if (_frame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
      _frame = null;
    }
    if (hasListeners) notifyListeners();
    super.dispose();
  }
}
