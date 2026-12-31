part of 'controller.dart';

/// 一次交换绑定的控制器及代数，防止异步选文件和隐私回调期间实例被重建。
final class _ExchangeSession {
  /// 开始时先核对 [expectedGeneration]，再允许解析文件或读取规则。
  _ExchangeSession(this.owner, int? expectedGeneration)
    : generation = expectedGeneration ?? owner.generation {
    check();
  }

  /// 发起本次操作的实例。
  final NetCorgiController owner;

  /// 本次选择对应的生命周期。
  final int generation;

  /// 仅同一代、仍启用 Mock 能力的 Debug 实例可以继续。
  bool get active => generation == owner.generation && owner.canExchangeMocks;

  /// 在可能触发用户回调的操作前后核对生命周期。
  void check() {
    if (!active) throw StateError('当前实例不可交换 Mock 或已重建');
  }
}

/// 仅可提交到来源控制器的导入预览。修改选项返回新对象，旧对象立即失效。
final class MockImportPreview {
  /// 在核心预览创建后再次检查实例是否已被回调停用。
  MockImportPreview._(this._session, this._plan) {
    _session.check();
  }

  /// 所属控制器与实例代数。
  final _ExchangeSession _session;

  /// 只有本次校验建立的计划可以交回控制器。
  final MockImportPlan _plan;

  /// 区分主动取消和因其他变更而失效。
  bool _cancelled = false;

  /// 当前文件展示名，不能作为输出路径。
  String get name => _plan.name;

  /// 当前文件的可选来源标签。
  String? get source => _plan.source;

  /// 查看差异前重查仍可展示的所有定义。
  bool checkVisibility() => _session.active && _plan.checkVisibility();

  /// 逐项差异及未确认的问题。
  List<MockImportItem> get items => _plan.items;

  /// 实际勾选的增量及本机总开关。
  MockImportResult get summary => _plan.summary;

  /// 只包含可安全展示信息的有界竞争对。
  List<MockConflict> get conflicts => _plan.conflicts;

  /// 含未展示明细在内的竞争对数量。
  int get conflictCount => _plan.conflictCount;

  /// 是否已接受当前竞争关系。
  bool get conflictsConfirmed => _plan.conflictsConfirmed;

  /// 文件与本机已有项的相对顺序是否有差异。
  bool get orderDiffers => _plan.orderDiffers;

  /// 提交后的整表条数。
  int get ruleCount => _plan.ruleCount;

  /// 提交后的内存预算占用。
  int get bytes => _plan.bytes;

  /// 本机条数限制是否不足。
  bool get tooManyRules => _plan.tooManyRules;

  /// 本机字节限制是否不足。
  bool get tooManyBytes => _plan.tooManyBytes;

  /// 可保存的整份快照是否通过预检，未配置预检时为真。
  bool get storageAccepted => _plan.storageAccepted;

  /// 控制器、规则表、计数依赖和选择是否仍有效。
  bool get isCurrent => _session.active && _plan.isCurrent;

  /// 是否可以提交或结束无变更预览。
  bool get canApply => _session.active && _plan.canApply;

  /// 每次只替换 [changes] 中的逐键选择，不重新读取源文件。
  MockImportPreview revise(Map<String, MockImportChoice> changes) {
    _session.check();
    return MockImportPreview._(_session, _plan.revise(changes));
  }

  /// 确认当前重叠项。之后修改选择会要求重新确认。
  MockImportPreview confirmConflicts() {
    _session.check();
    return MockImportPreview._(_session, _plan.confirmConflicts());
  }

  /// 按实例的严格模式预演 [request]，不产生请求、计次或历史。
  RuleDecision preview(NetRequest request, {bool resume = false}) {
    _session.check();
    return _plan.preview(
      request.client,
      request.method,
      request.uri,
      strictMock: _session.owner.config.strictMock,
      resume: resume,
    );
  }

  /// 取消预览，不改变规则或保存队列。
  void cancel() {
    if (isCurrent) _cancelled = true;
    _plan.cancel();
  }
}

/// 控制器生成的有界导出预览，仅暴露可分享副本和安全原因。
final class MockExportPreview {
  /// 操作完成后复核代数，禁止向新会话返回旧规则。
  MockExportPreview._(this._session, this._plan) {
    _session.check();
  }

  /// 来源实例与代数。
  final _ExchangeSession _session;

  /// 已应用当前隐私策略的核心导出选择。
  final MockExportPlan _plan;

  /// 展示名称，不是文件路径。
  String get name => _plan.name;

  /// 按本机顺序排列的安全副本及排除项。
  List<MockExportItem> get items => _plan.items;

  /// 通过过滤的规则数。
  int get readyCount => _plan.readyCount;

  /// 展示前再次检查可见的导出副本。
  bool checkVisibility() => _session.active && _plan.checkVisibility();

  /// 可分享规则是否超过交换文件上限。
  bool get tooManyRules => _plan.tooManyRules;

  /// 定义、选择和影响开关的使用次数是否未变。
  bool get isCurrent => _session.active && _plan.isCurrent;

  /// 是否存在可导出的有效选择，交付时还须复核字节与隐私。
  bool get canExport => _session.active && _plan.canExport;

  /// 选址前在后台准备大文件，交付时仍由控制器同步复核。
  Future<void> prepareLargeFile() async {
    _session.check();
    await _plan.prepareLargeFile();
    _session.check();
  }

  /// 取消当前预览，旧对象不能取消其他选择。
  void cancel() => _plan.cancel();
}
