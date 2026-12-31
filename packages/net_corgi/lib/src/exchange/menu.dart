import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'export_page.dart';
import 'import_page.dart';
import 'messages.dart';
import 'transfer.dart';

/// 区分用户主动发起的三种操作，打开菜单本身不会读取数据。
enum _Action { file, paste, export }

/// 规则页与嵌入列表共用的交换入口。
final class ExchangeMenu extends StatefulWidget {
  /// 菜单和预览都绑定发起操作的 [owner]。
  const ExchangeMenu({
    super.key,
    required this.owner,
    required this.onImported,
  });

  /// 目标控制器。
  final NetCorgiController owner;

  /// 预览确认后的实际结果。
  final ValueChanged<MockImportOutcome> onImported;

  /// 维护系统操作期间的互斥状态。
  @override
  State<ExchangeMenu> createState() => _MenuState();
}

/// 选择器返回时再次核对页面、实例与代数。
final class _MenuState extends State<ExchangeMenu> {
  /// 同一菜单只允许一个选择器或预览。
  bool _busy = false;

  /// 仅跟踪本菜单打开的路由，宿主切换嵌入列表时不能把旧预览留给新实例。
  Route<dynamic>? _route;

  /// 列表重建发生在构建阶段，待导航器完成本帧操作再移除对应页面。
  @override
  void dispose() {
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    super.dispose();
  }

  /// 打开并记录当前唯一的预览，正常退出时解除关联。
  Future<T?> _push<T>(WidgetBuilder builder) async {
    final route = MaterialPageRoute<T>(builder: builder);
    _route = route;
    try {
      return await Navigator.of(context).push(route);
    } finally {
      _route = null;
    }
  }

  /// 不捕获原始输入到路由闭包中，页面只持有已经校验的计划。
  Future<MockImportPreview?> _read(
    NetCorgiController owner,
    int generation,
    bool paste,
  ) async {
    final bytes = await readMockInput(owner.config.mock.transfer, paste: paste);
    if (bytes == null ||
        !mounted ||
        !identical(owner, widget.owner) ||
        !owner.canExchangeMocks ||
        owner.generation != generation ||
        ModalRoute.isCurrentOf(context) == false) {
      return null;
    }
    return owner.previewMockImportAsync(
      bytes,
      expectedGeneration: generation,
      cancelled: () =>
          !mounted ||
          !identical(owner, widget.owner) ||
          ModalRoute.isCurrentOf(context) == false,
    );
  }

  /// 交互期间控制器可能停用、重建，或嵌入列表切换到其他检查器。
  Future<void> _open(_Action action) async {
    if (_busy || !mounted || !widget.owner.canExchangeMocks) return;
    final owner = widget.owner;
    final generation = owner.generation;
    setState(() => _busy = true);
    try {
      if (action == _Action.export) {
        await _push<void>(
          (_) => ExportPage(owner: owner, generation: generation),
        );
        return;
      }
      final plan = await _read(owner, generation, action == _Action.paste);
      if (plan == null) return;
      if (!mounted || !plan.isCurrent || !identical(owner, widget.owner)) {
        plan.cancel();
        return;
      }
      final outcome = await _push<MockImportOutcome>(
        (_) => ImportPage(owner: owner, initial: plan),
      );
      if (mounted &&
          outcome != null &&
          identical(owner, widget.owner) &&
          owner.generation == generation &&
          owner.canExchangeMocks) {
        widget.onImported(outcome);
      }
    } catch (error) {
      if (mounted &&
          owner.generation == generation &&
          identical(owner, widget.owner) &&
          owner.canExchangeMocks &&
          ModalRoute.isCurrentOf(context) != false) {
        final message = exchangeError(context, error);
        final title = context.nc('无法导入 Mock', 'Cannot import mocks');
        await showDialog<void>(
          context: context,
          useRootNavigator: false,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(dialog.nc('关闭', 'Close')),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 菜单项使用当前面板语言，停用时无需读取系统权限。
  @override
  Widget build(BuildContext context) => PopupMenuButton<_Action>(
    key: const Key('mock-more'),
    icon: const Icon(Icons.more_horiz),
    tooltip: context.nc('更多', 'More'),
    enabled: !_busy,
    onSelected: _open,
    itemBuilder: (_) => [
      PopupMenuItem(
        key: const Key('mock-file'),
        value: _Action.file,
        child: Text(context.nc('导入 Mock 文件', 'Import mock file')),
      ),
      PopupMenuItem(
        key: const Key('mock-paste'),
        value: _Action.paste,
        child: Text(context.nc('粘贴 Mock', 'Paste mocks')),
      ),
      PopupMenuItem(
        key: const Key('mock-export'),
        value: _Action.export,
        enabled: widget.owner.rules.isNotEmpty,
        child: Text(context.nc('导出 Mock', 'Export mocks')),
      ),
    ],
  );
}
