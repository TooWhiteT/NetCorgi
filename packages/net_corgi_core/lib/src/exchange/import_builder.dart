part of '../rules/rules.dart';

/// 在临时快照上按键替换、按文件顺序追加，并计算选择实际产生的影响。
final class _ImportBuilder {
  /// 冻结初始位置和引用，正文由规则快照共享。
  _ImportBuilder(
    this.book,
    this.document,
    this.exchange,
    this.choices,
    this.preflight,
  ) : generation = book._generation,
      _hitRevision = book._hitRevision,
      original = List.of(book._rules),
      table = List.of(book._rules),
      bytes = book._bytes,
      sequence = book._sequence;

  /// 只读访问本机能力、预算和变更标记。
  final RuleBook book;

  /// 整份校验通过的输入。
  final MockDocument document;

  /// 本次使用的交换策略。
  final MockExchange exchange;

  /// 已冻结的逐键选择。
  final Map<String, MockImportChoice> choices;

  /// 可选存档容量检查。
  final MockImportPreflight? preflight;

  /// 初始定义变更序号。
  final int generation;

  /// 用于检测预检或路径回调中发生的重入。
  final int _hitRevision;

  /// 保留初始顺序和最新计数，后续不直接访问可变的本机列表。
  final List<Rule> original;

  /// 提交前的临时整表。
  final List<Rule> table;

  /// 原规则的位置与预览依赖的命中数。
  final Map<int, int> counts = {};

  /// 暂存每条输入的展示决定。
  final Map<String, MockImportItem> _byKey = {};

  /// 输出按输入文件的原始顺序排列。
  late final List<MockImportItem> items;

  /// 本批实际变更的位置，用于排除无关冲突。
  final Set<int> _changed = {};

  /// 有界的竞争对明细。
  final List<MockConflict> conflicts = [];

  /// 重叠总数，包括超出明细上限的组合。
  int conflictCount = 0;

  /// 只在临时表内分配的最大标识序号。
  int sequence;

  /// 现有占用减旧项加新项的实际预算。
  int bytes;

  /// 预检异常与超限均不得提交。
  bool storageAccepted = true;

  /// 先替换旧位置，再决定新增的默认开关，最后统一统计竞争关系。
  void build() {
    if (!book.enableMock) {
      throw const MockPlanException._('mock_unavailable', '当前实例未启用 Mock 能力');
    }
    final positions = <String, int>{};
    for (var i = 0; i < original.length; i++) {
      final key = original[i].externalKey;
      if (key != null) positions[key] = i;
    }
    final additions = <MockRuleDraft>[];
    for (var index = 0; index < document.rules.length; index++) {
      final draft = document.rules[index];
      // 文档可能由其他实例校验，提交时也必须再按当前目标策略检查。
      final issue = _privacyIssue(
        draft.definition,
        exchange.privacy,
        '/rules/$index',
      );
      if (issue != null) throw MockExchangeException._([issue]);
      final position = positions[draft.key];
      if (position == null) {
        additions.add(draft);
      } else {
        _byKey[draft.key] = _existing(draft, position);
      }
    }
    for (final draft in additions) {
      _byKey[draft.key] = _addition(draft);
    }
    if (choices.keys.any((key) => !_byKey.containsKey(key))) {
      throw const MockPlanException._('unknown_choice', '选择包含当前文件之外的规则');
    }
    items = [for (final draft in document.rules) _byKey[draft.key]!];
    _findConflicts();
    if (preflight != null &&
        _changed.isNotEmpty &&
        table.length <= book.maxRules &&
        bytes <= book.maxBytes &&
        !items.any((item) => item.blocked)) {
      try {
        final savable = table.where(
          (rule) => _canStore(rule, exchange.privacy),
        );
        storageAccepted = preflight!(
          RuleArchive._(
            sequence,
            book.enabled,
            List.unmodifiable(savable),
            Object(),
            minimumFormat: book._restoredFormat,
          ),
        );
      } catch (_) {
        storageAccepted = false;
      }
    }
    if (book._generation != generation || book._hitRevision != _hitRevision) {
      throw _stalePlan;
    }
  }

  /// 对同键项只比较定义和标签，文件开关、排序、已用次数均不参与。
  MockImportItem _existing(MockRuleDraft draft, int index) {
    final old = original[index];
    if (old.kind == RuleKind.rewrite ||
        exchange.visibilityOf(old) != MockRuleVisibility.allowed) {
      return MockImportItem._(
        draft,
        MockImportAction.skip,
        skipReason: old.kind == RuleKind.rewrite ? 'incompatible' : 'hidden',
      );
    }
    final input = draft.definition;
    final scopeChanged = !_sameScope(old, input);
    if (!scopeChanged &&
        old.scenario == draft.scenario &&
        _sameAction(old, input)) {
      return MockImportItem._(
        draft,
        MockImportAction.unchanged,
        current: old,
        position: index,
      );
    }
    final choice = choices[draft.key];
    final selected = choice?.selected ?? false;
    final limit = input.times;
    final exceeds = limit != null && limit < old.hits;
    final reactivates =
        old.remaining == 0 && (limit == null || limit > old.hits);
    Rule? proposed;
    if (selected) {
      if (old.times != null || limit != null) counts[index] = old.hits;
      if (!exceeds) {
        proposed = Rule._snapshot(
          input,
          id: old.id,
          externalKey: draft.key,
          scenario: draft.scenario,
          version: old.version + 1,
          enabled: old.enabled,
          hits: old.hits,
        );
        table[index] = proposed;
        bytes += proposed._bytes - old._bytes;
        _changed.add(index);
      }
    }
    return MockImportItem._(
      draft,
      selected ? MockImportAction.update : MockImportAction.skip,
      current: old,
      proposed: proposed,
      position: index,
      skipReason: selected ? null : 'keep_local',
      scopeChanged: scopeChanged,
      timesChanged: old.times != limit,
      reactivates: reactivates,
      exceedsHits: exceeds,
      needsScopeConfirmation: selected && scopeChanged && !choice!.confirmScope,
      needsReactivationConfirmation:
          selected && reactivates && !choice!.confirmReactivation,
    );
  }

  /// 手建重复项只能另存。已选更新先就位，文件中的新项之间不互相默认关闭。
  MockImportItem _addition(MockRuleDraft draft) {
    final choice = choices[draft.key];
    final input = draft.definition;
    if (choice != null && !choice.selected) {
      return MockImportItem._(
        draft,
        MockImportAction.skip,
        skipReason: 'deselected',
      );
    }
    if (choice == null &&
        original.any(
          (r) =>
              r.externalKey == null &&
              _sameScope(r, input) &&
              _sameAction(r, input),
        )) {
      return MockImportItem._(
        draft,
        MockImportAction.skip,
        skipReason: 'manual_duplicate',
      );
    }
    var disabled = false;
    if (choice?.enabled == null && input.enabled) {
      for (var i = 0; i < original.length; i++) {
        final other = table[i];
        if (!_eligible(book, other) || !_overlaps(other, input)) continue;
        disabled = true;
        _watch(i);
      }
    }
    if (sequence >= 0x7ffffffffffffffe) {
      throw const MockPlanException._('id_exhausted', '规则标识序号已达上限');
    }
    final proposed = Rule._snapshot(
      input,
      id: 'rule-${++sequence}',
      externalKey: draft.key,
      scenario: draft.scenario,
      version: 1,
      enabled: choice?.enabled ?? (input.enabled && !disabled),
      hits: 0,
    );
    final position = table.length;
    _changed.add(position);
    table.add(proposed);
    bytes += proposed._bytes;
    return MockImportItem._(
      draft,
      MockImportAction.add,
      proposed: proposed,
      position: position,
      disabledByConflict: disabled,
    );
  }

  /// 只绑定会因后续命中改变余量或竞争情况的原项。
  void _watch(int index) {
    if (index < original.length && table[index].times != null) {
      counts[index] = original[index].hits;
    }
  }

  /// 只遍历涉及本批的组合，每对仅计算一次，保留列表较早者的同级优先权。
  void _findConflicts() {
    for (final i in _changed) {
      final a = table[i];
      if (!_eligible(book, a)) continue;
      for (var j = 0; j < table.length; j++) {
        if (i == j || j < i && _changed.contains(j)) continue;
        final b = table[j];
        if (!_eligible(book, b) || !_overlaps(a, b)) continue;
        _watch(i);
        _watch(j);
        conflictCount++;
        if (conflicts.length >= MockExchange.maxIssues) continue;
        final first =
            a.priority > b.priority || a.priority == b.priority && i < j;
        conflicts.add(first ? MockConflict._(a, b) : MockConflict._(b, a));
      }
    }
  }
}

/// 相同范围要求所有限制完全相同，不能只看是否有交集。
bool _sameScope(Rule a, Rule b) =>
    a.client == b.client &&
    a.method == b.method &&
    a.scheme == b.scheme &&
    a.host == b.host &&
    a.port == b.port &&
    a.path == b.path &&
    _sameJson(a.query, b.query);

/// 只比较用户定义，不比较本机标识、开关、版本或运行时计数。
bool _sameAction(Rule a, Rule b) =>
    a.kind == b.kind &&
    a.name == b.name &&
    a.priority == b.priority &&
    a.times == b.times &&
    a.statusCode == b.statusCode &&
    a.contentType == b.contentType &&
    a.error == b.error &&
    a.delay == b.delay &&
    _sameJson(a.body, b.body);

/// 按值比较冻结 JSON，忽略对象字段顺序，保留列表顺序及整数与双精度的区别。
bool _sameJson(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is num && b is num) return (a is int) == (b is int) && a == b;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.entries.every(
          (entry) =>
              b.containsKey(entry.key) && _sameJson(entry.value, b[entry.key]),
        );
  }
  return a == b;
}
