part of 'controller.dart';

/// 规则页展示的存储状态，不暴露平台异常和规则原文。
enum RuleStorageStatus {
  /// 当前实例只使用内存。
  memory,

  /// 所有可持久化规则已经提交。
  saved,

  /// 正在提交最新一批变更。
  saving,

  /// 上次读取失败，本次会话不覆盖旧存档。
  unavailable,

  /// 写入失败，下次变更或主动刷新时重试。
  failed,
}

/// 持久化只观察规则表，最多保留一份在写快照和一份最新快照。
final class _RulePersistence {
  /// 接管一个专用存储，状态变化通过 [signal] 合并到下一帧。
  _RulePersistence(this.storage, this.signal);

  /// 专属于当前检查器的存储。
  final RuleStorage storage;

  /// 仅在允许写入且存储声明限额时提供导入预检，读取失败的会话只改内存。
  MockImportPreflight? get preflight {
    if (status == RuleStorageStatus.unavailable) return null;
    final target = storage;
    return target is RuleStoragePreflight ? target.canStore : null;
  }

  /// 状态变化时通知规则页。
  final void Function() signal;

  /// 最后一次操作的公开状态。
  RuleStorageStatus status = RuleStorageStatus.saved;

  /// 最近一次筛选后的不可变快照，重新启用时复用。
  RuleArchive? latest;

  /// 含不可序列化或敏感字段的规则数。
  int transientCount = 0;

  /// 串行写入期间新到的快照会替换尚未提交的旧快照。
  RuleArchive? _queued;

  /// 正在执行的一轮写入。
  Future<void>? _writing;

  /// 同批等待者共用一次确认，避免新请求连续到来时阻塞已提交的有限次请求。
  Completer<bool>? _queuedCommit;

  /// 正在写入的批次，不保留更早的提交或正文。
  Completer<bool>? _currentCommit;

  /// 首次读取失败时保留原文件，禁止新建的空表覆盖它。
  Future<void> load(RuleBook book, PrivacyConfig privacy) async {
    try {
      final archive = await storage.read();
      if (archive == null) return;
      final removed = book.restore(archive, privacy: privacy);
      latest = book.archive(privacy: privacy);
      if (removed > 0) {
        _enqueue(latest!);
        await flush();
      }
    } catch (_) {
      status = RuleStorageStatus.unavailable;
    }
  }

  /// 同步取得已扣次的快照，后续释放引擎不会清空这份数据。
  void changed(RuleBook book, PrivacyConfig privacy) {
    if (status == RuleStorageStatus.unavailable) return;
    latest = book.archive(privacy: privacy);
    transientCount = book.rules.length - latest!.rules.length;
    _enqueue(latest!);
  }

  /// 同一同步调用栈中的连续变动只写最后一次。
  void _enqueue(RuleArchive snapshot) {
    status = RuleStorageStatus.saving;
    _queued = snapshot;
    _queuedCommit ??= Completer<bool>();
    _writing ??= Future.microtask(_drain);
  }

  /// 一份快照完成后再写下一份，防止较慢的旧结果覆盖新计数。
  Future<void> _drain() async {
    while (_queued != null) {
      final archive = _queued!;
      _queued = null;
      final commit = _currentCommit = _queuedCommit!;
      _queuedCommit = null;
      var saved = false;
      try {
        await storage.write(archive);
        saved = true;
      } catch (_) {
        // 状态和返回值只报告结果，不暴露存储异常中的原始值。
      }
      commit.complete(saved);
      _currentCommit = null;
      if (_queued == null) {
        status = saved ? RuleStorageStatus.saved : RuleStorageStatus.failed;
      }
    }
    _writing = null;
    signal();
  }

  /// 等待正在进行的提交。失败后显式调用允许重试一次。
  Future<bool> flush() async {
    if (status == RuleStorageStatus.failed && latest != null) _enqueue(latest!);
    final commit = _queuedCommit ?? _currentCommit;
    return commit == null ? status == RuleStorageStatus.saved : commit.future;
  }

  /// 先结束所有旧写入，再决定保留还是删除文件。撤回时清理失败会返回假。
  Future<bool> close({required bool clear}) async {
    var success = true;
    try {
      if (clear) {
        _queued = null;
        _queuedCommit?.complete(false);
        _queuedCommit = null;
        await _writing;
        await storage.clear();
      } else {
        success = await flush();
      }
    } catch (_) {
      success = false;
    } finally {
      latest = null;
      try {
        await storage.close();
      } catch (_) {
        success = false;
      }
    }
    return success;
  }
}
