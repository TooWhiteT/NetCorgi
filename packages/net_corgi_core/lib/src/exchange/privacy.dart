part of '../rules/rules.dart';

/// 本机规则在交换流程中的可见范围。实际输出仍需复核完整的 v1 文件。
enum MockRuleVisibility {
  /// 只允许参与内部判断，不展示原值，导出时排除整条规则。
  hidden,

  /// 目标不完整，暂时隐藏原值。仅可在副本上补齐范围后再次检查。
  needsScope,

  /// 通过隐私检查，可用于差异展示及后续导出校验。
  allowed,
}

/// 已有规则与输入共用隐私检查。无法表达的改写不进入交换流程。
MockRuleVisibility _visibility(Rule rule, PrivacyConfig privacy) {
  if (rule.kind == RuleKind.rewrite) return MockRuleVisibility.hidden;
  final issue = _privacyIssue(rule, privacy, '');
  if (issue == null) return MockRuleVisibility.allowed;
  return issue.code == 'incomplete_target'
      ? MockRuleVisibility.needsScope
      : MockRuleVisibility.hidden;
}

/// 检查整条规则，复用输入阶段核对过的 [target]。诊断只暴露协议字段。
MockExchangeIssue? _privacyIssue(
  Rule rule,
  PrivacyConfig privacy,
  String path, {
  Uri? target,
}) {
  final match = '$path/match';
  final scheme = rule.scheme;
  final host = rule.host;
  final port = rule.port;
  final targetPath = rule.path;
  if ([
        rule.name,
        rule.method,
        rule.client,
        scheme,
        host,
        targetPath,
        rule.contentType,
      ].nonNulls.any((value) => value.contains(privacyPlaceholder)) ||
      (targetPath?.toUpperCase().contains('%5BREDACTED%5D') ?? false)) {
    return MockExchangeIssue._('privacy_placeholder', path, '请用合成数据替换遮蔽标记');
  }
  if (!isSafeJsonValue(rule.query, privacy.forRequest)) {
    return MockExchangeIssue._(
      'sensitive_query',
      '$match/query',
      '查询条件含敏感字段或遮蔽标记',
    );
  }
  if (rule.body != null) {
    if (!privacy.captureBodies ||
        scheme != null && !privacy.bodySchemes.contains(scheme)) {
      return MockExchangeIssue._(
        'body_denied',
        '$path/action/body',
        '当前策略不允许交换此响应正文',
      );
    }
    if (!rule._facts.bodySafe(rule.body, privacy)) {
      return MockExchangeIssue._(
        'sensitive_body',
        '$path/action/body',
        '正文含敏感字段或遮蔽标记',
      );
    }
  }
  if (privacy.clients != null && rule.client == null) {
    return MockExchangeIssue._(
      'incomplete_target',
      '$match/client',
      '当前策略要求明确指定客户端',
    );
  }
  if (scheme == null ||
      host == null ||
      targetPath == null ||
      port == null ||
      rule.method == null) {
    return MockExchangeIssue._('incomplete_target', match, '请在副本中补齐目标范围后重新检查');
  }
  try {
    final uri =
        target ??
        _targetUri(
          scheme,
          _validateHost(host, '$match/host'),
          port,
          targetPath,
          match,
        );
    if (!privacy.accepts(rule.client ?? '', uri)) {
      return MockExchangeIssue._('target_denied', match, '当前策略不允许交换此客户端或主机的规则');
    }
    final allowPath = privacy.allowPath;
    if (allowPath != null &&
        !allowPath(uri.replace(queryParameters: rule.query))) {
      return MockExchangeIssue._('path_denied', '$match/path', '当前策略不允许交换此路径');
    }
  } catch (_) {
    // 宿主回调可能把原地址、查询或业务内容放进异常，不能向外转发。
    return MockExchangeIssue._(
      'path_denied',
      '$match/path',
      '无法安全确认路径，请检查目标和路径策略',
    );
  }
  return null;
}
