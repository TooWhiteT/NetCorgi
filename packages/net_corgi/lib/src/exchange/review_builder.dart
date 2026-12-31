import 'package:material_ui/material_ui.dart';

/// 监听控制器，同时在宿主回到前台时重新检查可见内容。
final class ReviewBuilder extends StatefulWidget {
  /// 在 [listenable] 变化和恢复前台时调用 [builder]。
  const ReviewBuilder({
    super.key,
    required this.listenable,
    required this.builder,
  });

  /// 当前页面所属控制器。
  final Listenable listenable;

  /// 每次构建均从当前隐私策略读取可用内容。
  final TransitionBuilder builder;

  /// 将生命周期监听限定在页面存活期间。
  @override
  State<ReviewBuilder> createState() => _ReviewBuilderState();
}

/// 每个展示面独立监听，覆盖弹窗和底部回执。
final class _ReviewBuilderState extends State<ReviewBuilder> {
  /// 本组件负责释放的监听。
  late final AppLifecycleListener _lifecycle;

  /// 回到前台后重新构建，避免继续使用后台前的可见状态。
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) setState(() {});
      },
    );
  }

  /// 释放对应用生命周期的订阅。
  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// 控制器变化后重新构建整个预览及其按钮。
  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: widget.listenable, builder: widget.builder);
}
