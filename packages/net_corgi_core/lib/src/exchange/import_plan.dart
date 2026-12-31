part of '../rules/rules.dart';

/// 交换计划失效或尚未满足交付条件。错误不含输入和旧规则原文。
final class MockPlanException implements Exception {
  /// 固定错误码和安全说明。
  const MockPlanException._(this.code, this.message);

  /// 用于区分过期、未确认和无可导出内容等情况。
  final String code;

  /// 可直接展示的中文说明。
  final String message;

  /// 输出不含底层异常的错误摘要。
  @override
  String toString() => '$code · $message';
}

/// 计划已消费、已取消、来自另一实例或与当前状态不一致。
const _stalePlan = MockPlanException._('stale_plan', '计划已失效，请重新预览');

/// 对过滤后的整份候选存档进行同步容量预检。不应写入存储或改变规则表。
typedef MockImportPreflight = bool Function(RuleArchive archive);

/// 单条规则在本次确认后将执行的操作。
enum MockImportAction {
  /// 按文件顺序追加。
  add,

  /// 在本机原位置更新。
  update,

  /// 规范化定义相同，不写入。
  unchanged,

  /// 未勾选、保留手建项或禁止覆盖。
  skip,
}

/// 对一个外部键的完整选择。调整时仅替换显式传入的键。
final class MockImportChoice {
  /// 开关 [enabled] 只对新增生效，更新始终保持本机开关。
  const MockImportChoice({
    required this.selected,
    this.enabled,
    this.confirmScope = false,
    this.confirmReactivation = false,
  });

  /// 是否导入。明确勾选也可将与手建项相同的定义另存一条。
  final bool selected;

  /// 新增开关，空值使用文件和冲突策略的默认结果。
  final bool? enabled;

  /// 是否已核对并接受同键更新的匹配范围变化。
  final bool confirmScope;

  /// 是否接受耗尽规则恢复可用。
  final bool confirmReactivation;
}

/// 按文件顺序展示一条差异。敏感旧项只提供跳过原因。
final class MockImportItem {
  /// 冻结已通过隐私检查的输入、可展示旧值和拟提交结果。
  const MockImportItem._(
    this.draft,
    this.action, {
    this.current,
    this.proposed,
    this.position,
    this.skipReason,
    this.scopeChanged = false,
    this.timesChanged = false,
    this.reactivates = false,
    this.needsScopeConfirmation = false,
    this.needsReactivationConfirmation = false,
    this.exceedsHits = false,
    this.disabledByConflict = false,
  });

  /// 文件中的原始候选项，已按协议补齐默认值。
  final MockRuleDraft draft;

  /// 当前选择决定的实际操作。
  final MockImportAction action;

  /// 可安全比较的本机原定义，隐藏项和新增项为空。
  final Rule? current;

  /// 本批新增或原位更新的结果，沿用冻结正文。非法次数不会生成负余量快照。
  final Rule? proposed;

  /// 在拟提交表中的零基位置，追加项按文件顺序分配。
  final int? position;

  /// 跳过原因，包括保留本机、手建重复、隐私限制、动作不兼容或取消选择。
  final String? skipReason;

  /// 同键规则的目标或查询范围发生变化。
  final bool scopeChanged;

  /// 同键规则的总次数发生变化。
  final bool timesChanged;

  /// 新上限会使耗尽的规则恢复可用。
  final bool reactivates;

  /// 选中更新后仍需单独确认范围。
  final bool needsScopeConfirmation;

  /// 选中更新后仍需确认恢复可用。
  final bool needsReactivationConfirmation;

  /// 当前已用次数超过拟设上限，无法确认。
  final bool exceedsHits;

  /// 文件希望开启，但因与生效中的本机项竞争而默认关闭。
  final bool disabledByConflict;

  /// 文件与同键本机项的开关不同，此差异不会写入。
  bool get switchDiffers =>
      current != null && current!.enabled != draft.enabled;

  /// 单条更新仍需解决确认或次数问题。
  bool get blocked =>
      needsScopeConfirmation ||
      needsReactivationConfirmation ||
      action == MockImportAction.update && exceedsHits;
}

/// 两条规则仅在条件交集内竞争。标识用于定位表内位置，不公开本机内容。
final class MockConflict {
  /// 按优先级和同级顺序记录两条规则之间的先后关系。
  MockConflict._(Rule first, Rule second)
    : preferredId = first.id,
      preferredKind = first.kind,
      otherId = second.id,
      otherKind = second.kind;

  /// 这对规则中先匹配的本地标识，可能还有更高优先级的第三项。
  final String preferredId;

  /// 优先项动作，可能为严格模式禁止的改写。
  final RuleKind preferredKind;

  /// 另一项本地标识。
  final String otherId;

  /// 另一项的动作。
  final RuleKind otherKind;
}

/// 汇总互斥的四类操作，不重复计算冲突。
final class MockImportResult {
  /// 在通知前固定结果，避免订阅者重入后读取到下一次变更。
  MockImportResult._(List<MockImportItem> items, this.enabled)
    : added = items.where((e) => e.action == MockImportAction.add).length,
      updated = items.where((e) => e.action == MockImportAction.update).length,
      unchanged = items
          .where((e) => e.action == MockImportAction.unchanged)
          .length,
      skipped = items.where((e) => e.action == MockImportAction.skip).length,
      changedIds = List.unmodifiable([
        for (final item in items) ?item.proposed?.id,
      ]);

  /// 本次新增数。
  final int added;

  /// 本次更新数。
  final int updated;

  /// 无需写入的规则数。
  final int unchanged;

  /// 跳过数。
  final int skipped;

  /// 当前干预总开关，导入不会改变它。
  final bool enabled;

  /// 实际变更的本地标识，按文件中的相对顺序排列。
  final List<String> changedIds;

  /// 需要写入的规则数，为零时没有定义通知。
  int get changes => added + updated;
}

/// 一次性导入预览。只保存不可变输入和快照，不持有文件或字节流。
final class MockImportPlan {
  /// 以构造时的表、选择和计数依赖封存预览。
  MockImportPlan._(_ImportBuilder builder, this.conflictsConfirmed)
    : _book = builder.book,
      _generation = builder.generation,
      _document = builder.document,
      _exchange = builder.exchange,
      _choices = builder.choices,
      _preflight = builder.preflight,
      _table = builder.table,
      _counts = builder.counts,
      items = List.unmodifiable(builder.items),
      conflicts = List.unmodifiable(builder.conflicts),
      conflictCount = builder.conflictCount,
      bytes = builder.bytes,
      storageAccepted = builder.storageAccepted,
      summary = MockImportResult._(builder.items, builder.book.enabled);

  /// 所属规则表。
  final RuleBook _book;

  /// 建立计划时的定义与开关序号。
  final int _generation;

  /// 只能消费一次的预览凭证。
  final Object _token = Object();

  /// 阻止路径策略或预检回调在同一次检查中递归提交或修改本计划。
  bool _checking = false;

  /// 不随勾选变化而重新解析的输入。
  final MockDocument _document;

  /// 通过文件校验的展示名。
  String get name => _document.name;

  /// 文件声明的可选来源。
  String? get source => _document.source;

  /// 对所有可见新旧项复核动态策略，曾拒绝的凭证不得因策略放宽而恢复。
  bool checkVisibility() {
    if (!isCurrent || _checking) return false;
    _checking = true;
    try {
      for (final item in items) {
        if (_exchange.visibilityOf(item.draft.definition) !=
                MockRuleVisibility.allowed ||
            item.current != null &&
                _exchange.visibilityOf(item.current!) !=
                    MockRuleVisibility.allowed) {
          cancel();
          return false;
        }
      }
      return isCurrent;
    } finally {
      _checking = false;
    }
  }

  /// 本次交换使用的隐私策略。
  final MockExchange _exchange;

  /// 按稳定键记录的显式决定。
  final Map<String, MockImportChoice> _choices;

  /// 可选的持久化容量检查。
  final MockImportPreflight? _preflight;

  /// 仅供内部只读选择，不能直接交给展示层。
  final List<Rule> _table;

  /// 影响剩余次数和竞争关系的旧项计数，键为原列表位置。
  final Map<int, int> _counts;

  /// 文件顺序下的可展示差异。
  final List<MockImportItem> items;

  /// 包含开关状态和变更数量的预览摘要。
  final MockImportResult summary;

  /// 竞争关系明细，最多保留 [MockExchange.maxIssues] 对。
  final List<MockConflict> conflicts;

  /// 包含未列出明细的全部竞争对数。
  final int conflictCount;

  /// 是否明确接受当前选择产生的竞争关系。
  final bool conflictsConfirmed;

  /// 拟提交整表的规则数据预算。
  final int bytes;

  /// 持久化预检通过或未配置预检。
  final bool storageAccepted;

  /// 拟提交整表的条数，包括关闭与耗尽的规则。
  int get ruleCount => _table.length;

  /// 文件中可比较的已有规则与本机相对顺序是否不同。导入保持本机顺序。
  bool get orderDiffers {
    var previous = -1;
    for (final item in items) {
      if (item.current == null) continue;
      final index = item.position!;
      if (index < previous) return true;
      previous = index;
    }
    return false;
  }

  /// 条数是否超出本机限制。
  bool get tooManyRules => ruleCount > _book.maxRules;

  /// 字节数是否超出本机限制。
  bool get tooManyBytes => bytes > _book.maxBytes;

  /// 本机定义和本批依赖的计数是否仍与预览一致。
  bool get isCurrent =>
      _generation == _book._generation &&
      identical(_token, _book._importToken) &&
      _counts.entries.every((e) => _book._rules[e.key].hits == e.value);

  /// 所有已选项、竞争关系和容量是否允许提交，无变更时也可结束本次预览。
  bool get canApply =>
      isCurrent &&
      !tooManyRules &&
      !tooManyBytes &&
      storageAccepted &&
      !items.any((item) => item.blocked) &&
      (conflictCount == 0 || conflictsConfirmed);

  /// 更改部分键的选择并废弃旧计划，重新核对整表竞争关系。
  MockImportPlan revise(Map<String, MockImportChoice> changes) =>
      _reviseImport(this, changes, false);

  /// 确认本次预览的全部重叠，之后再调整勾选会撤销此确认。
  MockImportPlan confirmConflicts() => _reviseImport(this, const {}, true);

  /// 使用整张拟提交表演算一次请求，不产生通知和计数。
  RuleDecision preview(
    String client,
    String method,
    Uri uri, {
    bool strictMock = false,
    bool resume = false,
  }) {
    if (!isCurrent) throw _stalePlan;
    // 未参与本批竞争的有限次规则可能已经耗尽。查询这类地址时读取其最新快照。
    final current = _book._rules;
    final table = List<Rule>.generate(_table.length, (index) {
      final rule = _table[index];
      if (index < current.length && current[index].version == rule.version) {
        return current[index];
      }
      return rule;
    }, growable: false);
    return _preview(
      _book,
      table,
      client,
      method,
      uri,
      strictMock,
      summary.enabled || resume,
    );
  }

  /// 放弃当前计划，不影响后续创建的新计划。
  void cancel() {
    if (identical(_token, _book._importToken)) _book._importToken = null;
  }
}
