import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import 'config.dart';

export 'config.dart';

part 'persistence.dart';
part 'mock_exchange.dart';
part 'mock_preview.dart';

/// 在当前 isolate 内管理一组客户端的生命周期，并按帧合并面板通知。
final class NetCorgiController extends ChangeNotifier {
  /// 创建完全隔离的实例。正式构建不创建核心对象或订阅。
  NetCorgiController({NetCorgiConfig config = const NetCorgiConfig()})
    : _config = config {
    _validate(config);
    if (buildEnabled && config.enabled) _start();
  }

  /// 在交出实例前恢复规则。仅 Debug 且启用时访问 [storage]，读取失败退回内存。
  static Future<NetCorgiController> createPersistent({
    required RuleStorage storage,
    NetCorgiConfig config = const NetCorgiConfig(),
  }) async {
    final owner = NetCorgiController(config: config);
    if (!kDebugMode || !owner.active) return owner;
    final persistence = _RulePersistence(storage, owner._signal);
    await persistence.load(owner.engine!.book, config.privacy);
    owner._persistence = persistence;
    return owner;
  }

  /// 可选的独占规则存储，停用采集不影响已保存的规则。
  _RulePersistence? _persistence;

  /// 首次关闭发起的收尾任务，重复关闭时不会再次删除或写入。
  Future<bool>? _closing;

  /// 当前是否正在保存或需要处理存储错误。
  RuleStorageStatus get storageStatus =>
      _persistence?.status ?? RuleStorageStatus.memory;

  /// 当前仅在内存生效的回调或敏感规则数量。
  int get transientRuleCount => _persistence?.transientCount ?? 0;

  /// 等待已注册的变更落盘，未启用持久化或写入失败时返回假。
  Future<bool> flushRules() => _persistence?.flush() ?? Future.value(false);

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

  /// 新的读取操作优先，避免先启动的后台解析替换稍后签发的预览。
  int _importRequest = 0;

  /// 宿主原地更新隐私配置或路径回调后调用，通知已打开的页面立即撤下旧内容。
  void notifyPrivacyChanged() {
    if (_disposed || !active) return;
    _importRequest++;
    _engine?.book.invalidateMockPreviews();
    notifyListeners();
  }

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

  /// 内存实例重配后重置。持久化实例修改存储预算和策略时须关闭后重新创建。
  void configure(NetCorgiConfig config) {
    if (_disposed) throw StateError('检查器已释放');
    if (_persistence != null) throw StateError('请关闭后用新配置重建持久化实例');
    _validate(config);
    _stop();
    _config = config;
    if (buildEnabled && config.enabled) _start();
    _signal();
  }

  /// 切换整个检查器。持久化实例重新启用时仅恢复可保存的规则。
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
      onChanged: _ruleChanged,
    );
    if (_persistence?.latest case final archive?) {
      book.restore(archive, privacy: config.privacy);
      _persistence!.transientCount = 0;
    }
    _engine = NetCorgiEngine(
      store: store,
      book: book,
      pendingTimeout: config.pendingTimeout,
      strictMock: config.strictMock,
    );
    _subscription = store.changes.listen((_) => _signal());
  }

  /// 引擎销毁前已从控制器解绑，释放内存不等同于用户主动清空规则。
  void _ruleChanged() {
    final book = _engine?.book;
    if (book == null) return;
    _persistence?.changed(book, config.privacy);
    _signal();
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

  /// 同步停止检查并等待存储关闭。撤回同意时使用 [clearStorage] 删除存档。
  Future<bool> close({bool clearStorage = false}) {
    _closing ??= _persistence?.close(clear: clearStorage) ?? Future.value(true);
    dispose();
    return _closing!;
  }

  /// 撤销所有后台资源和帧回调，保留已保存的规则。需要等待磁盘提交时使用 [close]。
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (identical(_shared, this)) _shared = null;
    _closing ??= _persistence?.close(clear: false);
    _persistence = null;
    _stop();
    if (_frame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
      _frame = null;
    }
    if (hasListeners) notifyListeners();
    super.dispose();
  }
}
