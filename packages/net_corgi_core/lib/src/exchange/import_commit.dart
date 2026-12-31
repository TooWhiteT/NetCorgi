part of '../rules/rules.dart';

/// 在既有规则表上预览和提交一份已通过 v1 校验的文件。
extension MockImport on RuleBook {
  /// 预览 [document]，按 [exchange] 复核内容。后续调整请用 [MockImportPlan.revise]。
  ///
  /// [preflight] 只检查可保存快照的容量。新预览会使本表的旧导入计划失效。
  MockImportPlan previewMockImport(
    MockDocument document, {
    MockExchange exchange = const MockExchange(),
    Map<String, MockImportChoice> choices = const {},
    MockImportPreflight? preflight,
  }) {
    final previous = _importToken;
    final builder = _ImportBuilder(
      this,
      document,
      exchange,
      Map.unmodifiable(choices),
      preflight,
    )..build();
    if (!identical(previous, _importToken)) throw _stalePlan;
    final plan = MockImportPlan._(builder, false);
    _importToken = plan._token;
    return plan;
  }

  /// 同步执行一次确认。复核失败时不分配标识、不写入也不通知。
  MockImportResult applyMockImport(MockImportPlan plan) {
    if (!identical(plan._book, this) || !plan.isCurrent) throw _stalePlan;
    if (!plan.canApply) throw _blockedImport;

    // 等待用户期间仍可能有请求命中。用最新快照重新计算，保留无关命中。
    final builder = _rebuildImport(plan, plan._choices);
    final checked = MockImportPlan._(builder, plan.conflictsConfirmed);
    _verifyDecisions(plan, checked);
    if (checked.tooManyBytes ||
        checked.tooManyRules ||
        !checked.storageAccepted ||
        checked.items.any((item) => item.blocked)) {
      throw _blockedImport;
    }
    final result = checked.summary;
    // 此处至更新整表之间不调用外部逻辑。通知之前已消费凭证并发布全部状态。
    if (!plan.isCurrent) throw _stalePlan;
    _importToken = null;
    if (result.changes != 0) {
      _rules = builder.table;
      _sequence = builder.sequence;
      _bytes = builder.bytes;
      _notify();
    }
    return result;
  }
}

/// 先解决容量、剩余次数与确认要求，再提交同一批选择。
const _blockedImport = MockPlanException._(
  'import_blocked',
  '请检查容量、次数与尚未确认的冲突',
);

/// 重新生成候选表。隐私和容量回调完成后再核对原计划，防止同步重入。
_ImportBuilder _rebuildImport(
  MockImportPlan plan,
  Map<String, MockImportChoice> choices,
) {
  if (!plan.isCurrent || plan._checking) throw _stalePlan;
  plan._checking = true;
  try {
    final builder = _ImportBuilder(
      plan._book,
      plan._document,
      plan._exchange,
      choices,
      plan._preflight,
    )..build();
    if (!plan.isCurrent) throw _stalePlan;
    return builder;
  } on MockExchangeException {
    plan.cancel();
    rethrow;
  } finally {
    plan._checking = false;
  }
}

/// 同一份选择只允许合并不影响决定的命中。隐私变化导致跳过时不得缩小提交范围。
void _verifyDecisions(MockImportPlan old, MockImportPlan next) {
  if (old.conflictCount != next.conflictCount) throw _stalePlan;
  for (var i = 0; i < old.items.length; i++) {
    final before = old.items[i];
    final after = next.items[i];
    if (before.action != after.action ||
        before.skipReason != after.skipReason ||
        before.proposed?.enabled != after.proposed?.enabled ||
        before.disabledByConflict != after.disabledByConflict) {
      old.cancel();
      throw _stalePlan;
    }
  }
}

/// 更换选择后签发新凭证，只有未调整选择时才可确认原有竞争关系。
MockImportPlan _reviseImport(
  MockImportPlan plan,
  Map<String, MockImportChoice> changes,
  bool confirm,
) {
  final choices = Map<String, MockImportChoice>.unmodifiable({
    ...plan._choices,
    ...changes,
  });
  final builder = _rebuildImport(plan, choices);
  final next = MockImportPlan._(builder, confirm);
  if (confirm) _verifyDecisions(plan, next);
  plan._book._importToken = next._token;
  return next;
}
