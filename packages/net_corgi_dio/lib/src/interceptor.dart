import 'package:dio/dio.dart';
import 'package:net_corgi/net_corgi.dart';

import 'conversion.dart';

/// 在 Dio 的请求、响应与错误回调之间协调一次核心尝试。
final class CorgiInterceptor extends Interceptor {
  /// 固定安装时的检查器，独立实例释放后不自动切换到其他控制器。
  const CorgiInterceptor(this._controller, this._name);

  /// 持有规则、历史与构建开关的控制器。
  final NetCorgiController _controller;

  /// 来源名称，仅用于记录与规则匹配。
  final String _name;

  /// 按引擎和请求对象弱关联，允许相同检查器的多个拦截器复用同一尝试。
  /// 引擎释放或请求不再被引用时，缺少结束回调也不会永久持有上下文。
  static final _pending = Expando<Expando<NetAttempt>>();

  /// 同一令牌仅安装一个取消回调，弱引用不延长请求或检查器的生命周期。
  static final _watchers = Expando<Set<WeakReference<NetAttempt>>>();

  /// 在首次等待前选定规则。只有明确放行的请求可以进入传输层。
  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final engine = _controller.engine;
    if (engine == null) {
      _bypass(options, handler);
      return;
    }
    final attempts = _pending[engine] ??= Expando<NetAttempt>();
    if (attempts[options]?.done == false) {
      handler.next(options);
      return;
    }
    final NetAttempt attempt;
    try {
      attempt = engine.start(toNetRequest(options, _name));
    } catch (_) {
      // 无法构造请求事件时，普通模式沿用宿主处理，严格模式仍禁止传输。
      _bypass(options, handler);
      return;
    }
    if (options.cancelToken case final token?) {
      final active = _watchers[token] ??= _watchCancellation(token);
      active.removeWhere((ref) => ref.target?.done != false);
      active.add(WeakReference(attempt));
    }
    if (attempt.consumedLimitedRule &&
        _controller.storageStatus == RuleStorageStatus.saving) {
      // 同步选定后才等待提交。写入失败仍沿用已选动作，绝不把 Mock 降级为传输。
      await _controller.flushRules();
      if (attempt.done ||
          options.cancelToken?.isCancelled == true ||
          !identical(_controller.engine, engine)) {
        attempt.cancel();
        handler.reject(
          options.cancelToken?.cancelError ??
              localError(options, NetError.cancelled, 'cancelled'),
          true,
        );
        return;
      }
    }
    if (!attempt.local) {
      attempts[options] = attempt;
      handler.next(options);
      return;
    }
    // 本地尝试在这里完成，不进入 pending，后续回调只负责透传。
    try {
      final outcome = await attempt.resolveLocal();
      _deliver(options, handler, attempt, outcome);
    } catch (_) {
      if (handler.isCompleted) rethrow;
      attempt.finish(error: NetError.local);
      handler.reject(localError(options, NetError.local, 'mockFailed'), true);
    }
  }

  /// 普通模式禁用时直接放行，严格实例即使已经释放也不允许联网。
  void _bypass(RequestOptions options, RequestInterceptorHandler handler) {
    if (_controller.config.strictMock) {
      handler.reject(localError(options, NetError.local, 'inactive'), true);
    } else {
      handler.next(options);
    }
  }

  /// 同一令牌可以关联多个请求，取消时不能只依赖令牌中的最后一份请求参数。
  static Set<WeakReference<NetAttempt>> _watchCancellation(CancelToken token) {
    final active = <WeakReference<NetAttempt>>{};
    token.whenCancel.then((_) {
      for (final ref in active) {
        ref.target?.cancel();
      }
      active.clear();
    });
    return active;
  }

  /// 按本次请求的策略交付本地结果，每个分支仅完成一次处理器。
  static void _deliver(
    RequestOptions options,
    RequestInterceptorHandler handler,
    NetAttempt attempt,
    NetOutcome outcome,
  ) {
    if (options.cancelToken?.cancelError case final cancelled?) {
      attempt.cancel();
      handler.reject(cancelled, true);
      return;
    }
    // 零延迟也要跨过一次异步等待，期间停用或销毁会先结束本次尝试。
    if (attempt.done) {
      handler.reject(
        localError(options, NetError.cancelled, 'cancelled'),
        true,
      );
      return;
    }
    if (outcome.error case final error?) {
      attempt.finish(error: error);
      handler.reject(localError(options, error, outcome.reason), true);
      return;
    }
    final response = mockResponse(options, outcome.response!);
    final status = response.statusCode!;
    if (options.validateStatus(status)) {
      attempt.finish(response: toNetResponse(response));
      handler.resolve(response, true);
    } else {
      if (!options.receiveDataWhenStatusError) response.data = null;
      attempt.finish(response: toNetResponse(response), error: NetError.http);
      handler.reject(
        DioException.badResponse(
          statusCode: status,
          requestOptions: options,
          response: response,
        ),
        true,
      );
    }
  }

  /// 在交还宿主前移除关联，重试即使复用原请求对象也会生成新尝试。
  NetAttempt? _take(RequestOptions options) {
    final engine = _controller.engine;
    if (engine == null) return null;
    final attempts = _pending[engine];
    if (attempts == null) return null;
    final attempt = attempts[options];
    attempts[options] = null;
    return attempt;
  }

  /// 仅对真实响应执行核心改写，失败时完整交还宿主原响应。
  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final attempt = _take(response.requestOptions);
    var result = response;
    if (attempt != null) {
      try {
        final original = toNetResponse(response);
        final delivered = attempt.finish(response: original);
        if (delivered != null && !identical(delivered, original)) {
          result = rewrittenResponse(response, delivered);
        }
      } catch (_) {
        // 自定义转换器可能返回无法读取的数据，采集失败不改变响应。
        attempt.finish(error: NetError.unknown);
      }
    }
    handler.next(result);
  }

  /// 记录错误类别与可见的 HTTP 响应，不替换原始异常。
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final attempt = _take(err.requestOptions);
    if (attempt != null) {
      final error = classifyError(err);
      try {
        final response = err.response;
        attempt.finish(
          response: response == null ? null : toNetResponse(response),
          error: error,
        );
      } catch (_) {
        attempt.finish(error: error);
      }
    }
    handler.next(err);
  }
}
