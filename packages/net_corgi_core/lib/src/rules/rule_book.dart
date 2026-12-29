part of 'rules.dart';

/// 每个检查器独立持有的有界规则表。匹配与占用次数在一次同步调用内完成。
final class RuleBook {
  /// 限制规则条数和数据预算。[onChanged] 在成功变更后同步调用。
  RuleBook({
    this.maxRules = 100,
    this.maxBytes = 4 * 1024 * 1024,
    this.enableMock = true,
    this.enableRewrite = true,
    this.onChanged,
  }) {
    if (maxRules < 0 || maxBytes < 0) throw ArgumentError('规则容量不能为负数');
  }

  /// 最大规则条数。
  final int maxRules;

  /// 所有规则的合成正文与匹配条件的合计字节预算。
  final int maxBytes;

  /// 是否允许模拟 HTTP 结果和网络错误。
  final bool enableMock;

  /// 是否允许真实响应改写。
  final bool enableRewrite;

  /// 列表、总开关或命中次数发生变化时的通知。
  final void Function()? onChanged;

  /// 保持面板排序的内部列表。
  final List<Rule> _rules = [];

  /// 返回不可修改的当前规则快照。
  List<Rule> get rules => List.unmodifiable(_rules);

  /// 当前占用的规则数据量。
  int _bytes = 0;

  /// 只增不减的本地标识序号，清空后也不复用。
  int _sequence = 0;

  /// 只有规则定义或排序变化时才更换标记，命中不需要重新编码正文。
  Object _revision = Object();

  /// 同一批定义和隐私设置只扫描一次可能很大的合成正文。
  PrivacyConfig? _checkedPrivacy;

  /// 只能留在当前会话的规则标识。
  final Set<String> _transient = {};

  /// 生成不含回调、敏感键或遮蔽标记的只读快照，复用已冻结的正文。
  RuleArchive archive({PrivacyConfig privacy = const PrivacyConfig()}) {
    if (!identical(privacy, _checkedPrivacy)) {
      _transient.clear();
      for (final rule in _rules) {
        if (!_canStore(rule, privacy)) _transient.add(rule.id);
      }
      _checkedPrivacy = privacy;
      _revision = Object();
    }
    return RuleArchive._(
      _sequence,
      enabled,
      List.unmodifiable(_rules.where((rule) => !_transient.contains(rule.id))),
      _revision,
    );
  }

  /// 仅在全新实例启动时恢复。先校验整份预算，返回因当前隐私策略移除的条数。
  int restore(
    RuleArchive archive, {
    PrivacyConfig privacy = const PrivacyConfig(),
  }) {
    if (_sequence != 0 || _rules.isNotEmpty) throw StateError('只能向新规则表恢复');
    if (archive.rules.length > maxRules) throw StateError('规则条数达到上限');
    final accepted = archive.rules
        .where((rule) => _canStore(rule, privacy))
        .toList();
    final bytes = accepted.fold<int>(0, (total, rule) => total + rule._bytes);
    _checkBytes(bytes);
    _bytes = bytes;
    _sequence = archive.sequence;
    _enabled = archive.enabled;
    _rules.addAll(accepted);
    _checkedPrivacy = privacy;
    _transient.clear();
    _revision = accepted.length == archive.rules.length
        ? archive.revision
        : Object();
    _notify(definitionsChanged: false);
    return archive.rules.length - accepted.length;
  }

  /// 当前干预开关，不覆盖各项能力配置。
  bool _enabled = true;

  /// 是否允许匹配规则。
  bool get enabled => _enabled;

  /// 设置总开关，保留所有规则和剩余次数。
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _notify(definitionsChanged: false);
  }

  /// 将 [rule] 追加到列表末尾，分配新标识并重置计数。
  Rule add(Rule rule) {
    if (_rules.length >= maxRules) throw StateError('规则条数达到上限');
    _checkBytes(_bytes + rule._bytes);
    final registered = Rule._snapshot(
      rule,
      id: 'rule-${++_sequence}',
      version: 1,
      enabled: rule.enabled,
      hits: 0,
    );
    _rules.add(registered);
    _bytes += rule._bytes;
    _notify();
    return registered;
  }

  /// 用 [rule] 更新 [id] 的动作与条件，重新计算生效次数，保持原位置和开关。
  Rule replace(String id, Rule rule) {
    final index = _index(id);
    final previous = _rules[index];
    final nextBytes = _bytes - previous._bytes + rule._bytes;
    _checkBytes(nextBytes);
    final updated = Rule._snapshot(
      rule,
      id: id,
      version: previous.version + 1,
      enabled: previous.enabled,
      hits: 0,
    );
    _rules[index] = updated;
    _bytes = nextBytes;
    _notify();
    return updated;
  }

  /// 复制 [id] 为独立规则，重新开始计数。
  Rule duplicate(String id) => add(_rules[_index(id)]);

  /// 删除 [id] 并释放其数据预算。
  void remove(String id) {
    _bytes -= _rules.removeAt(_index(id))._bytes;
    _notify();
  }

  /// 移除全部规则，已获取快照的请求仍按其选定版本执行。
  void clear() {
    if (_rules.isEmpty) return;
    _rules.clear();
    _bytes = 0;
    _notify();
  }

  /// 更改 [id] 的启用状态，保留已占用的次数。
  void setEnabled(String id, bool enabled) {
    final index = _index(id);
    final previous = _rules[index];
    if (previous.enabled == enabled) return;
    _rules[index] = Rule._snapshot(
      previous,
      id: id,
      version: previous.version + 1,
      enabled: enabled,
      hits: previous.hits,
    );
    _notify();
  }

  /// 将 [from] 的规则移动到结果列表的 [to] 下标，优先级不变。
  void move(int from, int to) {
    RangeError.checkValidIndex(from, _rules, 'from');
    RangeError.checkValidIndex(to, _rules, 'to');
    if (from == to) return;
    _rules.insert(to, _rules.removeAt(from));
    _notify();
  }

  /// 按优先级和列表顺序选中一条规则，并返回已扣次的不可变快照。
  Rule? select(String client, String method, Uri uri) {
    if (!enabled || _rules.isEmpty) return null;
    final verb = method.toUpperCase();
    var best = -1;
    for (var index = 0; index < _rules.length; index++) {
      final rule = _rules[index];
      if (best >= 0 && rule.priority <= _rules[best].priority) continue;
      if (!rule.enabled || rule.remaining == 0) continue;
      if (rule.kind == RuleKind.rewrite ? !enableRewrite : !enableMock) {
        continue;
      }
      if (_matches(rule, client, verb, uri)) best = index;
    }
    if (best == -1) return null;
    final winner = _rules[best];
    final selected = Rule._snapshot(
      winner,
      id: winner.id,
      version: winner.version,
      enabled: true,
      hits: winner.hits + 1,
    );
    // 先更新表再发出通知，监听者即使同步重入也不能再次占用同一次机会。
    _rules[best] = selected;
    _notify(definitionsChanged: false);
    return selected;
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
        final values = uri.queryParametersAll[entry.key];
        if (values == null || values.length != entry.value.length) return false;
        for (var i = 0; i < values.length; i++) {
          if (values[i] != entry.value[i]) return false;
        }
      }
    } on FormatException {
      // 非法编码的 Query 不能匹配带值条件，其他通用规则仍可参与选择。
      return false;
    }
    return true;
  }

  /// 状态已提交后才通知订阅者，展示故障不能把已命中的模拟变成真实请求。
  void _notify({bool definitionsChanged = true}) {
    if (definitionsChanged) _checkedPrivacy = null;
    try {
      onChanged?.call();
    } catch (_) {
      // 订阅者无权改变执行分支，此处也不能把外部异常写进规则或历史。
    }
  }

  /// 查找规则位置，拒绝对已删除规则的修改。
  int _index(String id) {
    final index = _rules.indexWhere((rule) => rule.id == id);
    if (index < 0) throw StateError('规则已不存在');
    return index;
  }

  /// 提交变更前一次性检查规则总量。
  void _checkBytes(int bytes) {
    if (bytes > maxBytes) throw StateError('规则数据量超过上限');
  }
}
