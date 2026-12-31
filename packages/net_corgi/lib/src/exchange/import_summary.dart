import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'messages.dart';

/// 展示拟提交的整表容量和当前选择产生的竞争，不复算匹配优先级。
final class ImportSummary extends StatelessWidget {
  /// [confirm] 只确认已经看到的竞争集合。
  const ImportSummary({
    super.key,
    required this.plan,
    required this.owner,
    required this.confirm,
  });

  /// 最新导入预览。
  final MockImportPreview plan;

  /// 提供本机容量与严格模式。
  final NetCorgiController owner;

  /// 确认并存。
  final VoidCallback confirm;

  /// 只输出本批可展示的名称。其他本机项使用本地标识和类别。
  String _conflict(
    BuildContext context,
    MockConflict conflict,
    Map<String, String> names,
  ) {
    final first = names[conflict.preferredId] ?? conflict.preferredId;
    final second = names[conflict.otherId] ?? conflict.otherId;
    return '$first (${conflict.preferredKind.name}) → $second (${conflict.otherKind.name})';
  }

  /// 以候选写明的条件为样例，在整表中只选一次，不把交集里的每一对都当成结果。
  Iterable<String> _examples(
    BuildContext context,
    Map<String, String> names,
  ) sync* {
    final involved = {
      for (final pair in plan.conflicts) ...[pair.preferredId, pair.otherId],
    };
    final seen = <(String?, String, Uri)>{};
    for (final item in plan.items) {
      final rule = item.proposed;
      if (rule == null || !involved.contains(rule.id)) continue;
      final uri = Uri(
        scheme: rule.scheme,
        host: rule.host,
        port: rule.port,
        path: rule.path,
        queryParameters: rule.query,
      );
      if (!seen.add((rule.client, rule.method!, uri))) continue;
      final request = NetRequest(
        client: rule.client ?? '',
        method: rule.method!,
        uri: uri,
      );
      final result = plan.preview(request, resume: true);
      final risk = result.blockedReason != null
          ? context.nc('严格模式本地失败', 'Blocked locally')
          : result.local
          ? context.nc('本地完成', 'Local')
          : context.nc('将真实传输', 'Network request');
      final winner = names[result.id] ?? result.id ?? '—';
      final scope = rule.client == null
          ? context.nc('未指定客户端，以空名称示例', 'Assuming an empty client')
          : rule.client!;
      final description = context.nc(
        '按「${rule.name}」所列查询条件示例（$scope）',
        'Example using the listed query for ${rule.name} ($scope)',
      );
      yield '$description · $winner (${result.kind?.name ?? "—"}) · $risk';
    }
  }

  /// 超限时保留逐条调整操作。暂停时预览恢复后的顺序。
  @override
  Widget build(BuildContext context) {
    final config = owner.config.mock;
    final names = {
      for (final item in plan.items)
        if (item.proposed case final rule?) rule.id: rule.name,
    };
    final theme = Theme.of(context);
    final warning = TextStyle(color: theme.colorScheme.error);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            importCounts(context, plan.summary),
            style: theme.textTheme.titleSmall,
          ),
          Text(plan.name),
          Text(
            context.nc(
              '来源 · ${plan.source ?? "未注明"}',
              'Source · ${plan.source ?? "Unspecified"}',
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.nc(
              '规则 ${owner.rules.length} → ${plan.ruleCount} / ${config.maxRules} 条',
              'Rules ${owner.rules.length} → ${plan.ruleCount} / ${config.maxRules}',
            ),
          ),
          Text('${plan.bytes} / ${config.maxBytes} B'),
          Text(
            owner.config.strictMock
                ? context.nc(
                    '严格模式禁止传输，未匹配或选中 Rewrite 时本地失败。',
                    'Strict mode blocks unmatched requests and Rewrite locally.',
                  )
                : context.nc(
                    '未匹配或优先选中 Rewrite 时可能联网。',
                    'Unmatched requests and Rewrite may use the network.',
                  ),
          ),
          if (!plan.summary.enabled)
            Text(
              context.nc(
                '干预已暂停，以下为恢复后的顺序。',
                'Rules paused. Order shown after resuming.',
              ),
              style: warning,
            ),
          if (plan.orderDiffers)
            Text(
              context.nc(
                '文件顺序不同，保留已有顺序。',
                'File order differs. Local order retained.',
              ),
            ),
          if (plan.tooManyBytes || plan.tooManyRules || !plan.storageAccepted)
            Text(
              context.nc(
                '规则表或存档超限，请减少勾选项。',
                'Rules or storage over capacity. Select fewer items.',
              ),
              style: warning,
            ),
          if (plan.conflictCount > 0) ...[
            Text(
              context.nc(
                '条件交集内的优先顺序，共 ${plan.conflictCount} 组重叠',
                'Priority within overlap · ${plan.conflictCount} pairs',
              ),
              style: theme.textTheme.titleSmall,
            ),
            for (final example in _examples(context, names)) Text(example),
            Text(
              context.nc(
                '其他客户端或查询参数可能改变结果。以下仅列两两交集。',
                'Other clients or query parameters may change the result. Pairwise overlaps follow.',
              ),
            ),
            for (final conflict in plan.conflicts)
              Text(_conflict(context, conflict, names)),
            if (plan.conflictCount > plan.conflicts.length)
              Text(
                context.nc(
                  '仅展示前 ${plan.conflicts.length} 组',
                  'Showing first ${plan.conflicts.length} pairs',
                ),
              ),
            if (plan.conflictsConfirmed)
              Text(context.nc('已确认并存', 'Overlap accepted'))
            else
              OutlinedButton(
                key: const Key('mock-confirm-conflicts'),
                onPressed: confirm,
                child: Text(context.nc('确认以上规则并存', 'Allow overlapping rules')),
              ),
          ],
        ],
      ),
    );
  }
}
