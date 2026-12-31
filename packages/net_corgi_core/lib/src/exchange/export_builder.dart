part of '../rules/rules.dart';

/// 按本机顺序收集可分享副本。生成重复键时双方都需重新确认，不能静默改名。
MockExportPlan _buildExport(
  RuleBook book,
  String name,
  MockExchange exchange,
  Set<String>? ids,
  Map<String, MockExportOptions> options,
) {
  try {
    _Fields({'name': name}, '').label('name', 80);
  } on MockExchangeIssue catch (issue) {
    throw MockExchangeException._([issue]);
  }
  final generation = book._generation;
  final table = book.rules;
  final items = <MockExportItem>[];
  final unused = <int>[];
  final keys = <String, int>{};
  final selected = <String>{};
  for (var index = 0; index < table.length; index++) {
    final rule = table[index];
    if (ids != null && !ids.contains(rule.id)) continue;
    selected.add(rule.id);
    final item = _exportItem(
      rule,
      options[rule.id] ?? const MockExportOptions(),
      exchange,
    );
    items.add(item);
    final draft = item.draft;
    if (draft == null) continue;
    if (draft.enabled && rule.times != null) unused.add(index);
    final previous = keys[draft.key];
    if (previous == null) {
      keys[draft.key] = items.length - 1;
    } else {
      for (final i in [previous, items.length - 1]) {
        final duplicate = items[i];
        items[i] = MockExportItem._(
          duplicate.id,
          MockExportState.invalidKey,
          keyEditable: duplicate.keyEditable,
          duplicateKey: draft.key,
          reason: 'duplicate_key',
        );
      }
    }
  }
  if (book._generation != generation ||
      ids != null && ids.length != selected.length ||
      options.keys.any((id) => !selected.contains(id)) ||
      unused.any((i) => book._rules[i].hits != 0)) {
    throw _stalePlan;
  }
  return MockExportPlan._(
    book,
    generation,
    name,
    exchange,
    ids,
    options,
    unused,
    items,
  );
}

/// 对本机规则只补充未指定的范围。禁止暴露回调、改写和不能无损转成毫秒的延迟。
MockExportItem _exportItem(
  Rule rule,
  MockExportOptions options,
  MockExchange exchange,
) {
  final id = rule.id;
  if (rule.kind == RuleKind.rewrite ||
      rule.delay.inMicroseconds % 1000 != 0 ||
      rule.delay.inMilliseconds > 60000 ||
      !_mediaType.hasMatch(rule.contentType)) {
    return MockExportItem._(
      id,
      MockExportState.excluded,
      reason: 'incompatible',
    );
  }
  final enabled = rule.enabled && (rule.times == null || rule.hits == 0);
  final raw = _encodeDraft(MockRuleDraft._('candidate', rule.scenario, rule))
    ..['enabled'] = enabled;
  final match = raw['match'] as Map<String, Object?>;
  final supplied = <String, Object?>{
    'method': ?options.method,
    'host': ?options.host,
    'scheme': ?options.scheme,
    'port': ?options.port,
    'path': ?options.path,
    'client': ?options.client,
  };
  for (final entry in supplied.entries) {
    if (match[entry.key] == null) {
      match[entry.key] = entry.value;
    }
  }
  final missing = {
    for (final field in [
      'method',
      'scheme',
      'host',
      'port',
      'path',
      if (exchange.privacy.clients != null) 'client',
    ])
      if (match[field] == null) field,
  };
  if (missing.isNotEmpty) {
    if (exchange.visibilityOf(rule) == MockRuleVisibility.hidden) {
      return MockExportItem._(id, MockExportState.excluded, reason: 'hidden');
    }
    return MockExportItem._(
      id,
      MockExportState.needsScope,
      reason: 'incomplete_target',
      missing: Set.unmodifiable(missing),
    );
  }

  final MockRuleDraft checked;
  try {
    // 补齐范围后也复用 v1 的匹配、动作与隐私检查，仅从原规则借用冻结数据。
    checked = _validateRule(
      _Fields(raw, ''),
      {},
      exchange.privacy,
      exportSource: rule,
    );
  } on MockExchangeIssue catch (issue) {
    return MockExportItem._(id, MockExportState.excluded, reason: issue.code);
  } on ArgumentError {
    return MockExportItem._(
      id,
      MockExportState.excluded,
      reason: 'incompatible',
    );
  }
  final editable = rule.externalKey == null;
  final key =
      rule.externalKey ?? options.key ?? _suggestKey(checked.definition);
  if (!_keyPattern.hasMatch(key)) {
    return MockExportItem._(
      id,
      MockExportState.invalidKey,
      reason: 'invalid_key',
      keyEditable: editable,
    );
  }
  return MockExportItem._(
    id,
    MockExportState.ready,
    draft: MockRuleDraft._(key, rule.scenario, checked.definition),
    keyEditable: editable,
  );
}

/// 从已获准展示的路径模块和方法构造候选键，不使用本机 ID 或列表位置。
String _suggestKey(Rule rule) {
  final words = RegExp(r'[a-z][a-z0-9_-]*')
      .allMatches(rule.path!.toLowerCase())
      .take(4)
      .map((match) => match[0]!);
  final key = ['mock', ...words, rule.method!.toLowerCase()].join('.');
  return key.length > 128 ? key.substring(0, 128) : key;
}
