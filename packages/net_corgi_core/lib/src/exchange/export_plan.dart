part of '../rules/rules.dart';

/// 后台仅接收已过滤的冻结草稿，避免闭包连带传递规则表和宿主回调。
Future<Uint8List> _encodeInBackground(MockDocument document) => Isolate.run(
  () => const MockExchange().encode(document),
  debugName: 'NetCorgi export',
);

/// 仅作用于导出副本的键和目标补充项，不覆盖本机已有条件。
final class MockExportOptions {
  /// 缺少有效端口时必须提供 [port]，不自动猜测默认值。
  const MockExportOptions({
    this.key,
    this.client,
    this.method,
    this.scheme,
    this.host,
    this.port,
    this.path,
  });

  /// 手建规则的可编辑候选键，导入项始终沿用已有键。
  final String? key;

  /// 补充客户端范围。
  final String? client;

  /// 补充请求方法。
  final String? method;

  /// 补充协议。
  final String? scheme;

  /// 补充主机。
  final String? host;

  /// 补充具体有效端口。
  final int? port;

  /// 补充编码路径。
  final String? path;
}

/// 本机一条规则在本次导出中的处理方式。
enum MockExportState {
  /// 可加入文件。
  ready,

  /// 必要范围尚不完整，未补齐时跳过。
  needsScope,

  /// 隐私或表达能力限制，整项排除。
  excluded,

  /// 键非法或与其他项冲突，需编辑候选键或重新选择。
  invalidKey,
}

/// 导出预览行。未通过隐私或兼容性检查时不提供原规则。
final class MockExportItem {
  /// 仅保留安全类别及已通过检查的副本。
  const MockExportItem._(
    this.id,
    this.state, {
    this.draft,
    this.reason,
    this.missing = const {},
    this.keyEditable = false,
    this._duplicateKey,
  });

  /// 用于选择的本机标识，不写入文件。
  final String id;

  /// 导出决定。
  final MockExportState state;

  /// 可分享的只读副本，不含本机运行状态。
  final MockRuleDraft? draft;

  /// 排除、缺失或键冲突的安全原因类别。
  final String? reason;

  /// 仅列出需要用户补充的协议字段名。
  final Set<String> missing;

  /// 仅手建规则可以改候选键。
  final bool keyEditable;

  /// 键冲突时仅保留已通过检查的候选键，不提供可写入的草稿。
  final String? _duplicateKey;

  /// 已检查的外部键或重名候选，排除和未补齐时为空。
  String? get candidateKey => draft?.key ?? _duplicateKey;
}

/// 绑定规则表、选择和有限次使用情况的导出预览，实际交付前再次校验。
final class MockExportPlan {
  /// 固定本次选择，避免调用方修改集合后绕过预览。
  MockExportPlan._(
    this._book,
    this._generation,
    this.name,
    this._exchange,
    this._ids,
    this._options,
    this._unused,
    List<MockExportItem> items,
  ) : items = List.unmodifiable(items);

  /// 计划所属的唯一规则表。
  final RuleBook _book;

  /// 预览时的变更序号。
  final int _generation;

  /// 只有最近一份预览可交付。
  final Object _token = Object();

  /// 阻止隐私回调递归交付同一计划。
  bool _checking = false;

  /// 大文件预编码结果，只能经规则表最终复核后交付。
  Uint8List? _prepared;

  /// 交付时复核的隐私策略。
  final MockExchange _exchange;

  /// 本次勾选的本地标识，空值代表全部。
  final Set<String>? _ids;

  /// 按本地标识对应的补充项。
  final Map<String, MockExportOptions> _options;

  /// 若首次命中会改变文件开关，记录本机位置供交付前复核。
  final List<int> _unused;

  /// 经校验的展示名称，不作为本机路径。
  final String name;

  /// 按本机列表顺序排列的选择结果。
  final List<MockExportItem> items;

  /// 可写入的规则数量。
  int get readyCount =>
      items.where((item) => item.state == MockExportState.ready).length;

  /// 当前预览是否仍对应原始表和相同的有限次开关。
  bool get isCurrent =>
      _book._generation == _generation &&
      identical(_token, _book._exportToken) &&
      _unused.every((index) => _book._rules[index].hits == 0);

  /// 重新检查可见的最终副本，拒绝时立即释放已准备的文件。
  bool checkVisibility() {
    if (!isCurrent || _checking) return false;
    _checking = true;
    try {
      for (final item in items) {
        final rule = item.draft?.definition;
        if (rule != null &&
            _exchange.visibilityOf(rule) != MockRuleVisibility.allowed) {
          cancel();
          return false;
        }
      }
      return isCurrent;
    } finally {
      _checking = false;
    }
  }

  /// 通过检查的数量超过单份交换文件的条数上限。
  bool get tooManyRules => readyCount > MockExchange.maxRules;

  /// 条数满足要求且没有待处理的重复键或非法键。
  bool get canExport =>
      isCurrent &&
      readyCount > 0 &&
      !tooManyRules &&
      !items.any((item) => item.state == MockExportState.invalidKey);

  /// 移动端可在选址前异步准备大文件。小文件保留同步路径，避免启动开销。
  ///
  /// 预编码只检查 v1 格式与默认隐私约束，不消耗计划或交付字节。选址后仍需
  /// 调用 [MockExport.exportMocks] 按最新策略重新核对选择、开关和计数。
  Future<void> prepareLargeFile() async {
    if (_checking || !canExport) throw _stalePlan;
    if (_prepared != null) return;
    final drafts = [for (final item in items) ?item.draft];
    final size = drafts.fold<int>(
      0,
      (sum, draft) => sum + draft.definition._definitionBytes,
    );
    if (size < 512 * 1024) return;
    _checking = true;
    try {
      final bytes = await _encodeInBackground(
        MockDocument._(name, 'netcorgi', drafts),
      );
      if (!isCurrent) throw _stalePlan;
      _prepared = bytes;
    } finally {
      _checking = false;
    }
  }

  /// 取消当前计划，不清除之后创建的预览。
  void cancel() {
    _prepared = null;
    if (identical(_token, _book._exportToken)) _book._exportToken = null;
  }
}

/// 从当前规则表生成有界的 v1 交换文件。
extension MockExport on RuleBook {
  /// 按本机顺序预览 [ids] 指定的规则。重新预览将废弃上一次导出计划。
  MockExportPlan previewMockExport({
    required String name,
    Set<String>? ids,
    Map<String, MockExportOptions> options = const {},
    MockExchange exchange = const MockExchange(),
  }) {
    final previous = _exportToken;
    final plan = _buildExport(
      this,
      name,
      exchange,
      ids == null ? null : Set.unmodifiable(ids),
      Map.unmodifiable(options),
    );
    if (!identical(previous, _exportToken)) throw _stalePlan;
    _latestExport?.target?.cancel();
    _latestExport = WeakReference(plan);
    _exportToken = plan._token;
    return plan;
  }

  /// 在实际写文件或复制前调用。零项、键冲突、过期或超限时不交付字节。
  ///
  /// [clipboard] 为真时额外检查剪贴板上限，超过该上限可继续尝试文件方式。
  Uint8List exportMocks(MockExportPlan plan, {bool clipboard = false}) {
    if (!identical(this, plan._book) || !plan.isCurrent || plan._checking) {
      throw _stalePlan;
    }
    if (plan.tooManyRules) {
      throw const MockPlanException._('too_many_rules', '请选择至多 100 条可分享规则');
    }
    if (!plan.canExport) {
      throw const MockPlanException._('export_blocked', '请至少选择一条可分享规则并解决键冲突');
    }
    plan._checking = true;
    try {
      return _deliverExport(plan, clipboard);
    } on MockPlanException catch (error) {
      if (error.code == 'stale_plan') plan.cancel();
      rethrow;
    } on MockExchangeException {
      plan.cancel();
      rethrow;
    } finally {
      plan._checking = false;
    }
  }

  /// 以原选择重新过滤、编码和回验，仅在结果仍与预览相符时消费计划。
  Uint8List _deliverExport(MockExportPlan plan, bool clipboard) {
    final checked = _buildExport(
      this,
      plan.name,
      plan._exchange,
      plan._ids,
      plan._options,
    );
    if (!plan.isCurrent) throw _stalePlan;
    for (var index = 0; index < plan.items.length; index++) {
      final old = plan.items[index];
      final next = checked.items[index];
      if (old.state != next.state ||
          old.draft?.key != next.draft?.key ||
          old.draft?.enabled != next.draft?.enabled) {
        throw _stalePlan;
      }
    }
    // 规则定义已冻结。版本、选项、键及有限次开关复核相同才能复用预编码。
    final bytes =
        plan._prepared ??
        plan._exchange.encode(
          MockDocument._(plan.name, 'netcorgi', [
            for (final item in checked.items) ?item.draft,
          ]),
        );
    // 编码回验也会调用路径策略，返回字节前必须再次检查重入和首次命中。
    if (!plan.isCurrent) throw _stalePlan;
    if (clipboard && bytes.length > MockExchange.maxClipboardBytes) {
      throw const MockPlanException._(
        'clipboard_too_large',
        '内容超过 256 KiB，请改用文件',
      );
    }
    plan._prepared = null;
    _exportToken = null;
    return bytes;
  }
}
