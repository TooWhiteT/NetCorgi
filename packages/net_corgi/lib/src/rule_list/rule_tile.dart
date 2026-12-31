import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';

/// 展示单条规则的实际范围、命中统计和最近一次执行失败。
final class RuleTile extends StatelessWidget {
  /// 从当前列表快照生成带有独立启停开关的规则行。
  const RuleTile({
    super.key,
    required this.source,
    required this.rule,
    required this.index,
    required this.count,
    required this.failure,
  });

  /// 直接管理本行规则的控制器。
  final NetCorgiController source;

  /// 当前版本的规则快照。
  final Rule rule;

  /// 用于拖动的列表下标。
  final int index;

  /// 决定是否存在下一个可移入的位置。
  final int count;

  /// 来自历史结果的脱敏原因，不展示回调内部的异常详情。
  final String? failure;

  /// 标明动作类型和本地返回值，避免混淆模拟 HTTP 错误与连接异常。
  String _action(BuildContext context) => switch (rule.kind) {
    RuleKind.mock => 'Mock · ${rule.statusCode}',
    RuleKind.rewrite => 'Rewrite',
    RuleKind.mockError =>
      rule.error == NetError.timeout
          ? context.nc('模拟超时', 'Timeout')
          : context.nc('模拟连接失败', 'Connection failure'),
  };

  /// 显示协议、域名和端口的独立限制，星号明确表示不限。
  String _origin(BuildContext context) {
    final client = rule.client ?? context.nc('全部客户端', 'All clients');
    return '$client · ${rule.scheme ?? '*'}://${rule.host ?? '*'}:${rule.port ?? '*'}';
  }

  /// 只格式化有界的查询条件，不把令牌等敏感值展示在规则列表中。
  String _query() {
    final query = rule.query;
    if (query == null || query.isEmpty) return '';
    final parts = <String>[];
    for (final entry in query.entries.take(8)) {
      final name = entry.key;
      if (name.length > 128 ||
          source.config.privacy.forRequest.sensitive(name)) {
        parts.add('${name.length > 128 ? '…' : name}=$privacyPlaceholder');
        continue;
      }
      for (final value in entry.value.take(4)) {
        parts.add('$name=${value.length > 128 ? '…' : value}');
      }
      if (entry.value.length > 4) parts.add('…');
    }
    if (query.length > 8) parts.add('…');
    return '?${parts.join('&')}';
  }

  /// 将核心的稳定原因转换为可理解的说明。
  String _reason(BuildContext context) => switch (failure) {
    'rewriteFailed' => context.nc(
      '改写失败，已交付原响应',
      'Rewrite failed. Original response delivered.',
    ),
    'notEditable' => context.nc('响应不支持改写', 'Response cannot be rewritten'),
    'rewriteBlocked' => context.nc(
      '严格模式已阻止改写',
      'Strict mode blocked rewriting',
    ),
    'mockFailed' => context.nc('本地模拟失败', 'Mock failed locally'),
    'cancelled' => context.nc('上次请求已取消', 'Last request cancelled'),
    _ => context.nc('未收到结果', 'Result unknown'),
  };

  /// 控件和条件分行展示，长路径和统计文本允许换行。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final action = _action(context);
    final visible = MockExchange(privacy: source.config.privacy)
        .canDisplay(rule);
    final hasName =
        visible && rule.name != rule.kind.name && rule.name.isNotEmpty;
    final query = visible ? _query() : '';
    final remaining = rule.remaining;
    final supported = rule.kind == RuleKind.rewrite
        ? source.config.enableRewrite && !source.config.strictMock
        : source.config.enableMock;
    final active = source.isRuleActive(rule);
    return Column(
      children: [
        Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: Tooltip(
                message: context.nc('拖动排序', 'Drag to reorder'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Icon(
                    Icons.drag_indicator,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Text(
                !visible
                    ? '${rule.id} · $action'
                    : hasName
                    ? '${rule.name} · $action'
                    : action,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: active ? colors.primary : colors.onSurfaceVariant,
                ),
              ),
            ),
            Switch(
              key: Key('toggle-${rule.id}'),
              value: rule.enabled,
              onChanged: (value) => source.toggleRule(rule.id, value),
            ),
            _RuleMenu(source: source, id: rule.id, index: index, count: count),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 5,
            children: [
              if (!visible)
                const Text(privacyPlaceholder)
              else ...[
                Text(
                  '${rule.method ?? '*'}  ${rule.path ?? '*'}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  _origin(context),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: info,
                ),
                if (query.isNotEmpty)
                  Text(
                    query,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: info,
                  ),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    context.nc(
                      '优先级 ${rule.priority}',
                      'Priority ${rule.priority}',
                    ),
                    style: info,
                  ),
                  Text(
                    context.nc('命中 ${rule.hits} 次', 'Hits ${rule.hits}'),
                    style: info,
                  ),
                  Text(
                    remaining == null
                        ? context.nc('不限次数', 'Unlimited')
                        : context.nc('剩余 $remaining 次', '$remaining left'),
                    style: info,
                  ),
                  if (rule.delay > Duration.zero)
                    Text('${rule.delay.inMilliseconds} ms', style: info),
                  if (!supported)
                    Text(
                      context.nc('当前配置不支持', 'Disabled by configuration'),
                      style: info,
                    ),
                ],
              ),
              if (failure != null)
                Text(
                  _reason(context),
                  style: info?.copyWith(color: colors.error),
                ),
            ],
          ),
        ),
        const Divider(height: 1, indent: 16),
      ],
    );
  }
}

/// 菜单移动也支持无法拖动的输入设备。
enum _Action {
  /// 建立独立副本。
  duplicate,

  /// 向前移动一位。
  up,

  /// 向后移动一位。
  down,

  /// 删除当前规则。
  remove,
}

/// 只保留规则标识，避免菜单在外部修改规则后操作过期的下标。
final class _RuleMenu extends StatelessWidget {
  /// 创建一条规则的快捷操作。
  const _RuleMenu({
    required this.source,
    required this.id,
    required this.index,
    required this.count,
  });

  /// 规则管理控制器。
  final NetCorgiController source;

  /// 当前规则的稳定标识。
  final String id;

  /// 展示菜单时的位置。
  final int index;

  /// 展示菜单时的规则数量。
  final int count;

  /// 按当前顺序重新定位，复制超限时保持原列表并说明原因。
  void _apply(BuildContext context, _Action action, int generation) {
    if (!source.active || generation != source.generation) return;
    final rules = source.rules;
    final current = rules.indexWhere((r) => r.id == id);
    if (current == -1) return;
    switch (action) {
      case _Action.duplicate:
        try {
          source.duplicateRule(id);
        } on StateError {
          final message = context.nc(
            '规则容量已满，无法复制',
            'Rule limit reached. Cannot duplicate.',
          );
          showDialog<void>(
            context: context,
            useRootNavigator: false,
            builder: (_) => AlertDialog(content: Text(message)),
          );
        }
      case _Action.up:
        if (current > 0) source.moveRule(current, current - 1);
      case _Action.down:
        if (current + 1 < rules.length) source.moveRule(current, current + 1);
      case _Action.remove:
        source.removeRule(id);
    }
  }

  /// 仅显示当前可执行的移动操作。
  @override
  Widget build(BuildContext context) {
    final generation = source.generation;
    return PopupMenuButton<_Action>(
      key: Key('actions-$id'),
      onSelected: (action) => _apply(context, action, generation),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _Action.duplicate,
          child: Text(context.nc('复制', 'Duplicate')),
        ),
        if (index > 0)
          PopupMenuItem(
            value: _Action.up,
            child: Text(context.nc('上移', 'Move up')),
          ),
        if (index + 1 < count)
          PopupMenuItem(
            value: _Action.down,
            child: Text(context.nc('下移', 'Move down')),
          ),
        PopupMenuItem(
          value: _Action.remove,
          child: Text(context.nc('删除', 'Delete')),
        ),
      ],
    );
  }
}
