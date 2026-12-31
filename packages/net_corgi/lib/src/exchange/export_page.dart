import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'review_builder.dart';
import 'export_item.dart';
import 'export_options.dart';
import 'messages.dart';
import 'transfer.dart';

/// 保存位置确定后才向控制器索取最终字节。
final class ExportPage extends StatefulWidget {
  /// 打开页面前绑定 [owner] 的 [generation]。
  const ExportPage({super.key, required this.owner, required this.generation});

  /// 所属检查器。
  final NetCorgiController owner;

  /// 列表发起操作时的代数。
  final int generation;

  /// 一次导出独立维护选择与范围补充。
  @override
  State<ExportPage> createState() => _ExportState();
}

/// 只在用户明确复核后进行交付。任何新选择都需重新预览。
final class _ExportState extends State<ExportPage> {
  /// 用户取消勾选的标识，不保存本机规则正文。
  final _excluded = <String>{};

  /// 用户输入的副本字段。
  final _options = <String, MockExportOptions>{};

  /// 仅用于交换文件的展示名称，平台用独立的安全文件名。
  final _name = TextEditingController(text: 'NetCorgi');

  /// 当前可见的唯一导出计划。
  MockExportPreview? _plan;

  /// 是否已进入最终复核。
  bool _review = false;

  /// 选择目录或交付期间禁止重复点击。
  bool _busy = false;

  /// 可展示的原因分类。
  String? _message;

  /// 不允许返回到旧控制器或已经退出的页面。
  bool get _active =>
      mounted &&
      widget.owner.canExchangeMocks &&
      widget.owner.generation == widget.generation;

  /// 默认按本机顺序勾选所有规则。
  @override
  void initState() {
    super.initState();
    _preview();
  }

  /// 离开时撤销交付凭证，释放输入控制器。
  @override
  void dispose() {
    _plan?.cancel();
    _options.clear();
    _name.dispose();
    super.dispose();
  }

  /// 只在选择变化、主动刷新和最终检查时重建可分享副本。
  void _preview({bool review = false}) {
    if (_plan?.isCurrent == false) _options.clear();
    _plan?.cancel();
    _plan = null;
    _review = false;
    _message = null;
    if (!_active) return;
    final ids = widget.owner.rules.map((r) => r.id).toSet()
      ..removeAll(_excluded);
    try {
      final plan = widget.owner.previewMockExport(
        name: review ? _name.text.trim() : 'NetCorgi',
        expectedGeneration: widget.generation,
        ids: ids,
        options: {
          for (final id in ids)
            if (_options.containsKey(id)) id: _options[id]!,
        },
      );
      _plan = plan;
      _review = review && plan.canExport;
    } catch (error) {
      if (review) {
        _preview();
        _message = exchangeError(context, error);
      }
    }
  }

  /// 表单只能编辑用户缺失字段或手工规则外部键。
  Future<void> _edit(MockExportItem item) async {
    final plan = _plan;
    if (plan == null || !plan.checkVisibility()) {
      setState(() {});
      return;
    }
    final options = await showDialog<MockExportOptions>(
      context: context,
      useRootNavigator: false,
      builder: (_) => ExportOptionsDialog(
        owner: widget.owner,
        plan: plan,
        item: item,
        options: _options[item.id] ?? const MockExportOptions(),
      ),
    );
    if (!_active || options == null || !plan.checkVisibility()) return;
    setState(() {
      _options[item.id] = options;
      _preview();
    });
  }

  /// 系统选址返回后重新验证代数、定义、计数、隐私与字节限制。
  Uint8List _produce(MockExportPreview plan, bool copy) {
    if (!_active ||
        ModalRoute.isCurrentOf(context) == false ||
        !_busy ||
        !identical(plan, _plan) ||
        !plan.canExport) {
      throw StateError('预览已失效');
    }
    return widget.owner.exportMocks(plan, clipboard: copy);
  }

  /// 取消保留预览，写入失败不显示成功，已消费的计划要求重新确认。
  Future<void> _deliver(bool copy) async {
    final plan = _plan;
    if (!_active || _busy || !_review || plan == null || !plan.canExport) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final transfer = widget.owner.config.mock.transfer;
    try {
      await plan.prepareLargeFile();
      if (!mounted || !_active || ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      if (!plan.canExport) throw StateError('预览已失效');
      final MockSaveStatus status;
      if (copy) {
        await transfer.copy(_produce(plan, true));
        status = MockSaveStatus.saved;
      } else {
        status = await transfer.save(() => _produce(plan, false));
      }
      if (!mounted ||
          !_active ||
          ModalRoute.isCurrentOf(context) == false ||
          status == MockSaveStatus.cancelled) {
        return;
      }
      final text = status == MockSaveStatus.handedOff
          ? context.nc('已交给系统处理', 'Handed to the system')
          : copy
          ? context.nc('已复制 Mock', 'Mocks copied')
          : context.nc('已新建 Mock 文件', 'Mock file created');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      Navigator.pop(context);
    } catch (error) {
      if (!mounted || !_active) return;
      _message = exchangeError(context, error);
      if (!plan.isCurrent) {
        final message = _message;
        _preview();
        _message = error is StateError ? expiredMessage(context) : message;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 重新预览后回到选择步骤，不能沿用过期确认。
  @override
  Widget build(BuildContext context) => ReviewBuilder(
    listenable: widget.owner,
    builder: (context, _) {
      final plan = _plan;
      final current =
          _active &&
          plan != null &&
          (_busy ? plan.isCurrent : plan.checkVisibility());
      return Scaffold(
        appBar: AppBar(
          title: Text(
            _review
                ? context.nc('导出预览', 'Review export')
                : context.nc('导出 Mock', 'Export mocks'),
          ),
        ),
        body: SafeArea(
          child: _busy
              ? Center(
                  child: Text(context.nc('等待系统处理…', 'Waiting for the system…')),
                )
              : current
              ? _ExportList(
                  plan: plan,
                  ids: widget.owner.rules.map((r) => r.id).toList(),
                  review: _review,
                  name: _name,
                  options: _options,
                  edit: _edit,
                  inspect: () {
                    if (!plan.checkVisibility() && mounted) setState(() {});
                  },
                  select: (id, value) => setState(() {
                    if (value) {
                      _excluded.remove(id);
                    } else {
                      _excluded.add(id);
                    }
                    _preview();
                  }),
                )
              : Center(child: Text(expiredMessage(context))),
        ),
        bottomNavigationBar: _busy
            ? null
            : _ExportActions(
                message: _message,
                refresh: _active && !current ? () => setState(_preview) : null,
                review: _review && current,
                edit: () => setState(_preview),
                next: current && plan.canExport
                    ? () => setState(() => _preview(review: true))
                    : null,
                deliver: _deliver,
              ),
      );
    },
  );
}

/// 只构建屏幕内的条目，未选中或被排除的规则不访问其原始值。
final class _ExportList extends StatelessWidget {
  /// 使用同一份预览与标识列表。
  const _ExportList({
    required this.plan,
    required this.ids,
    required this.review,
    required this.name,
    required this.options,
    required this.edit,
    required this.inspect,
    required this.select,
  });

  /// 最新副本计划。
  final MockExportPreview plan;

  /// 当前本机顺序。
  final List<String> ids;

  /// 确认时只显示勾选项。
  final bool review;

  /// 页面持有的名称。
  final TextEditingController name;

  /// 已补齐的条件。
  final Map<String, MockExportOptions> options;

  /// 修改副本。
  final ValueChanged<MockExportItem> edit;

  /// 查看副本前复核隐私。
  final VoidCallback inspect;

  /// 修改单条选择。
  final void Function(String, bool) select;

  /// 只取可分享信息，排除项仅用本地标识定位。
  @override
  Widget build(BuildContext context) {
    final items = {for (final item in plan.items) item.id: item};
    final ids = review ? items.keys.toList() : this.ids;
    final count = items.length;
    final ready = plan.readyCount;
    return ListView.builder(
      key: ValueKey(review),
      padding: const EdgeInsets.all(16),
      itemCount: ids.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _ExportSummary(
            plan: plan,
            review: review,
            name: name,
            count: count,
            ready: ready,
          );
        }
        final id = ids[index - 1];
        final item = items[id];
        final canEdit =
            item != null &&
            (item.keyEditable ||
                item.state == MockExportState.needsScope ||
                options.containsKey(id));
        return ExportItem(
          id: id,
          item: item,
          inspect: inspect,
          select: review ? null : (value) => select(id, value),
          edit: !review && canEdit ? () => edit(item) : null,
        );
      },
    );
  }
}

/// 说明实际输出的数量、开关及副本边界。
final class _ExportSummary extends StatelessWidget {
  /// [name] 由页面持有，滚动离开时保留编辑值。
  const _ExportSummary({
    required this.plan,
    required this.review,
    required this.name,
    required this.count,
    required this.ready,
  });

  /// 当前尝试的导出计划。
  final MockExportPreview plan;

  /// 复核阶段锁定名称。
  final bool review;

  /// 本次导出名称。
  final TextEditingController name;

  /// 已勾选条数。
  final int count;

  /// 实际可导出条数。
  final int ready;

  /// 明确有限次重置与总开关不迁移。
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!review)
        TextField(
          key: const Key('export-name'),
          controller: name,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: context.nc('导出名称', 'Export name'),
          ),
        )
      else
        Text(plan.name, style: Theme.of(context).textTheme.titleMedium),
      if (review) Text(context.nc('来源 · netcorgi', 'Source · netcorgi')),
      Text(
        context.nc(
          '已选 $count 条，可导出 $ready 条，排除 ${count - ready} 条',
          '$count selected · $ready ready · ${count - ready} excluded',
        ),
      ),
      Text(
        context.nc(
          '预览为空表导入后的开关。用过的有限次规则默认关闭，次数从零开始。总开关和严格模式留在本机。请复核合成数据。',
          'Switches reflect import into an empty list. Used limits reset and start off. Global and strict settings stay local. Check for secrets.',
        ),
      ),
      if (plan.tooManyRules)
        Text(context.nc('最多导出 100 条，请减少选择。', 'Select at most 100 rules.')),
      const SizedBox(height: 12),
    ],
  );
}

/// 大字体下自动换行，保持最终交付操作可见。
final class _ExportActions extends StatelessWidget {
  /// 在选择、复核和失效状态之间切换可用操作。
  const _ExportActions({
    required this.message,
    required this.refresh,
    required this.review,
    required this.edit,
    required this.next,
    required this.deliver,
  });

  /// 安全提示。
  final String? message;

  /// 过期后重新预览。
  final VoidCallback? refresh;

  /// 是否可交付。
  final bool review;

  /// 退回修改。
  final VoidCallback edit;

  /// 确认选择。
  final VoidCallback? next;

  /// 主动复制或选择目录。
  final ValueChanged<bool> deliver;

  /// 错误仅在当前路由显示，失败绝不触发成功提示。
  @override
  Widget build(BuildContext context) => SafeArea(
    minimum: const EdgeInsets.all(12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message != null)
          Text(
            message!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        OverflowBar(
          spacing: 8,
          alignment: MainAxisAlignment.end,
          children: [
            if (refresh != null)
              FilledButton(
                onPressed: refresh,
                child: Text(context.nc('重新预览', 'Preview again')),
              )
            else if (review) ...[
              TextButton(
                onPressed: edit,
                child: Text(context.nc('修改', 'Edit')),
              ),
              OutlinedButton(
                key: const Key('mock-copy'),
                onPressed: () => deliver(true),
                child: Text(context.nc('复制', 'Copy')),
              ),
              FilledButton(
                key: const Key('mock-save'),
                onPressed: () => deliver(false),
                child: Text(context.nc('选择目录另存', 'Save to folder')),
              ),
            ] else
              FilledButton(
                key: const Key('mock-review'),
                onPressed: next,
                child: Text(context.nc('预览导出', 'Review export')),
              ),
          ],
        ),
      ],
    ),
  );
}
