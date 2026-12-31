import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'review_builder.dart';
import 'import_item.dart';
import 'import_summary.dart';
import 'messages.dart';

/// 文件与剪贴板共用的一次性预览。返回只释放未提交的计划。
final class ImportPage extends StatefulWidget {
  /// 由操作入口传入同一代的 [owner] 与 [initial]。
  const ImportPage({super.key, required this.owner, required this.initial});

  /// 当前检查器。
  final NetCorgiController owner;

  /// 文件首次校验的计划。
  final MockImportPreview initial;

  /// 每个页面独立管理选择。
  @override
  State<ImportPage> createState() => _ImportPageState();
}

/// 只接受当前界面展示的计划，提交后保留控制器的写入队列。
final class _ImportPageState extends State<ImportPage> {
  /// 页面最后一次确认的选择。
  late MockImportPreview _plan = widget.initial;

  /// 防止同一帧内重复触发确认。
  bool _busy = false;

  /// 保存期间被其他路由遮挡的结果。离开页面后丢弃。
  MockImportOutcome? _pending;

  /// 原路由属于打开页面时的控制器代数。
  late final int _generation;

  /// 在异步保存前固定实例代数。
  @override
  void initState() {
    super.initState();
    _generation = widget.owner.generation;
  }

  /// 在本页重新可见的帧末交付一次结果，不弹出宿主后来打开的页面。
  void _finish() {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    final outcome = _pending;
    if (outcome == null) return;
    _pending = null;
    if (widget.owner.generation == _generation &&
        widget.owner.canExchangeMocks) {
      Navigator.pop(context, outcome);
    }
  }

  /// 展开正文前复核策略，失效时同一帧撤下整个预览。
  void _inspect() {
    if (!_plan.checkVisibility() && mounted) setState(() {});
  }

  /// 提交或复核时才发现的问题。
  String? _error;

  /// 离开页面后旧凭证不再有效。
  @override
  void dispose() {
    _plan.cancel();
    super.dispose();
  }

  /// 只更新明确调整的一项，或确认本次竞争列表。
  void _revise([String? key, MockImportChoice? choice]) {
    if (_busy || !_plan.checkVisibility()) {
      if (!_busy) setState(() {});
      return;
    }
    try {
      final next = key == null
          ? _plan.confirmConflicts()
          : _plan.revise({key: choice!});
      setState(() {
        _plan = next;
        _error = null;
      });
    } catch (error) {
      setState(() => _error = exchangeError(context, error));
    }
  }

  /// 提交后可以关闭页面。迟到的结果不得关闭宿主的新路由。
  Future<void> _apply() async {
    if (_busy || !_plan.canApply) return;
    setState(() => _busy = true);
    final outcome = await widget.owner.applyMockImport(_plan);
    if (!mounted) return;
    if (outcome.committed || outcome.reason == 'no_changes') {
      setState(() {
        _busy = false;
        _pending = outcome;
      });
      _finish();
      return;
    }
    setState(() {
      _busy = false;
      _error = outcome.issues.isEmpty
          ? context.nc(
              '提交条件已变化，请返回重新预览。',
              'Import conditions changed. Go back and review again.',
            )
          : outcome.issues.first.toString();
    });
  }

  /// 分页构建可见行，固定底部操作，不让正文或大字体遮挡确认。
  @override
  Widget build(BuildContext context) => ReviewBuilder(
    listenable: widget.owner,
    builder: (context, _) {
      if (ModalRoute.isCurrentOf(context) == true && _pending != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
      }
      final current = !_busy && _plan.checkVisibility();
      final count = _plan.summary.changes;
      return Scaffold(
        appBar: AppBar(title: Text(context.nc('导入预览', 'Review import'))),
        body: SafeArea(
          child: _busy
              ? Center(
                  child: Text(context.nc('已提交，正在保存…', 'Submitted. Saving…')),
                )
              : !current
              ? Center(child: Text(expiredMessage(context)))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _plan.items.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return ImportSummary(
                        plan: _plan,
                        owner: widget.owner,
                        confirm: _revise,
                      );
                    }
                    final item = _plan.items[index - 1];
                    return ImportItem(
                      item: item,
                      inspect: _inspect,
                      revise: (choice) => _revise(item.draft.key, choice),
                    );
                  },
                ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              OverflowBar(
                spacing: 12,
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('mock-cancel'),
                    onPressed: () => Navigator.maybePop(context),
                    child: Text(
                      _busy
                          ? context.nc('关闭', 'Close')
                          : context.nc('取消', 'Cancel'),
                    ),
                  ),
                  if (!_busy && current)
                    FilledButton(
                      key: const Key('mock-apply'),
                      onPressed: _plan.canApply ? _apply : null,
                      child: Text(
                        count == 0
                            ? context.nc('完成', 'Done')
                            : context.nc('导入 $count 项', 'Import $count'),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
