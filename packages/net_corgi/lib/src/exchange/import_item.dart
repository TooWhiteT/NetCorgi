import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import 'definition.dart';

/// 一条文件规则的差异、确认要求与本机保留状态。
final class ImportItem extends StatelessWidget {
  /// 所有选择交给 [revise] 重算，不在组件里改写规则。
  const ImportItem({
    super.key,
    required this.item,
    required this.inspect,
    required this.revise,
  });

  /// 核心校验过的安全预览。
  final MockImportItem item;

  /// 展开定义前由所属页面复核当前策略。
  final VoidCallback inspect;

  /// 当前外部键的完整新选择。
  final ValueChanged<MockImportChoice> revise;

  /// 同键更新不修改原有开关，范围与耗尽确认彼此独立。
  void _change({bool? selected, bool? enabled, bool? scope, bool? resume}) {
    revise(
      MockImportChoice(
        selected: selected ?? true,
        enabled: enabled,
        confirmScope:
            scope ??
            (item.proposed != null &&
                item.scopeChanged &&
                !item.needsScopeConfirmation),
        confirmReactivation:
            resume ??
            (item.proposed != null &&
                item.reactivates &&
                !item.needsReactivationConfirmation),
      ),
    );
  }

  /// 将互斥的操作和保留原因区分开。
  String _action(BuildContext context) => switch (item.action) {
    MockImportAction.unchanged => context.nc('未变化', 'Unchanged'),
    MockImportAction.update => context.nc('更新', 'Update'),
    MockImportAction.add => context.nc('新增', 'Add'),
    MockImportAction.skip => switch (item.skipReason) {
      'hidden' || 'incompatible' => context.nc(
        '本机项不可比较，已跳过',
        'Local rule unavailable. Skipped.',
      ),
      'manual_duplicate' => context.nc(
        '手建项相同，可另存',
        'Manual duplicate. Add separately.',
      ),
      'keep_local' => context.nc('保留本机', 'Keep local'),
      _ => context.nc('跳过', 'Skip'),
    },
  };

  /// 即使尚未选择更新，也按保留的本机命中数预告调整后的剩余次数。
  String _remaining() {
    final limit = item.draft.definition.times;
    if (limit == null) return '∞';
    if (item.exceedsHits) return '0';
    return (limit - item.current!.hits).toString();
  }

  /// 分开展示是否导入和导入后的单条开关，旧值只取自允许展示的差异。
  @override
  Widget build(BuildContext context) {
    final draft = item.draft;
    final old = item.current;
    final next = item.proposed;
    final changed =
        item.action == MockImportAction.update ||
        item.action == MockImportAction.add;
    final selectable =
        item.action != MockImportAction.unchanged &&
        item.skipReason != 'hidden' &&
        item.skipReason != 'incompatible';
    final key = draft.key;
    final theme = Theme.of(context);
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _action(context),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            Text(draft.definition.name, style: theme.textTheme.titleMedium),
            Text(key, style: theme.textTheme.bodySmall),
            if (old != null && old.scenario != draft.scenario)
              Text(
                context.nc(
                  '场景变更 · ${old.scenario ?? "未设置"} → ${draft.scenario ?? "未设置"}',
                  'Scenario change · ${old.scenario ?? "Not set"} → ${draft.scenario ?? "Not set"}',
                ),
              ),
            if (item.position case final position?)
              Text(
                context.nc(
                  '列表第 ${position + 1} 项',
                  'List position ${position + 1}',
                ),
              ),
            if (old != null) ...[
              Text(
                context.nc(
                  '本机${old.enabled ? "已开启" : "已关闭"} · 已用 ${old.hits} · 剩余 ${old.remaining ?? "∞"}',
                  'Local ${old.enabled ? "on" : "off"} · Used ${old.hits} · Left ${old.remaining ?? "∞"}',
                ),
              ),
              if (item.switchDiffers)
                Text(
                  context.nc(
                    '开关不同，保留本机设置',
                    'Switch differs. Keep local setting.',
                  ),
                ),
              if (item.action != MockImportAction.unchanged)
                DefinitionView(
                  rule: old,
                  scenario: old.scenario,
                  inspect: inspect,
                  label: context.nc('本机定义', 'Local definition'),
                ),
            ],
            DefinitionView(
              rule: draft.definition,
              scenario: draft.scenario,
              inspect: inspect,
              label: context.nc('文件定义', 'File definition'),
            ),
            if (selectable)
              CheckboxListTile(
                key: Key('include-$key'),
                contentPadding: EdgeInsets.zero,
                value: changed,
                title: Text(context.nc('勾选导入', 'Include')),
                onChanged: (value) => _change(selected: value),
              ),
            if (item.action == MockImportAction.add && next != null)
              SwitchListTile(
                key: Key('enable-$key'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.nc('导入后开启', 'Enable after import')),
                subtitle: item.disabledByConflict
                    ? Text(
                        context.nc(
                          '与本机规则重叠，默认关闭',
                          'Overlaps with a local rule. Off by default.',
                        ),
                      )
                    : null,
                value: next.enabled,
                onChanged: (value) => _change(enabled: value),
              ),
            if (item.timesChanged)
              Text(
                context.nc(
                  '次数调整后剩余 ${_remaining()} 次',
                  'Remaining after change: ${_remaining()}',
                ),
              ),
            if (item.exceedsHits)
              Text(
                context.nc(
                  '新上限低于已用次数，无法更新。',
                  'Limit below uses. Cannot update.',
                ),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (changed && item.scopeChanged)
              CheckboxListTile(
                key: Key('scope-$key'),
                contentPadding: EdgeInsets.zero,
                value: !item.needsScopeConfirmation,
                title: Text(context.nc('确认更改匹配范围', 'Accept scope change')),
                onChanged: (value) => _change(scope: value),
              ),
            if (changed && item.reactivates)
              CheckboxListTile(
                key: Key('resume-$key'),
                contentPadding: EdgeInsets.zero,
                value: !item.needsReactivationConfirmation,
                title: Text(
                  context.nc('允许耗尽项再次生效', 'Reactivate exhausted rule'),
                ),
                onChanged: (value) => _change(resume: value),
              ),
          ],
        ),
      ),
    );
  }
}
