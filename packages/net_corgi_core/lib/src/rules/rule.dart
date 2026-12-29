part of 'rules.dart';

/// 描述匹配范围和动作的只读快照。加入 [RuleBook] 后取得标识与版本。
final class Rule {
  /// 模拟 HTTP 响应。[delay] 仅延后交付，不产生超时。
  Rule.mock({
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
    String contentType = 'application/json',
    Duration delay = Duration.zero,
  }) : this._(
         kind: RuleKind.mock,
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
       );

  /// 模拟超时或连接失败。HTTP 错误使用 [Rule.mock] 指定状态码。
  Rule.mockError({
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
  }) : this._(
         kind: RuleKind.mockError,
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
       );

  /// 注册字段改写。只能选择 [fields]、[edits]、[onResponse] 中的一种。
  Rule.rewrite({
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
  }) : this._(
         kind: RuleKind.rewrite,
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
       );

  /// 在首次注册前检查配置并冻结所有可变输入。
  Rule._({
    required this.kind,
    required this.client,
    required String? scheme,
    required String? host,
    required this.port,
    required String? method,
    required this.path,
    required Map<String, List<String>>? query,
    required this.times,
    required this.priority,
    required String? name,
    this.statusCode = 200,
    this.contentType = 'application/json',
    this.delay = Duration.zero,
    this.error,
    this.onResponse,
    Object? body,
    Map<String, Object?>? fields,
    List<JsonEdit>? edits,
  }) : id = '',
       hits = 0,
       version = 0,
       enabled = true,
       name = name ?? kind.name,
       scheme = scheme?.toLowerCase(),
       host = host?.toLowerCase(),
       method = method?.toUpperCase() {
    if (times != null && times! <= 0) {
      throw ArgumentError('规则生效次数必须大于零');
    }
    if (delay.isNegative) throw ArgumentError('模拟延迟不能为负数');
    if (statusCode < 100 || statusCode > 599) {
      throw ArgumentError('HTTP 状态码须在 100 至 599 之间');
    }
    if (port != null && (port! < 0 || port! > 65535)) {
      throw ArgumentError('端口超出有效范围');
    }
    if (kind == RuleKind.mockError &&
        error != NetError.timeout &&
        error != NetError.connection) {
      throw ArgumentError('仅可模拟超时和连接错误');
    }
    if (kind == RuleKind.rewrite &&
        [fields, edits, onResponse].nonNulls.length != 1) {
      throw ArgumentError('请在 fields、edits 和 onResponse 中选择一种改写方式');
    }
    final budget = _JsonBudget();
    for (final text in [
      this.name,
      client,
      scheme,
      host,
      method,
      path,
      contentType,
    ].nonNulls) {
      budget.string(text);
    }
    _query = query == null ? null : _freezeQuery(query, budget);
    _body = budget.copy(body, freeze: true);
    if ((fields?.isEmpty ?? false) || (edits?.isEmpty ?? false)) {
      throw ArgumentError('改写需要至少一处修改');
    }
    budget.reserve(fields?.length ?? edits?.length ?? 0);
    final changes = <JsonEdit>[];
    if (fields != null) {
      for (final entry in fields.entries) {
        budget.string(entry.key);
        final edit = JsonEdit.replace(_fieldPath(entry.key), entry.value);
        budget.consume(edit._bytes);
        changes.add(edit);
      }
    } else if (edits != null) {
      for (final edit in edits) {
        budget.consume(edit._bytes);
        changes.add(edit);
      }
    }
    _fields = fields == null
        ? null
        : Map.unmodifiable(
            Map.fromIterables(fields.keys, changes.map((edit) => edit.value)),
          );
    _edits = List.unmodifiable(changes);
    _bytes = budget.bytes;
  }

  /// 复用冻结后的条件和动作，命中时无需再次复制正文。
  Rule._snapshot(
    Rule source, {
    required this.id,
    required this.version,
    required this.enabled,
    required this.hits,
  }) : kind = source.kind,
       name = source.name,
       client = source.client,
       scheme = source.scheme,
       host = source.host,
       port = source.port,
       method = source.method,
       path = source.path,
       _query = source.query,
       times = source.times,
       priority = source.priority,
       _body = source.body,
       statusCode = source.statusCode,
       contentType = source.contentType,
       delay = source.delay,
       error = source.error,
       _fields = source.fields,
       _edits = source.edits,
       onResponse = source.onResponse,
       _bytes = source._bytes;

  /// 规则标识，未注册的草稿为空。
  final String id;

  /// 本版本的编号，命中次数变化不产生新版本。
  final int version;

  /// 可供面板展示的名称。
  final String name;

  /// 动作类型。
  final RuleKind kind;

  /// 是否已启用。
  final bool enabled;

  /// 限制客户端名，省略时不限。
  final String? client;

  /// 协议的小写形式。
  final String? scheme;

  /// 域名的小写形式。
  final String? host;

  /// 有效端口，含 HTTP 和 HTTPS 的默认端口。
  final int? port;

  /// 方法的大写形式。
  final String? method;

  /// 编码后的 URI 路径，保留尾斜杠。
  final String? path;

  /// 仅匹配指定键，重复值的先后顺序也需相同。
  Map<String, List<String>>? get query => _query;

  /// 查询参数的不可变快照。
  late final Map<String, List<String>>? _query;

  /// 初始生效次数，省略时持续生效。
  final int? times;

  /// 本规则已占用的次数，包括已取消和执行失败的请求。
  final int hits;

  /// 还可生效的次数，不限次数时返回空。
  int? get remaining => times == null ? null : times! - hits;

  /// 数值越大越先匹配，同级按列表顺序。
  final int priority;

  /// 只读的模拟数据，实际交付使用 [mockBody]。
  Object? get body => _body;

  /// 冻结的模拟数据。
  late final Object? _body;

  /// 模拟 HTTP 状态码。
  final int statusCode;

  /// 模拟响应的内容类型。
  final String contentType;

  /// 交付模拟结果前的等待时间。
  final Duration delay;

  /// 模拟的网络错误分类。
  final NetError? error;

  /// 字段快捷写法的原始映射，配置其他方式时为空。
  Map<String, Object?>? get fields => _fields;

  /// 冻结的字段快捷写法。
  late final Map<String, Object?>? _fields;

  /// 按执行顺序冻结的操作，包含由 [fields] 编译的操作。
  List<JsonEdit> get edits => _edits;

  /// 冻结的有序操作。
  late final List<JsonEdit> _edits;

  /// 由调用方提供的同步改写回调。
  final RewriteCallback? onResponse;

  /// 在规则数据预算中占用的字节数。
  late final int _bytes;

  /// 为每次模拟生成独立可写的正文。
  Object? mockBody() => _JsonBudget().copy(body);

  /// 改写 [original] 的副本，任一操作失败时抛错以便调用方交付原值。
  Object? rewriteBody(Object? original) {
    if (kind != RuleKind.rewrite) throw StateError('需要改写规则');
    final callback = onResponse;
    if (callback != null) {
      final result = callback(_JsonBudget().copy(original));
      return _JsonBudget().copy(result);
    }
    return JsonEdit.apply(original, edits);
  }
}

/// 冻结 Query 时保留相同键下的值顺序。
Map<String, List<String>> _freezeQuery(
  Map<String, List<String>> query,
  _JsonBudget budget,
) {
  final result = <String, List<String>>{};
  for (final entry in query.entries) {
    budget.reserve(1 + entry.value.length);
    budget.string(entry.key);
    if (entry.value.isEmpty) throw ArgumentError('Query 条件至少需要一个值');
    final values = <String>[];
    for (final value in entry.value) {
      budget.string(value);
      values.add(value);
    }
    result[entry.key] = List.unmodifiable(values);
  }
  return Map.unmodifiable(result);
}
