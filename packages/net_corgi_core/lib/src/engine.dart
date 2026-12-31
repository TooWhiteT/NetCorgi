import 'dart:async';

import 'capture/capture.dart';
import 'contract.dart';
import 'rules/rules.dart';

/// 同步选择规则，分别管理脱敏记录和本地等待任务。由实例独占。
final class NetCorgiEngine implements NetCorgiAdapter {
  /// 注入规则、存储及时间源，严格模式不会发出放行决定。
  NetCorgiEngine({
    RuleBook? book,
    RecordStore? store,
    NetClock? clock,
    this.strictMock = false,
    this.pendingTimeout = const Duration(minutes: 5),
  }) : book = book ?? RuleBook(),
       store = store ?? RecordStore(),
       _clock = clock ?? NetClock() {
    if (pendingTimeout <= Duration.zero) {
      throw ArgumentError.value(pendingTimeout, 'pendingTimeout');
    }
  }

  /// 同一实例的程序和界面共同操作的规则集。
  final RuleBook book;

  /// 仅包含可展示副本的历史。
  final RecordStore store;

  /// 仅接受本地处理的尝试。
  final bool strictMock;

  /// 缺失结束回调时只终止记录，不取消宿主传输。
  final Duration pendingTimeout;

  /// 本实例的时间来源。
  final NetClock _clock;

  /// 仅跟踪需要在释放时取消的定时器和本地任务。
  final _pending = <_Attempt>{};

  /// 递增编号在清空后不复用。
  int _sequence = 0;

  /// 已释放的实例不得再创建尝试。
  bool _disposed = false;

  /// 预览当前请求的实际去向，不扣次、不记录，也不触发传输。
  RuleDecision preview(NetRequest request) {
    if (_disposed) throw StateError('检查器已释放');
    return book.preview(
      request.client,
      request.method,
      request.uri,
      strictMock: strictMock,
    );
  }

  /// 固定动作后才接触展示逻辑，过滤、暂停与记录失败均不改变动作。
  @override
  NetAttempt start(NetRequest request) {
    if (_disposed) throw StateError('检查器已释放');
    final enabled = book.enabled;
    final rule = book.select(request.client, request.method, request.uri);
    final attempt = _Attempt(this, ++_sequence, rule, enabled);
    try {
      attempt._recorded = store.start(attempt.id, request, _clock.now());
    } catch (_) {
      // 自定义隐私过滤器抛错时舍弃展示，不记录异常详情。
    }
    if (attempt.local || attempt._recorded) {
      _pending.add(attempt);
      if (!attempt.local) {
        attempt._timer = _clock.schedule(pendingTimeout, attempt._expire);
      }
    }
    return attempt;
  }

  /// 清除历史并取消旧批次的记录计时，不干预正在执行的规则。
  void clearRecords() {
    store.clear();
    for (final attempt in _pending.toList()) {
      attempt._recorded = false;
      if (!attempt.local) attempt._detach();
    }
  }

  /// 废弃所有待写记录、规则和等待任务，不拥有或关闭宿主客户端。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final attempt in _pending.toList()) {
      attempt.cancel();
    }
    book.clear();
    store.dispose();
  }
}

/// 从开始到交付共用一个完成标志，避免延迟与取消重复交付。
final class _Attempt implements NetAttempt {
  /// 按选择时的开关和已扣次的规则版本固定去向，避免通知期间重入改变决定。
  _Attempt(this._engine, this.id, this._rule, bool enabled)
    : _started = _engine._clock.elapsed(),
      _decision = RuleDecision(
        _rule,
        enabled: enabled,
        strictMock: _engine.strictMock,
      );

  /// 所属实例，仅调用其脱敏存储。
  final NetCorgiEngine _engine;

  /// 本次选择的规则不可随界面编辑变化。
  final Rule? _rule;

  /// 与只读预览共用的执行决定。
  final RuleDecision _decision;

  /// 严格模式的拦截原因。
  String? get _blocked => _decision.blockedReason;

  /// 单调起点。
  final Duration _started;

  /// 正在等待的本地结果。
  Completer<NetOutcome>? _completion;

  /// 本地等待或远程记录过期定时器。
  Timer? _timer;

  /// 是否还需要写入历史。
  bool _recorded = false;

  /// 唯一终态标志。
  bool _done = false;

  /// 本次尝试标识。
  @override
  final int id;

  /// 严格模式和本地规则均不进入传输层。
  @override
  bool get local => _decision.local;

  /// 是否需要在交付前确认有限次数已写入存储。
  @override
  bool get consumedLimitedRule => _rule?.times != null;

  /// 是否已完成交付或取消。
  @override
  bool get done => _done;

  /// 构造独立的合成结果，模拟异常仍由适配器转换。
  NetOutcome _produce() {
    if (_blocked != null) return NetOutcome.failure(NetError.local, _blocked);
    final rule = _rule!;
    if (rule.error case final error?) return NetOutcome.failure(error);
    try {
      return NetOutcome.response(
        NetResponse(
          statusCode: rule.statusCode,
          headers: {'content-type': rule.contentType},
          body: rule.mockBody(),
          contentType: rule.contentType,
        ),
      );
    } catch (_) {
      return const NetOutcome.failure(NetError.local, 'mockFailed');
    }
  }

  /// 取消信号可在计时器建立前到达。
  @override
  Future<NetOutcome> resolveLocal() {
    if (!local) throw StateError('放行请求没有本地响应');
    if (_completion case final pending?) return pending.future;
    final pending = _completion = Completer<NetOutcome>();
    final delay = _rule?.delay ?? Duration.zero;
    if (_done || _engine._disposed) {
      pending.complete(_cancelled);
    } else if (delay == Duration.zero || _blocked != null) {
      pending.complete(_produce());
    } else {
      _timer = _engine._clock.schedule(
        delay,
        () => pending.complete(_produce()),
      );
    }
    return pending.future;
  }

  /// 不包含宿主数据的取消结果。
  static const _cancelled = NetOutcome.failure(NetError.cancelled, 'cancelled');

  /// 关闭待执行的定时器，移除对每次尝试的强引用。
  void _detach() {
    _timer?.cancel();
    _timer = null;
    _engine._pending.remove(this);
  }

  /// 到期后仍允许宿主交付迟到的响应，只关闭记录更新。
  void _expire() {
    _detach();
    _write(unknown: true, reason: 'unknown');
  }

  /// 取消命中仍计入规则次数。
  @override
  void cancel() {
    if (_done) return;
    finish(error: NetError.cancelled);
  }

  /// 只改写成功且可以检查的响应。任何修改失败都保留原对象。
  @override
  NetResponse? finish({NetResponse? response, NetError? error}) {
    if (_done) return response;
    _done = true;
    _detach();
    final pending = _completion;
    if (pending != null && !pending.isCompleted) pending.complete(_cancelled);
    if (_engine._disposed) return response;
    var delivered = response;
    var reason = _blocked;
    if (error == NetError.cancelled) {
      reason = 'cancelled';
    } else if (error == NetError.local) {
      reason ??= 'mockFailed';
    } else if (!local && _rule != null) {
      if (error != null || response == null || response.metadataOnly) {
        reason = 'notEditable';
      } else {
        try {
          delivered = _rewrite(_rule, response);
        } catch (_) {
          // 回调异常可能携带敏感数据，历史只保留类别。
          reason = 'rewriteFailed';
        }
      }
    }
    _write(
      original: local ? null : response,
      delivered: delivered,
      error: error,
      reason: reason,
    );
    return delivered;
  }

  /// 采集层的异常不能改变已经确定的宿主结果。
  void _write({
    NetResponse? original,
    NetResponse? delivered,
    NetError? error,
    String? reason,
    bool unknown = false,
  }) {
    if (!_recorded || _engine._disposed) return;
    _recorded = false;
    final rule = _rule;
    try {
      _engine.store.finish(
        id,
        _engine._clock.elapsed() - _started,
        original: original,
        delivered: delivered,
        error: error,
        unknown: unknown,
        result: rule == null
            ? null
            : RuleResult(
                id: rule.id,
                version: rule.version,
                success: reason == null,
                local: local,
                reason: reason,
              ),
      );
    } catch (_) {
      // 存储失败时不暴露原始异常或回退到明文。
    }
  }
}

/// 正文被替换后，原实体的长度、压缩和完整性头均已失效。
NetResponse _rewrite(Rule rule, NetResponse response) {
  const invalidated = {
    'content-length',
    'content-encoding',
    'content-md5',
    'digest',
    'content-digest',
    'repr-digest',
    'etag',
    'transfer-encoding',
  };
  final body = rule.rewriteBody(response.body);
  if (response.plainText && body != null && body is! String) {
    throw StateError('文本响应必须保留字符串类型');
  }
  return NetResponse(
    statusCode: response.statusCode,
    plainText: response.plainText,
    headers: {
      for (final entry in response.headers.entries)
        if (!invalidated.contains(entry.key.toLowerCase()))
          entry.key: entry.value,
    },
    body: body,
    contentType: response.contentType,
  );
}
