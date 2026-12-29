import '../rules/rules.dart';

/// 一次请求尝试在历史列表中的状态。
enum RequestState {
  /// 尚未收到终态事件。
  pending,

  /// 已将响应交给下一环节。
  completed,

  /// 发生请求错误或本地规则错误。
  failed,

  /// 宿主或本地操作主动取消。
  cancelled,

  /// 在记录期限内没有收到终态回调。
  unknown,
}

/// 正文大小的依据，估算值不能当作网络流量使用。
enum PayloadSizeSource {
  /// 由 Content-Length 声明。
  declared,

  /// 根据可安全读取的内容估算。
  estimated,

  /// 缺少可靠依据。
  unknown,
}

/// 只供展示的请求或响应快照。历史存储只写入脱敏后的只读副本。
final class PayloadSnapshot {
  /// 从已完成脱敏的数据构造快照。
  const PayloadSnapshot({
    this.headers = const {},
    this.contentType,
    this.body,
    this.sizeBytes,
    this.sizeSource = PayloadSizeSource.unknown,
    this.bodyBytes = 0,
    this.headerBytes = 0,
    this.truncated = false,
    this.redacted = false,
    this.bodyRedacted = false,
    this.hidden = false,
    this.reason,
  });

  /// 允许展示的头信息。
  final Map<String, String> headers;

  /// 去掉参数的媒体类型。
  final String? contentType;

  /// 允许预览的只读 JSON 值、文本或空值。
  final Object? body;

  /// 声明或估算的正文大小，未知时为空。
  final int? sizeBytes;

  /// [sizeBytes] 的来源。
  final PayloadSizeSource sizeSource;

  /// 历史中实际保留的正文预览字节数。
  final int bodyBytes;

  /// 历史中实际保留的头名称和值的字节数。
  final int headerBytes;

  /// 预览超出单份限制或已从历史缓存淘汰。
  final bool truncated;

  /// 头或正文经过脱敏。
  final bool redacted;

  /// 正文含有脱敏占位符，不允许原样用作测试响应。
  final bool bodyRedacted;

  /// 正文因隐私策略、格式或容量限制不可见。
  final bool hidden;

  /// 脱敏、截断或隐藏原因，不包含原始输入。
  final String? reason;

  /// 正文可完整复制到草稿，不受单独的头脱敏影响。
  bool get complete => !hidden && !truncated && !bodyRedacted;

  /// 计入历史内容总预算的字节数。
  int get storedBytes => bodyBytes + headerBytes;

  /// 释放正文和头，仅保留可以长期展示的元数据。
  PayloadSnapshot withoutContent() => PayloadSnapshot(
    contentType: contentType,
    sizeBytes: sizeBytes,
    sizeSource: sizeSource,
    truncated: true,
    redacted: redacted,
    bodyRedacted: bodyRedacted,
    hidden: true,
    reason: '历史容量已达上限',
  );
}

/// 同一尝试以稳定的 [id] 关联各阶段。只保留允许展示的数据。
final class RequestRecord {
  /// 构造一次尝试的不可变状态。
  const RequestRecord({
    required this.id,
    required this.client,
    required this.method,
    required this.uri,
    required this.startedAt,
    required this.request,
    this.elapsed = Duration.zero,
    this.state = RequestState.pending,
    this.slow = false,
    this.statusCode,
    this.error,
    this.result,
    this.original,
    this.delivered,
    this.pathHidden = false,
  });

  /// 单个实例内单调递增且不复用的尝试编号。
  final int id;

  /// 发起请求的客户端名称。
  final String client;

  /// 大写的请求方法。
  final String method;

  /// 移除凭据、片段和敏感查询值的目标地址。
  final Uri uri;

  /// 路径已被隐私策略隐藏，不应据此推断规则范围。
  final bool pathHidden;

  /// 开始时的系统时间，仅用于展示。
  final DateTime startedAt;

  /// 由单调时钟测得的耗时。
  final Duration elapsed;

  /// 当前请求状态。
  final RequestState state;

  /// 耗时是否达到慢请求阈值。
  final bool slow;

  /// 有 HTTP 响应时记录状态码。
  final int? statusCode;

  /// 错误类别，不保留异常对象。
  final NetError? error;

  /// 规则执行结果，无匹配时可为空。
  final RuleResult? result;

  /// 请求开始时生成的展示快照。
  final PayloadSnapshot request;

  /// 真实响应在改写前的快照。
  final PayloadSnapshot? original;

  /// 交给下一环节的响应快照，没有改写时可与 [original] 共享。
  final PayloadSnapshot? delivered;

  /// 本次处理是否由本地规则直接结束。
  bool get local => result?.local ?? error == NetError.local;

  /// 同一份只读响应同时用于原始值与交付值时仅占用一份预算。
  int get storedBytes =>
      request.storedBytes +
      (original?.storedBytes ?? 0) +
      (identical(original, delivered) ? 0 : delivered?.storedBytes ?? 0);

  /// 以同一请求的来源和时间为基准更新状态或使用更小的展示副本。
  RequestRecord copyWith({
    PayloadSnapshot? request,
    PayloadSnapshot? original,
    PayloadSnapshot? delivered,
    Duration? elapsed,
    RequestState? state,
    bool? slow,
    int? statusCode,
    NetError? error,
    RuleResult? result,
  }) => RequestRecord(
    id: id,
    client: client,
    method: method,
    uri: uri,
    pathHidden: pathHidden,
    startedAt: startedAt,
    request: request ?? this.request,
    original: original ?? this.original,
    delivered: delivered ?? this.delivered,
    elapsed: elapsed ?? this.elapsed,
    state: state ?? this.state,
    slow: slow ?? this.slow,
    statusCode: statusCode ?? this.statusCode,
    error: error ?? this.error,
    result: result ?? this.result,
  );
}
