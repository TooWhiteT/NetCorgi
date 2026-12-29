import 'package:net_corgi_core/net_corgi_core.dart';

import '../editor/response_draft.dart';

/// 手动创建规则时可选的交付方式。
enum RuleAction {
  /// 本地 HTTP 响应。
  mock,

  /// 真实响应中的一组字段。
  rewrite,

  /// 本地超时。
  timeout,

  /// 本地连接异常。
  connection,
}

/// 表单只向界面反馈错误类别，不传递用户输入或解析异常。
enum RuleInputIssue implements Exception {
  /// 地址格式不明确或包含凭据。
  address,

  /// 请求方法不合法。
  method,

  /// 次数、优先级或延迟无效。
  numbers,

  /// 状态码超出范围。
  status,

  /// 合成正文无法解析。
  body,

  /// 改写字段或目标路径不合法。
  fields,

  /// 规则数据不能带有脱敏占位符。
  masked,

  /// 超过草稿或规则上限。
  capacity,
}

/// 手动规则的合成输入，不引用历史请求或响应。
final class RuleInput {
  /// 从当前配置允许的动作中选取初值。
  RuleInput(this.action);

  /// 当前选择的动作。
  RuleAction action;

  /// 路径或带完整协议和主机的地址。
  String address = '';

  /// 请求方法。
  String method = 'GET';

  /// 来源名称，空白表示不限。
  String client = '';

  /// 生效次数，空白表示不限。
  String times = '1';

  /// 和其他规则竞争时使用的优先级。
  String priority = '0';

  /// HTTP 模拟状态码。
  String status = '200';

  /// 本地响应或异常的延迟毫秒数。
  String delay = '0';

  /// 合成响应或字段映射的 JSON 文本。
  String body = '{}';

  /// 校验合成数据，并复用响应编辑器的大小、深度与脱敏检查。
  Object? _decode() {
    try {
      final value = ResponseDraft.decode(body);
      if (containsPrivacyPlaceholder(value)) throw RuleInputIssue.masked;
      return value;
    } on FormatException {
      throw RuleInputIssue.body;
    } on DraftIssue catch (issue) {
      throw issue == DraftIssue.limit
          ? RuleInputIssue.capacity
          : RuleInputIssue.body;
    }
  }

  /// 支持完整 HTTP 地址或绝对路径，避免把主机名输入错误解释为任意域名。
  Uri _parse() {
    final value = address.trim();
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        (uri.hasScheme
            ? !{'http', 'https'}.contains(uri.scheme) ||
                  uri.host.isEmpty ||
                  uri.port > 65535
            : uri.hasAuthority || !value.startsWith('/'))) {
      throw RuleInputIssue.address;
    }
    return uri;
  }

  /// 创建独立、不可变的规则。地址中未声明的条件不参与匹配。
  Rule toRule() {
    final uri = _parse();
    final verb = method.trim().toUpperCase();
    if (!RegExp(r'^[A-Z][A-Z0-9_-]*$').hasMatch(verb)) {
      throw RuleInputIssue.method;
    }
    final origin = client.trim().isEmpty ? null : client.trim();
    final scheme = uri.hasScheme ? uri.scheme : null;
    final host = uri.hasAuthority ? uri.host : null;
    final port = uri.hasAuthority ? uri.port : null;
    final query = uri.hasQuery ? uri.queryParametersAll : null;
    final count = times.trim().isEmpty ? null : int.tryParse(times) ?? 0;
    final order = int.tryParse(priority);
    final ms = action == RuleAction.rewrite ? 0 : int.tryParse(delay);
    if (count != null && count < 1 ||
        order == null ||
        ms == null ||
        ms < 0 ||
        ms > 2147483647) {
      throw RuleInputIssue.numbers;
    }
    if (action == RuleAction.rewrite) {
      final data = _decode();
      if (data is! Map<String, Object?> || data.isEmpty) {
        throw RuleInputIssue.fields;
      }
      return Rule.rewrite(
        method: verb,
        client: origin,
        scheme: scheme,
        host: host,
        port: port,
        path: uri.path,
        query: query,
        times: count,
        priority: order,
        fields: data,
      );
    }
    if (action == RuleAction.mock) {
      final code = int.tryParse(status);
      if (code == null || code < 100 || code > 599) throw RuleInputIssue.status;
      return Rule.mock(
        method: verb,
        client: origin,
        scheme: scheme,
        host: host,
        port: port,
        path: uri.path,
        query: query,
        times: count,
        priority: order,
        body: _decode(),
        statusCode: code,
        delay: Duration(milliseconds: ms),
      );
    }
    return Rule.mockError(
      method: verb,
      client: origin,
      scheme: scheme,
      host: host,
      port: port,
      path: uri.path,
      query: query,
      times: count,
      priority: order,
      delay: Duration(milliseconds: ms),
      error: action == RuleAction.timeout
          ? NetError.timeout
          : NetError.connection,
    );
  }
}
