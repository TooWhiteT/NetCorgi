import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import 'clipboard.dart';
import 'request_labels.dart';

/// 概览中的请求地址，支持复制脱敏后的完整地址或单个分量。
final class RequestAddress extends StatelessWidget {
  /// 从 [record] 读取请求方法和允许展示的地址。
  const RequestAddress({super.key, required this.record});

  /// 请求历史中的脱敏副本。
  final RequestRecord record;

  /// 单独显示协议与非默认端口，让域名和路径的内容与复制结果一致。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = record.uri;
    final protocol = [
      if (uri.hasScheme) uri.scheme.toUpperCase(),
      if (uri.hasPort) context.nc('端口 ${uri.port}', 'Port ${uri.port}'),
    ].join(' · ');
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      record.method,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (protocol.isNotEmpty)
                      Text(
                        protocol,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                if (!record.pathHidden)
                  TextButton.icon(
                    key: const ValueKey('copy-url'),
                    onPressed: () => copyInspectorText(
                      context,
                      context.nc('完整 URL', 'Full URL'),
                      uri.toString,
                    ),
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: Text(context.nc('复制完整 URL', 'Copy full URL')),
                  ),
              ],
            ),
            const Divider(height: 16),
            if (uri.host.isNotEmpty)
              _AddressField(label: context.nc('域名', 'Host'), value: uri.host),
            _AddressField(
              label: context.nc('路径', 'Path'),
              value: record.pathText(context),
              canCopy: !record.pathHidden,
            ),
            if (!record.pathHidden && uri.query.isNotEmpty)
              _AddressField(
                label: context.nc('查询参数', 'Query'),
                value: uri.query,
              ),
          ],
        ),
      ),
    );
  }
}

/// 可手动选择的地址字段，长文本换行时复制按钮仍靠近字段名。
final class _AddressField extends StatelessWidget {
  /// 只在 [canCopy] 为真时提供复制 [value] 的按钮。
  const _AddressField({
    required this.label,
    required this.value,
    this.canCopy = true,
  });

  /// 用于展示和复制反馈的本地化字段名。
  final String label;

  /// 可以展示的完整字段值或隐藏提示。
  final String value;

  /// 是否允许将字段写入剪贴板。
  final bool canCopy;

  /// 将复制操作与对应的可选文本放在同一行。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                SelectableText(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
        ),
        if (canCopy)
          IconButton(
            tooltip: context.nc('复制$label', 'Copy ${label.toLowerCase()}'),
            onPressed: () => copyInspectorText(context, label, () => value),
            icon: const Icon(Icons.copy_outlined, size: 20),
          ),
      ],
    );
  }
}
