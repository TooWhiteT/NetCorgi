import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import 'definition.dart';

/// 导出选择与最终副本复用同一条目，排除项从不取本机原值。
final class ExportItem extends StatelessWidget {
  /// [item] 为空表示用户已经取消勾选。
  const ExportItem({
    super.key,
    required this.id,
    required this.item,
    required this.inspect,
    required this.select,
    required this.edit,
  });

  /// 仅用于识别不可展示或已取消选择的本机项。
  final String id;

  /// 当前所选的安全副本。
  final MockExportItem? item;

  /// 展开定义前由所属页面复核当前策略。
  final VoidCallback inspect;

  /// 确认阶段不允许原地更新勾选状态。
  final ValueChanged<bool>? select;

  /// 编辑仅属于导出副本的缺失条件和候选键。
  final VoidCallback? edit;

  /// 键冲突和不可导出的情况分别说明，不回显不合法的输入。
  String _reason(BuildContext context) => switch (item?.state) {
    MockExportState.needsScope => context.nc(
      '缺少范围，未补齐将跳过',
      'Missing scope. Skipped until completed.',
    ),
    MockExportState.invalidKey => context.nc(
      '外部键无效或重复，请修改或取消勾选',
      'Invalid or duplicate key. Edit or deselect.',
    ),
    MockExportState.excluded =>
      item?.reason == 'incompatible'
          ? context.nc('已排除，不兼容的动作', 'Excluded. Incompatible action.')
          : context.nc(
              '已排除，隐私或格式限制',
              'Excluded. Privacy or format restriction.',
            ),
    _ => context.nc('未选择', 'Not selected'),
  };

  /// 导出副本的开关指新表导入后的状态，已用次数不写入文件。
  @override
  Widget build(BuildContext context) {
    final draft = item?.draft;
    final title = Text(draft?.definition.name ?? id);
    final subtitle = Text(
      draft == null
          ? _reason(context)
          : '${draft.key} · ${draft.enabled ? context.nc("开启", "On") : context.nc("关闭", "Off")}',
    );
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (select != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                key: Key('export-$id'),
                title: title,
                subtitle: subtitle,
                value: item != null,
                onChanged: (value) => select!(value!),
              )
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: title,
                subtitle: subtitle,
              ),
            if (draft != null)
              DefinitionView(
                rule: draft.definition,
                scenario: draft.scenario,
                inspect: inspect,
                label: context.nc('预览副本', 'Review copy'),
              ),
            if (item != null && edit != null)
              TextButton(
                key: Key('edit-$id'),
                onPressed: edit,
                child: Text(context.nc('补充或修改副本', 'Edit copy')),
              ),
          ],
        ),
      ),
    );
  }
}
