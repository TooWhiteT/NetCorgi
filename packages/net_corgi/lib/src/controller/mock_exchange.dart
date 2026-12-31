part of 'controller.dart';

/// 后台只处理原始字节与 v1 标准校验，不传递控制器、宿主回调或存储句柄。
MockDocument _decodeInput(Uint8List bytes) =>
    const MockExchange().decode(bytes)..prepareStorage();

/// 内存提交和本批写入的反馈，独立于控制器后续的实时存储状态。
enum MockImportStatus {
  /// 无变更、取消、过期或校验受阻，未触发写入。
  notCommitted,

  /// 已提交到纯内存实例。
  memory,

  /// 已提交到内存，因旧库读取失败而禁写。
  unavailable,

  /// 本批已保存，还有更新的快照等待提交。
  saving,

  /// 本批对应的快照已经保存。
  saved,

  /// 内存已经生效，但本次保存失败。可通过控制器刷新最新快照。
  failed,
}

/// 一次导入操作的最终结果。只持有安全的数量、标识和错误分类。
final class MockImportOutcome {
  /// 由控制器在内存提交或本批写入结束后生成。
  const MockImportOutcome._(
    this.status, {
    this.result,
    this.reason,
    this.issues = const [],
  });

  /// 内存与持久化结果。
  final MockImportStatus status;

  /// 已应用的摘要，无变更时包含跳过和未变化的条数，失败时为空。
  final MockImportResult? result;

  /// 未提交的原因码，包括取消、无变化、过期、能力关闭与预检失败。
  final String? reason;

  /// 交付前复核输入失败时的安全明细。
  final List<MockExchangeIssue> issues;

  /// 是否发生了内存中的定义变更，保存失败不会回滚本批。
  bool get committed => status != MockImportStatus.notCommitted;

  /// 本批是否确认写入，队列中仍可能有更晚的变更。
  bool get batchSaved =>
      status == MockImportStatus.saved || status == MockImportStatus.saving;
}

/// 宿主与规则页共用的 Debug 交换入口，字节来源和最终写文件由调用方决定。
extension NetCorgiMockExchange on NetCorgiController {
  /// 打开文件选择器或剪贴板前可先检查本实例是否允许交换。
  bool get canExchangeMocks =>
      kDebugMode && active && !_disposed && config.enableMock;

  /// 从原始 UTF-8 [bytes] 建立预览，不改变规则。非法文件抛出 [MockExchangeException]。
  ///
  /// 异步选择文件时把选择前的代数传给 [expectedGeneration]。调整选择使用
  /// [MockImportPreview.revise]，避免重新读取文件或剪贴板。
  MockImportPreview previewMockImport(
    List<int> bytes, {
    Map<String, MockImportChoice> choices = const {},
    int? expectedGeneration,
  }) {
    final session = _ExchangeSession(this, expectedGeneration);
    _importRequest++;
    final exchange = MockExchange(privacy: config.privacy);
    return _previewDocument(session, exchange.decode(bytes), choices);
  }

  /// 规则页使用的大文件预览。超过剪贴板上限的 [bytes] 在移动端后台解析。
  ///
  /// 回到当前实例后重新核对 [expectedGeneration] 与 [cancelled]，再按本机隐私策略
  /// 校验整份文件，只有通过后才签发预览。取消不会使其他页面的计划失效。
  Future<MockImportPreview> previewMockImportAsync(
    Uint8List bytes, {
    int? expectedGeneration,
    bool Function()? cancelled,
  }) async {
    final session = _ExchangeSession(this, expectedGeneration);
    if (cancelled?.call() == true) throw StateError('已离开预览');
    if (bytes.length <= MockExchange.maxClipboardBytes ||
        bytes.length > MockExchange.maxBytes) {
      return previewMockImport(bytes, expectedGeneration: session.generation);
    }
    final request = ++_importRequest;
    final document = await compute(
      _decodeInput,
      bytes,
      debugLabel: 'NetCorgi JSON',
    );
    if (cancelled?.call() == true || request != _importRequest) {
      throw StateError('已离开或重新打开预览');
    }
    return _previewDocument(session, document, const {});
  }

  /// 将通过语法检查的文件交给同一套差异、隐私和整表预算检查。
  MockImportPreview _previewDocument(
    _ExchangeSession session,
    MockDocument document,
    Map<String, MockImportChoice> choices,
  ) {
    session.check();
    final plan = _engine!.book.previewMockImport(
      document,
      exchange: MockExchange(privacy: config.privacy),
      choices: choices,
      preflight: _persistence?.preflight,
    );
    return MockImportPreview._(session, plan);
  }

  /// 在首次等待前一次性提交 [preview]，随后只等待本批所属的写入。
  ///
  /// 写入失败时保留内存，使用 [NetCorgiController.flushRules] 刷新最新快照。
  /// 取消、过期和无变更均不得触发已有失败快照的重试。
  Future<MockImportOutcome> applyMockImport(MockImportPreview preview) async {
    if (!identical(preview._session.owner, this) ||
        preview._session.generation != generation) {
      return const MockImportOutcome._(
        MockImportStatus.notCommitted,
        reason: 'stale_plan',
      );
    }
    if (!canExchangeMocks) {
      return const MockImportOutcome._(
        MockImportStatus.notCommitted,
        reason: 'inactive',
      );
    }
    if (preview._cancelled) {
      return const MockImportOutcome._(
        MockImportStatus.notCommitted,
        reason: 'cancelled',
      );
    }
    final MockImportResult result;
    final persistence = _persistence;
    try {
      result = _engine!.book.applyMockImport(preview._plan);
    } on MockPlanException catch (error) {
      return MockImportOutcome._(
        MockImportStatus.notCommitted,
        reason: error.code,
      );
    } on MockExchangeException catch (error) {
      return MockImportOutcome._(
        MockImportStatus.notCommitted,
        reason: 'invalid_document',
        issues: error.issues,
      );
    }
    if (result.changes == 0) {
      return MockImportOutcome._(
        MockImportStatus.notCommitted,
        result: result,
        reason: 'no_changes',
      );
    }
    if (persistence == null) {
      return MockImportOutcome._(MockImportStatus.memory, result: result);
    }
    if (persistence.status == RuleStorageStatus.unavailable) {
      return MockImportOutcome._(MockImportStatus.unavailable, result: result);
    }
    // 规则表通知已同步入队。此处取得对应提交，后续命中不延长本次等待。
    final saved = await flushRules();
    final status = !saved
        ? MockImportStatus.failed
        : persistence.status == RuleStorageStatus.saving
        ? MockImportStatus.saving
        : MockImportStatus.saved;
    return MockImportOutcome._(status, result: result);
  }

  /// 按 [ids] 预览可分享副本，传入 [options] 修改候选键或补齐范围。
  MockExportPreview previewMockExport({
    required String name,
    Set<String>? ids,
    Map<String, MockExportOptions> options = const {},
    int? expectedGeneration,
  }) {
    final session = _ExchangeSession(this, expectedGeneration);
    final plan = _engine!.book.previewMockExport(
      name: name,
      ids: ids,
      options: options,
      exchange: MockExchange(privacy: config.privacy),
    );
    return MockExportPreview._(session, plan);
  }

  /// 交付前复核 [preview] 并返回 UTF-8 文件。指定 [clipboard] 时另限 256 KiB。
  Uint8List exportMocks(MockExportPreview preview, {bool clipboard = false}) {
    if (!identical(preview._session.owner, this) || !preview.isCurrent) {
      throw StateError('导出计划已失效，请重新预览');
    }
    final bytes = _engine!.book.exportMocks(
      preview._plan,
      clipboard: clipboard,
    );
    preview._session.check();
    return bytes;
  }
}
