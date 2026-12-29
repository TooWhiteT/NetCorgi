import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'page.dart';

/// 包裹宿主 builder 的返回值，关闭时只占用按钮本身的触摸区域。
class NetCorgiOverlay extends StatelessWidget {
  /// [child] 由宿主提供，既可为 Navigator 也可为 Router 或已有的 builder。
  const NetCorgiOverlay({super.key, required this.child, this.controller});

  /// 原应用的路由树。
  final Widget child;

  /// 绑定的检查器，默认与静态入口共用。
  final NetCorgiController? controller;

  /// 正式构建跳过浮层初始化。宿主始终处于同一子树以保留输入和滚动位置。
  @override
  Widget build(BuildContext context) {
    if (!NetCorgiController.buildEnabled) return child;
    final owner = controller ?? NetCorgiController.shared;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ListenableBuilder(
          listenable: owner,
          builder: (_, _) {
            if (!owner.active || !owner.config.showFloatingButton) {
              return const SizedBox.shrink();
            }
            return _FloatingPanel(
              key: ObjectKey(owner.engine),
              host: context,
              controller: owner,
            );
          },
        ),
      ],
    );
  }
}

/// 浮层入口与内部导航。显示与否不改变记录订阅。
class _FloatingPanel extends StatefulWidget {
  /// [host] 指向宿主与本浮层的共同父级。
  const _FloatingPanel({
    super.key,
    required this.host,
    required this.controller,
  });

  /// 从这里找到当前宿主路由，仅在打开时使用。
  final BuildContext host;

  /// 当前代的控制器。
  final NetCorgiController controller;

  /// 保留拖动位置和内部导航栈。
  @override
  State<_FloatingPanel> createState() => _FloatingPanelState();
}

/// 面板打开时接管返回，关闭后恢复宿主路由行为。
class _FloatingPanelState extends State<_FloatingPanel>
    with WidgetsBindingObserver {
  /// 内部详情与编辑器专用的导航器。
  final _navigator = GlobalKey<NavigatorState>();

  /// 阻止宿主在面板仍显示时弹出页面。
  late final _guard = _BackGuard(_back);

  /// 面板显示期间临时关联的宿主路由。
  ModalRoute<dynamic>? _route;

  /// 当前面板是否可见。
  bool _open = false;

  /// 长按隐藏后不再拦截手势。
  bool _hidden = false;

  /// 逻辑像素位置，布局时根据安全区再次限制。
  Offset? _position;

  /// builder 位于宿主导航器上方，不能使用 Navigator.of(context)。
  /// 仅定位最外层导航器，以恒真谓词获取顶层路由，不弹出任何页面。
  void _locateHost(Element element) {
    if (_route != null || element == context) return;
    if (element is StatefulElement && element.state is NavigatorState) {
      (element.state as NavigatorState).popUntil((route) {
        if (route is ModalRoute<dynamic>) _route = route;
        return true;
      });
      return;
    }
    element.visitChildElements(_locateHost);
  }

  /// 隐藏宿主键盘，内部导航器负责面板的所有页面跳转。
  void _show() {
    if (_open) return;
    FocusManager.instance.primaryFocus?.unfocus();
    widget.host.visitChildElements(_locateHost);
    _route?.registerPopEntry(_guard);
    WidgetsBinding.instance.addObserver(this);
    setState(() => _open = true);
  }

  /// 解除本次打开安装的临时返回处理。
  void _detach() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.unregisterPopEntry(_guard);
    _route = null;
  }

  /// 仅移除检查器自身的导航树。
  void _close() {
    if (!_open || !mounted) return;
    _detach();
    setState(() => _open = false);
  }

  /// 详情或编辑器优先弹出，内部根页面才允许关闭面板。
  Future<void> _back() async {
    final popped = await _navigator.currentState?.maybePop() ?? false;
    if (!popped && mounted) _close();
  }

  /// 无宿主导航器时也能响应系统返回。
  @override
  Future<bool> didPopRoute() async {
    if (!_open) return false;
    await _back();
    return true;
  }

  /// 拖动时只改动按钮位置，结束时吸附到最近的安全边缘。
  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    if (_open) {
      return NetCorgiPage(
        controller: widget.controller,
        panelKey: _navigator,
        onClose: _close,
      );
    }
    final padding = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final count = ruleCount(widget.controller);
    return LayoutBuilder(
      builder: (context, size) {
        const side = 52.0;
        final left = padding.left + 12;
        final right = math.max(left, size.maxWidth - padding.right - side - 12);
        final top = padding.top + 8;
        final bottom = math.max(
          top,
          size.maxHeight - math.max(padding.bottom, keyboard) - side - 12,
        );
        final point = _position ?? Offset(right, bottom - 46);
        final x = point.dx.clamp(left, right);
        final y = point.dy.clamp(top, bottom);
        return Stack(
          children: [
            Positioned(
              left: x,
              top: y,
              width: side,
              height: side,
              child: Semantics(
                label: context.nc('网络检查器，长按隐藏', 'Inspector, hold to hide'),
                button: true,
                child: GestureDetector(
                  key: const ValueKey('nc-open'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _show,
                  onLongPress: () => setState(() => _hidden = true),
                  onPanUpdate: (event) =>
                      setState(() => _position = Offset(x, y) + event.delta),
                  onPanEnd: (_) => setState(() {
                    final point = _position ?? Offset(x, y);
                    _position = Offset(
                      point.dx < (left + right) / 2 ? left : right,
                      point.dy,
                    );
                  }),
                  child: Material(
                    elevation: 6,
                    shape: const CircleBorder(),
                    color: count > 0
                        ? const Color(0xffffac50)
                        : const Color(0xff173369),
                    child: Center(
                      child: Badge.count(
                        count: count,
                        isLabelVisible: count > 0,
                        child: Icon(
                          Icons.pets_rounded,
                          size: 26,
                          color: count > 0 ? Colors.black : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 卸载或停用时也要归还宿主的返回处理。
  @override
  void dispose() {
    _detach();
    _guard.canPopNotifier.dispose();
    super.dispose();
  }
}

/// 与宿主当前路由配合，系统返回先交给检查器的内部导航器。
final class _BackGuard extends PopEntry<Object?> {
  /// 由面板提供内部导航的返回操作。
  _BackGuard(this.back);

  /// 处理单次返回事件。
  final Future<void> Function() back;

  /// 此对象只在面板打开时注册。
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(false);

  /// 拦截宿主尚未处理的返回事件。
  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) unawaited(back());
  }
}
