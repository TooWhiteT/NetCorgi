part of 'rules.dart';

/// 一次请求的去向。只展示本地标识、动作与拦截原因，不暴露规则原文。
final class RuleDecision {
  /// 对已选的 [rule] 应用总开关与严格模式，严格模式不会退回下一条规则。
  RuleDecision(Rule? rule, {required bool enabled, required bool strictMock})
    : id = rule?.id,
      version = rule?.version,
      kind = rule?.kind,
      local = strictMock || rule != null && rule.kind != RuleKind.rewrite,
      blockedReason = !strictMock
          ? null
          : !enabled
          ? 'mockDisabled'
          : rule == null
          ? 'unmatched'
          : rule.kind == RuleKind.rewrite
          ? 'rewriteBlocked'
          : null;

  /// 选中项的本地标识，未匹配时为空。
  final String? id;

  /// 选中项的版本，便于对照预览和实际结果。
  final int? version;

  /// 先选中的动作，严格模式下也可能是改写。
  final RuleKind? kind;

  /// 是否必须在本地结束。为假时可能发生传输。
  final bool local;

  /// 严格模式拒绝原因，允许执行时为空。
  final String? blockedReason;
}

/// 在同一张表上进行只读选择。命中计数只由 [RuleBook.select] 占用。
int _winner(
  RuleBook book,
  List<Rule> table,
  String client,
  String method,
  Uri uri,
) {
  final verb = method.toUpperCase();
  var best = -1;
  for (var index = 0; index < table.length; index++) {
    final rule = table[index];
    if (best >= 0 && rule.priority <= table[best].priority) continue;
    if (_eligible(book, rule) && _matches(rule, client, verb, uri)) {
      best = index;
    }
  }
  return best;
}

/// 总开关单独检查，以便暂停期间也能分析恢复干预后的竞争关系。
bool _eligible(RuleBook book, Rule rule) =>
    rule.enabled &&
    rule.remaining != 0 &&
    (rule.kind == RuleKind.rewrite ? book.enableRewrite : book.enableMock);

/// 预览当前或拟提交的规则表，保留实际执行所用的同级顺序。
RuleDecision _preview(
  RuleBook book,
  List<Rule> table,
  String client,
  String method,
  Uri uri,
  bool strictMock,
  bool enabled,
) {
  final index = enabled ? _winner(book, table, client, method, uri) : -1;
  return RuleDecision(
    index < 0 ? null : table[index],
    enabled: enabled,
    strictMock: strictMock,
  );
}

/// 同名查询参数的数量、内容和顺序都必须相同。
bool _sameValues(List<String> a, List<String>? b) {
  if (b == null || a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

/// 所有已指定条件都必须满足。直接比较编码路径，不合并转义的斜杠。
bool _matches(Rule rule, String client, String verb, Uri uri) {
  if (rule.client != null && rule.client != client ||
      rule.scheme != null && rule.scheme != uri.scheme ||
      rule.host != null && rule.host != uri.host ||
      rule.port != null && rule.port != uri.port ||
      rule.method != null && rule.method != verb ||
      rule.path != null && rule.path != uri.path) {
    return false;
  }
  final conditions = rule.query;
  if (conditions == null || conditions.isEmpty) return true;
  try {
    for (final entry in conditions.entries) {
      if (!_sameValues(entry.value, uri.queryParametersAll[entry.key])) {
        return false;
      }
    }
  } on FormatException {
    // 非法编码的 Query 不能匹配带值条件，其他通用规则仍可参与选择。
    return false;
  }
  return true;
}

/// 单方未限制的维度允许交集。查询条件只比较双方共同指定的键。
bool _overlaps(Rule a, Rule b) {
  if (a.client != null && b.client != null && a.client != b.client ||
      a.scheme != null && b.scheme != null && a.scheme != b.scheme ||
      a.host != null && b.host != null && a.host != b.host ||
      a.port != null && b.port != null && a.port != b.port ||
      a.method != null && b.method != null && a.method != b.method ||
      a.path != null && b.path != null && a.path != b.path) {
    return false;
  }
  final left = a.query;
  final right = b.query;
  if (left == null || right == null) return true;
  for (final entry in left.entries) {
    final values = right[entry.key];
    if (values != null && !_sameValues(entry.value, values)) return false;
  }
  return true;
}
