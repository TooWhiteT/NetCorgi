import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../requests/requests.dart';

/// 仅展示核心审核过的输入、本机旧值或导出副本。折叠时不生成正文树。
final class DefinitionView extends StatelessWidget {
  /// [label] 指明当前展示的是文件还是本机值。
  const DefinitionView({
    super.key,
    required this.rule,
    required this.label,
    required this.scenario,
    required this.inspect,
  });

  /// 完整且允许查看的定义。
  final Rule rule;

  /// 展开操作的说明。
  final String label;

  /// 本机定义与文件草稿分别提供自身的场景标签。
  final String? scenario;

  /// 展开时让预览页重新核对动态隐私策略。
  final VoidCallback inspect;

  /// 将真实目标的有效端口、优先级、次数和动作放在折叠行中。
  @override
  Widget build(BuildContext context) {
    final host = rule.host ?? '*';
    final address = host.contains(':') ? '[$host]' : host;
    final action = rule.error?.name ?? 'HTTP ${rule.statusCode}';
    final times = rule.times ?? '∞';
    final target =
        '${rule.method ?? '*'} ${rule.scheme ?? '*'}://$address:${rule.port ?? '*'}${rule.path ?? '*'}';
    return ExpansionTile(
      onExpansionChanged: (open) {
        if (open) inspect();
      },
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Text(label, style: Theme.of(context).textTheme.titleSmall),
      subtitle: Text(
        '${rule.client ?? '*'} · $target\n$action · ${rule.delay.inMilliseconds} ms · '
        '${context.nc('优先级', 'Priority')} ${rule.priority} · ${context.nc('次数', 'Uses')} $times',
        maxLines: 5,
        overflow: TextOverflow.ellipsis,
      ),
      children: [
        Text(rule.name),
        Text(target),
        Text(rule.contentType),
        Text(
          context.nc(
            '场景 · ${scenario ?? "未设置"}',
            'Scenario · ${scenario ?? "Not set"}',
          ),
        ),
        if (rule.query != null || rule.kind == RuleKind.mock)
          SizedBox(
            height: 270,
            child: NetJsonViewer(
              allowCopy: false,
              value: {
                if (rule.query != null) 'query': rule.query,
                if (rule.kind == RuleKind.mock) 'body': rule.body,
              },
            ),
          ),
      ],
    );
  }
}
