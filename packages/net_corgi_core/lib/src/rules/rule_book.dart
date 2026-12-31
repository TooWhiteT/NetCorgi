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

  /// 保持面板排序的内部列表。批量提交时一次替换整张表。
  List<Rule> _rules = [];

  /// 定义、顺序或开关变化后递增，独立于存档缓存和请求计数。
  int _generation = 0;

  /// 仅用于发现同步校验回调中的重入命中，预览等待期间的命中另行合并。
  int _hitRevision = 0;

  /// 可用的最近一次导入预览凭证，不持有文件和正文。
  Object? _importToken;

  /// 可用的最近一次导出预览凭证。
  Object? _exportToken;

  /// 不延长导出计划生命周期，仅用于在策略变更时释放预编码字节。
  WeakReference<MockExportPlan>? _latestExport;

  /// 宿主策略发生变化时同步撤销所有交换凭证，不影响请求、计数或存档。
  void invalidateMockPreviews() {
    _checkedPrivacy = null;
    _latestExport?.target?.cancel();
    _latestExport = null;
    // 使用新标识，使隐私回调内的重入也能使正在构造的预览失效。
    _importToken = Object();
    _exportToken = Object();
  }

  /// 返回不可修改的当前规则快照。
  List<Rule> get rules => List.unmodifiable(_rules);

  /// 当前占用的规则数据量。
  int _bytes = 0;

  /// 只增不减的本地标识序号，清空后也不复用。
  int _sequence = 0;

  /// 只有规则定义或排序变化时才更换标记，命中不需要重新编码正文。
  Object _revision = Object();

  /// 恢复时读到的内部格式下限。过滤后没有导入项也保留原存档版本。
  int _restoredFormat = 1;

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
      minimumFormat: _restoredFormat,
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
    _restoredFormat = archive.format;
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

  /// 将 [rule] 追加到列表末尾，分配新标识、清除导入身份并重置计数。
  Rule add(Rule rule) {
    if (_rules.length >= maxRules) throw StateError('规则条数达到上限');
    _checkBytes(_bytes + rule._definitionBytes);
    final registered = Rule._snapshot(
      rule,
      id: 'rule-${++_sequence}',
      version: 1,
      enabled: rule.enabled,
      hits: 0,
    );
    _rules.add(registered);
    _bytes += registered._bytes;
    _notify();
    return registered;
  }

  /// 用 [rule] 更新 [id] 的动作与条件，重置次数，保留原位置、开关和导入身份。
  Rule replace(String id, Rule rule) {
    final index = _index(id);
    final previous = _rules[index];
    final updated = Rule._snapshot(
      rule,
      id: id,
      externalKey: previous.externalKey,
      scenario: previous.scenario,
      version: previous.version + 1,
      enabled: previous.enabled,
      hits: 0,
    );
    final nextBytes = _bytes - previous._bytes + updated._bytes;
    _checkBytes(nextBytes);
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
    if (_rules.isEmpty) {
      // 释放空实例时也不能让待确认的新增计划继续提交。
      _generation++;
      return;
    }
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
      externalKey: previous.externalKey,
      scenario: previous.scenario,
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

  /// 在当前表只读预览，使用 [resume] 可查看恢复总开关后的去向。
  RuleDecision preview(
    String client,
    String method,
    Uri uri, {
    bool strictMock = false,
    bool resume = false,
  }) => _preview(
    this,
    _rules,
    client,
    method,
    uri,
    strictMock,
    enabled || resume,
  );

  /// 按优先级和列表顺序选中一条规则，并返回已扣次的不可变快照。
  Rule? select(String client, String method, Uri uri) {
    if (!enabled || _rules.isEmpty) return null;
    final best = _winner(this, _rules, client, method, uri);
    if (best == -1) return null;
    final winner = _rules[best];
    final selected = Rule._snapshot(
      winner,
      id: winner.id,
      externalKey: winner.externalKey,
      scenario: winner.scenario,
      version: winner.version,
      enabled: true,
      hits: winner.hits + 1,
    );
    // 先更新表再发出通知，监听者即使同步重入也不能再次占用同一次机会。
    _rules[best] = selected;
    _hitRevision++;
    _notify(definitionsChanged: false, hitOnly: true);
    return selected;
  }

  /// 状态已提交后才通知订阅者，展示故障不能把已命中的模拟变成真实请求。
  void _notify({bool definitionsChanged = true, bool hitOnly = false}) {
    if (!hitOnly) _generation++;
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
