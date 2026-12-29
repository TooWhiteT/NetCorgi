import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import 'request_labels.dart';

/// 轻量请求摘要。路径和客户端允许缩略，完整信息在详情展示。
final class RequestTile extends StatelessWidget {
  /// 绑定单次请求与宿主选择动作。
  const RequestTile({super.key, required this.record, required this.onTap});

  /// 待读取摘要的单次尝试。
  final RequestRecord record;

  /// 打开对应详情。
  final VoidCallback onTap;

  /// 使用主题颜色和文字双重标记请求状态。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final failed = record.state == RequestState.failed;
    final pending = record.state == RequestState.pending;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Row(
              spacing: 10,
              children: [
                Flexible(
                  fit: FlexFit.tight,
                  flex: 2,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _Tag(text: record.method, color: colors.primary),
                  ),
                ),
                Expanded(
                  flex: 5,
                  child: Text(
                    record.pathHidden
                        ? context.nc('路径已隐藏', 'Path hidden')
                        : record.uri.path.isEmpty
                        ? '/'
                        : record.uri.path,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Flexible(
                  flex: 2,
                  fit: FlexFit.tight,
                  child: Text(
                    record.statusCode?.toString() ?? record.stateText(context),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: failed
                          ? colors.error
                          : pending
                          ? colors.primary
                          : colors.tertiary,
                    ),
                    textAlign: TextAlign.end,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(record.client, style: secondary),
                Text(
                  record.uri.host,
                  style: secondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(record.timeText, style: secondary),
                if (!pending) Text(record.elapsedText, style: secondary),
                if (record.slow)
                  _Tag(text: context.nc('慢请求', 'Slow'), color: colors.error),
                if (record.result != null || record.error == NetError.local)
                  _Tag(
                    text: record.sourceText(context),
                    color: colors.tertiary,
                  ),
                if (failed && record.statusCode != null)
                  _Tag(text: record.stateText(context), color: colors.error),
                if (record.result?.success == false)
                  _Tag(
                    text: context.nc('规则未执行成功', 'Rule failed'),
                    color: colors.error,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 使用紧凑的浅色背景标记方法、来源或错误。
final class _Tag extends StatelessWidget {
  /// 使用主题内的 [color] 绘制标签。
  const _Tag({required this.text, required this.color});

  /// 标签内容。
  final String text;

  /// 同时用于文字与浅色背景的颜色。
  final Color color;

  /// 限制长方法名，避免挤压路径栏。
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: color, fontWeight: FontWeight.w700),
      ),
    ),
  );
}
