import 'package:material_ui/material_ui.dart';

import 'products_model.dart';

/// 展示离线商品、版本与真实进入适配器的次数。
class ProductsPage extends StatelessWidget {
  /// [model] 由宿主创建和释放。
  const ProductsPage({super.key, required this.model});

  /// 当前业务数据。
  final ProductsModel model;

  /// 用可滚动的单列布局兼容窄屏与横屏。
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 24,
        title: const Row(
          children: [
            Icon(Icons.pets_rounded),
            SizedBox(width: 8),
            Text('NetCorgi', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          Icon(Icons.cloud_off_outlined, size: 16, color: colors.secondary),
          const SizedBox(width: 6),
          Text('离线示例', style: text.labelLarge),
          const SizedBox(width: 24),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: model,
          builder: (context, _) => Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: CustomScrollView(
                  slivers: [
                    SliverList.list(
                      children: [
                        const SizedBox(height: 24),
                        Text(
                          '商品列表',
                          style: text.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'GET   /products',
                          style: text.bodyMedium?.copyWith(
                            fontFamily: 'monospace',
                            color: colors.primary,
                          ),
                        ),
                        const SizedBox(height: 22),
                        if (model.failed)
                          const _Notice(
                            icon: Icons.wifi_off_rounded,
                            message: '加载失败，请刷新重试',
                          )
                        else if (model.loading)
                          const LinearProgressIndicator()
                        else if (model.items.isEmpty)
                          const _Notice(
                            icon: Icons.shopping_bag_outlined,
                            message: '暂无商品',
                          ),
                      ],
                    ),
                    if (!model.failed && !model.loading)
                      SliverList.builder(
                        itemCount: model.items.length,
                        itemBuilder: (_, index) {
                          final product = model.items[index];
                          return _Product(
                            name: product.name,
                            price: product.price,
                          );
                        },
                      ),
                    SliverList.list(
                      children: [
                        const SizedBox(height: 18),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            Text(
                              '版本 ${model.revision ?? '—'}',
                              style: text.titleSmall,
                            ),
                            Text(
                              '累计传输 ${model.adapter.calls} 次',
                              style: text.titleSmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        FilledButton.icon(
                          key: const ValueKey('refresh'),
                          onPressed: model.loading ? null : model.refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('刷新商品'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 52),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          '每次调用内存适配器，版本号加一。一次性 Mock 会跳过传输，Rewrite 会保留新版本。',
                          style: text.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.6,
                          ),
                        ),
                        const SizedBox(height: 96),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 数据为空或出错时维持商品区域的布局高度。
class _Notice extends StatelessWidget {
  /// 展示错误或空状态文案。
  const _Notice({required this.icon, required this.message});

  /// 状态图标。
  final IconData icon;

  /// 状态说明。
  final String message;

  /// 居中绘制状态，恢复数据时仍复用同一刷新按钮。
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 244,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 42),
        const SizedBox(height: 16),
        Text(message),
      ],
    ),
  );
}

/// 以图案和实际收到的字段演示仅修改单个值的结果。
class _Product extends StatelessWidget {
  /// 显示服务器返回的商品名称与价格。
  const _Product({required this.name, required this.price});

  /// 测试长标题时允许换行。
  final String name;

  /// 当前业务价，独立于历史中的原价。
  final num price;

  /// 在大字模式下允许价格另起一行。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.filled(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ColoredBox(
            color: Color(0xffdbe6fa),
            child: SizedBox(
              height: 182,
              child: Center(
                child: CustomPaint(
                  size: Size(170, 150),
                  painter: _CupPainter(),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(
                  name,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '¥$price',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 在固定大小的画布上绘制蓝釉杯，示例无需下载图片。
class _CupPainter extends CustomPainter {
  /// 复用静态图案。
  const _CupPainter();

  /// 先画投影和把手，再用渐变杯身覆盖连接处。
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    canvas.drawOval(
      const Rect.fromLTWH(18, 119, 139, 16),
      paint..color = const Color(0xffb6c7e8),
    );
    canvas.drawOval(
      const Rect.fromLTWH(96, 45, 54, 56),
      paint
        ..color = const Color(0xff244fa8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 13,
    );
    final body = Path()
      ..moveTo(20, 32)
      ..lineTo(121, 32)
      ..lineTo(117, 103)
      ..quadraticBezierTo(115, 128, 70, 128)
      ..quadraticBezierTo(26, 128, 24, 103)
      ..close();
    paint
      ..style = PaintingStyle.fill
      ..shader = const LinearGradient(
        colors: [
          Color(0xff365dc3),
          Color(0xff618bff),
          Color(0xff2a58cf),
          Color(0xff183678),
        ],
        stops: [0, .25, .73, 1],
      ).createShader(body.getBounds());
    canvas.drawPath(body, paint);
    canvas.drawOval(
      const Rect.fromLTWH(20, 18, 101, 29),
      paint
        ..shader = null
        ..color = const Color(0xff89a9fb),
    );
    canvas.drawOval(
      const Rect.fromLTWH(26, 22, 89, 21),
      paint..color = const Color(0xff233d85),
    );
    canvas.drawCircle(
      const Offset(68, 85),
      10,
      paint..color = const Color(0xffffefd0),
    );
    for (final point in const [
      Offset(54, 74),
      Offset(63, 68),
      Offset(73, 68),
      Offset(82, 74),
    ]) {
      canvas.drawCircle(point, 4, paint);
    }
  }

  /// 静态商品图无需随请求重绘。
  @override
  bool shouldRepaint(_CupPainter oldDelegate) => false;
}
