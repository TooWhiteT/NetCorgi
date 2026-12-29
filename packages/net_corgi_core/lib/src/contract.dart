import 'dart:async';

import 'rules/rules.dart';

/// 适配器仅在调用期间持有原始数据，历史只使用脱敏快照。
final class NetRequest {
  /// 描述一次实际请求尝试，流式正文由 [metadataOnly] 排除。
  const NetRequest({
    required this.client,
    required this.method,
    required this.uri,
    this.headers = const {},
    this.body,
    this.contentType,
    this.metadataOnly = false,
  });

  /// 客户端来源。
  final String client;

  /// 原始请求方法。
  final String method;

  /// 解析后的请求地址，用于规则匹配。
  final Uri uri;

  /// 未脱敏的请求头。
  final Map<String, dynamic> headers;

  /// 原始正文，禁止存入历史。
  final Object? body;

  /// 请求媒体类型。
  final String? contentType;

  /// 上传或流式数据只允许记录元数据。
  final bool metadataOnly;
}

/// 进入核心或由核心交付的一次响应。
final class NetResponse {
  /// 保留 HTTP 状态、正文类型和宿主头的原始形式。
  const NetResponse({
    this.statusCode,
    this.plainText = false,
    this.headers = const {},
    this.body,
    this.contentType,
    this.metadataOnly = false,
  });

  /// HTTP 状态码。
  final int? statusCode;

  /// 宿主显式要求文本时，改写不能将结果替换成对象或数组。
  final bool plainText;

  /// 原始或经修正的响应头。
  final Map<String, dynamic> headers;

  /// 原始或独立构造的交付正文。
  final Object? body;

  /// 响应媒体类型。
  final String? contentType;

  /// 文件或流式数据不可读取或改写。
  final bool metadataOnly;
}

/// 本地执行结果，由传输层按当前请求的 HTTP 策略决定最终分支。
final class NetOutcome {
  /// 创建模拟 HTTP 响应。
  const NetOutcome.response(NetResponse this.response)
    : error = null,
      reason = null;

  /// 创建本地失败，原因只包含稳定标识。
  const NetOutcome.failure(NetError this.error, [this.reason])
    : response = null;

  /// 模拟 HTTP 结果。
  final NetResponse? response;

  /// 模拟或本地错误类别。
  final NetError? error;

  /// 可供宿主测试断言的原因。
  final String? reason;
}

/// 核心对网络适配器开放的同步决策入口。
abstract interface class NetCorgiAdapter {
  /// 在异步传输前固定本次尝试的规则。
  NetAttempt start(NetRequest request);
}

/// 单次尝试的句柄，不持有原始请求正文。
abstract interface class NetAttempt {
  /// 实例内唯一且单调递增。
  int get id;

  /// 本地结束时适配器不得执行底层传输。
  bool get local;

  /// 已占用有限次数的规则，持久化适配器应在交付或传输前等待计数提交。
  bool get consumedLimitedRule;

  /// 本次结果是否已经交付或取消。
  bool get done;

  /// 等待本地响应或失败，重复调用复用同一个结果。
  Future<NetOutcome> resolveLocal();

  /// 完成当前尝试，返回应向宿主交付的响应。
  NetResponse? finish({NetResponse? response, NetError? error});

  /// 立即结束本地等待，将取消作为唯一终态。
  void cancel();
}

/// 分开显示时间、单调计时与调度，方便在纯 Dart 测试中控制时间。
class NetClock {
  /// 从实例创建开始累计单调时间。
  NetClock();

  /// 只负责耗时计算，系统时钟调整不会影响它。
  final Stopwatch _watch = Stopwatch()..start();

  /// 记录显示时间。
  DateTime now() => DateTime.now();

  /// 取得单调时间。
  Duration elapsed() => _watch.elapsed;

  /// 计划一次可取消的回调。
  Timer schedule(Duration delay, void Function() callback) =>
      Timer(delay, callback);
}
