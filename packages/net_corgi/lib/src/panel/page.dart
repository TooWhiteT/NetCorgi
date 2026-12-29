import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import '../requests/requests.dart';
import '../rule_list/rule_list.dart';

/// 可作为宿主路由或悬浮面板使用的独立检查器。
class NetCorgiPage extends StatefulWidget {
  /// 省略 [controller] 时与默认接入共用记录。
  const NetCorgiPage({super.key, this.controller, this.onClose, this.panelKey});

  /// 与网络客户端绑定的实例。
  final NetCorgiController? controller;

  /// 由浮层关闭面板，普通页面默认退出所在路由。
  final VoidCallback? onClose;

  /// 浮层用于分发返回事件的内部导航键，与宿主导航器无关。
  final GlobalKey<NavigatorState>? panelKey;

  /// 每个导航栈只允许一个手动入口，栈销毁后弱关联自动释放。
  static final _open = Expando<bool>();

  /// 使用 [context] 所在的导航栈打开检查器并抑制重复点击。
  static Future<void> open(
    BuildContext context, {
    NetCorgiController? controller,
  }) async {
    if (!NetCorgiController.buildEnabled) return;
    final owner = controller ?? NetCorgiController.shared;
    if (!owner.active) return;
    final navigator = Navigator.of(context);
    if (_open[navigator] == true) return;
    _open[navigator] = true;
    final route = MaterialPageRoute<void>(
      builder: (_) => NetCorgiPage(controller: owner),
      fullscreenDialog: true,
    );

    /// 只移除本次创建的页面，不影响其后由宿主打开的页面。
    void closeInactive() {
      if (!owner.active && route.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route.isActive && navigator.mounted) navigator.removeRoute(route);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }

    owner.addListener(closeInactive);
    try {
      await navigator.push(route);
    } finally {
      owner.removeListener(closeInactive);
      _open[navigator] = null;
    }
  }

  /// 创建与检查器生命周期绑定的导航状态。
  @override
  State<NetCorgiPage> createState() => _PageState();
}

/// 隔离编辑器、详情和弹窗，不替换宿主的导航器。
class _PageState extends State<NetCorgiPage> {
  /// 没有外部浮层时由本组件持有导航键。
  GlobalKey<NavigatorState>? _key;

  /// 防止在同一帧停用又启用时通过全局键重新挂回旧草稿。
  Object? _identity;

  /// 关闭面板不影响采集和规则。
  void _close() {
    if (widget.onClose case final close?) {
      close();
    } else {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  /// 创建检查器的内部根页面。
  Widget _panel(NetCorgiController owner) {
    if (!identical(_identity, owner.engine)) {
      _identity = owner.engine;
      _key = GlobalKey<NavigatorState>();
    }
    final key = widget.panelKey ?? _key!;
    final navigator = Navigator(
      key: key,
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => _Home(controller: owner, close: _close),
      ),
    );
    if (widget.onClose != null) return navigator;
    return NavigatorPopHandler<Object?>(
      onPopWithResult: (_) => key.currentState?.maybePop(),
      child: navigator,
    );
  }

  /// 停用时销毁所有内部路由，重新启用后草稿不会恢复。
  @override
  Widget build(BuildContext context) {
    if (!NetCorgiController.buildEnabled) return const SizedBox.shrink();
    final owner = widget.controller ?? NetCorgiController.shared;
    return ListenableBuilder(
      listenable: owner,
      builder: (context, _) {
        if (!owner.active) return const SizedBox.shrink();
        final config = owner.config.theme;
        final brightness = switch (config.mode) {
          ThemeMode.light => Brightness.light,
          ThemeMode.dark => Brightness.dark,
          ThemeMode.system => MediaQuery.platformBrightnessOf(context),
        };
        return InspectorLanguage(
          locale: config.locale,
          child: Theme(
            data: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xff254fcb),
                brightness: brightness,
              ),
            ),
            child: ScaffoldMessenger(
              key: ObjectKey(owner.engine),
              child: HeroControllerScope.none(child: _panel(owner)),
            ),
          ),
        );
      },
    );
  }
}

/// 网络与规则两页保留各自滚动位置。
class _Home extends StatelessWidget {
  /// [close] 由外部入口决定如何退回宿主。
  const _Home({required this.controller, required this.close});

  /// 面板使用的检查器。
  final NetCorgiController controller;

  /// 关闭当前面板的操作。
  final VoidCallback close;

  /// 顶栏持续标记仍生效的规则，防止把模拟数据误判为正常业务数据。
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text(
          'NetCorgi',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => ruleCount(controller) > 0
                ? IconButton(
                    tooltip: context.nc('有规则生效，查看规则', 'Active rules'),
                    icon: const Icon(Icons.bolt, color: Color(0xffdf8200)),
                    onPressed: () =>
                        DefaultTabController.of(context).animateTo(1),
                  )
                : const SizedBox.shrink(),
          ),
          IconButton(
            key: const ValueKey('nc-close'),
            tooltip: context.nc('关闭检查器', 'Close inspector'),
            icon: const Icon(Icons.close),
            onPressed: close,
          ),
        ],
        bottom: TabBar(
          tabs: [
            Tab(
              key: const ValueKey('nc-requests'),
              text: context.nc('请求', 'Requests'),
            ),
            Tab(
              key: const ValueKey('nc-rules'),
              text: context.nc('规则', 'Rules'),
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: TabBarView(
          children: [
            NetRequestList(controller: controller),
            NetMockRuleList(controller: controller),
          ],
        ),
      ),
    ),
  );
}

/// 统计实际可参与匹配且次数未耗尽的规则。
int ruleCount(NetCorgiController owner) {
  return owner.rules.where(owner.isRuleActive).length;
}
