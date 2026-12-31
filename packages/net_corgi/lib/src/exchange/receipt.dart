import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'review_builder.dart';
import 'messages.dart';

/// 最近一次导入的结果。只保存变更 ID 和计数，不持有文件或规则副本。
final class ImportReceipt extends StatelessWidget {
  /// 通过 [owner] 查找依然存在的变更项。
  const ImportReceipt({super.key, required this.owner, required this.outcome});

  /// 当前检查器。
  final NetCorgiController owner;

  /// 实际提交的安全摘要。
  final MockImportOutcome outcome;

  /// 在独立的可滚动列表里定位变更项，保留本机顺序和原有启停操作。
  void _show(BuildContext context) {
    final ids = outcome.result!.changedIds.toSet();
    final generation = owner.generation;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => ReviewBuilder(
        listenable: owner,
        builder: (context, _) {
          if (!owner.canExchangeMocks || owner.generation != generation) {
            return Text(expiredMessage(context));
          }
          final exchange = MockExchange(privacy: owner.config.privacy);
          final rules = owner.rules
              .where(
                (r) =>
                    ids.contains(r.id) &&
                    r.externalKey != null &&
                    exchange.visibilityOf(r) == MockRuleVisibility.allowed,
              )
              .toList();
          if (rules.isEmpty) {
            return Text(context.nc('暂无可展示的变更', 'No visible changes'));
          }
          return ListView.builder(
            itemCount: rules.length,
            itemBuilder: (_, index) {
              final rule = rules[index];
              return SwitchListTile(
                title: Text(rule.name),
                subtitle: Text('${rule.method} ${rule.path} · ${rule.id}'),
                value: rule.enabled,
                onChanged: (value) => owner.toggleRule(rule.id, value),
              );
            },
          );
        },
      ),
    );
  }

  /// 保存队列的即时状态由列表头统一展示，避免重试后继续显示失败。
  @override
  Widget build(BuildContext context) {
    final result = outcome.result!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          Text(
            importCounts(context, result),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (outcome.committed && !owner.mockEnabled)
            Text(context.nc('已导入，干预仍暂停', 'Imported. Rules are still paused.')),
          if (outcome.status == MockImportStatus.memory)
            Text(context.nc('仅本次会话有效', 'This session only')),
          if (outcome.committed)
            TextButton(
              key: const Key('mock-changed'),
              onPressed: () => _show(context),
              child: Text(context.nc('查看本次变更', 'View changes')),
            ),
        ],
      ),
    );
  }
}
