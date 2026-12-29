import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'new_rule.dart';
import 'rule_tile.dart';

/// 可独立嵌入宿主页面的规则管理列表，与代码调用共享规则及命中次数。
final class NetMockRuleList extends StatelessWidget {
  /// 省略 [controller] 时展示当前 isolate 的默认实例。
  const NetMockRuleList({super.key, this.controller});

  /// 列表操作的目标，组件卸载时不改变对应实例的生命周期。
  final NetCorgiController? controller;

  /// 合并读取规则列表和当前版本最近一次有记录的执行结果。
  @override
  Widget build(BuildContext context) {
    if (!NetCorgiController.buildEnabled) return const SizedBox.shrink();
    final source = controller ?? NetCorgiController.shared;
    return ListenableBuilder(
      listenable: source,
      builder: (context, _) {
        if (!source.active) return const SizedBox.shrink();
        final rules = source.rules;
        final latest = <(String, int), RuleResult>{};
        for (final record in source.records) {
          if (record.result case final result?) {
            latest[(result.id, result.version)] ??= result;
          }
        }
        return Material(
          color: Colors.transparent,
          child: ReorderableListView.builder(
            key: ValueKey(source.generation),
            buildDefaultDragHandles: false,
            header: _RuleHeader(source: source, rules: rules),
            itemCount: rules.length,
            onReorderItem: (from, to) {
              // 拖动期间代码可能增删规则，不能再按旧下标移动其他项。
              final current = source.rules;
              if (current.length == rules.length &&
                  from < current.length &&
                  to < current.length &&
                  current[from].id == rules[from].id &&
                  current[to].id == rules[to].id) {
                source.moveRule(from, to);
              }
            },
            itemBuilder: (context, index) {
              final rule = rules[index];
              return RuleTile(
                key: ValueKey(rule.id),
                source: source,
                rule: rule,
                index: index,
                count: rules.length,
                failure: latest[(rule.id, rule.version)]?.reason,
              );
            },
          ),
        );
      },
    );
  }
}

/// 列出当前生效的规则数、干预总开关和创建入口。
final class _RuleHeader extends StatelessWidget {
  /// 取列表当前显示的同一份规则快照。
  const _RuleHeader({required this.source, required this.rules});

  /// 总开关所属的控制器。
  final NetCorgiController source;

  /// 包括已耗尽及手动关闭的规则。
  final List<Rule> rules;

  /// 独立的列表也能创建规则，内容仅在新路由存活期间保留。
  void _create(BuildContext context) {
    final generation = source.generation;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NewRulePage(source: source, generation: generation),
      ),
    );
  }

  /// 将总开关和入口放在可滚动区域中，兼容软键盘与大字体。
  @override
  Widget build(BuildContext context) {
    final config = source.config;
    final canRewrite = config.enableRewrite && !config.strictMock;
    final enabled = source.mockEnabled;
    final active = rules.where(source.isRuleActive).length;
    final theme = Theme.of(context);
    final transient = source.transientRuleCount;
    final message = switch (source.storageStatus) {
      RuleStorageStatus.memory => null,
      RuleStorageStatus.saving => context.nc('正在保存规则…', 'Saving rules…'),
      RuleStorageStatus.unavailable => context.nc(
        '读取失败，本次仅使用内存，原存档保留。',
        'Cannot read storage. Using memory only.',
      ),
      RuleStorageStatus.failed => context.nc(
        '未能保存，重启可能恢复旧规则。',
        'Save failed. Previous rules may return.',
      ),
      RuleStorageStatus.saved when transient > 0 => context.nc(
        '$transient 条含回调或敏感数据的规则仅本次有效。',
        '$transient rules with callbacks or sensitive data are temporary.',
      ),
      RuleStorageStatus.saved => context.nc(
        '规则已保存，重启后自动恢复',
        'Saved. Rules will reload on restart.',
      ),
    };
    return Column(
      children: [
        if (message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(message, style: theme.textTheme.bodySmall),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            spacing: 12,
            children: [
              Switch(
                key: const Key('toggle-rules'),
                value: enabled,
                onChanged: (value) =>
                    value ? source.enableMock() : source.disableMock(),
              ),
              Expanded(
                child: Text(
                  enabled
                      ? context.nc('$active 条规则生效中', '$active active')
                      : context.nc('干预已暂停', 'Rules paused'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              FilledButton.tonalIcon(
                key: const Key('add-rule'),
                onPressed: config.enableMock || canRewrite
                    ? () => _create(context)
                    : null,
                icon: const Icon(Icons.add_rounded),
                label: Text(context.nc('新增', 'Add')),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              config.strictMock
                  ? context.nc(
                      '严格模式始终禁止传输',
                      'Strict mode always blocks network access',
                    )
                  : context.nc(
                      '优先级高的规则先匹配，同级按列表顺序执行。',
                      'Higher priority wins. Drag to reorder ties.',
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        if (rules.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              context.nc(
                '暂无规则，可从响应编辑器保存或手动新增。',
                'No rules yet. Add one here or save a response.',
              ),
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}
