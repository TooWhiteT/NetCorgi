import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'messages.dart';
import 'review_builder.dart';

/// 只收集导出副本缺少的条件，原规则和敏感旧值不传给表单。
final class ExportOptionsDialog extends StatefulWidget {
  /// 仅在 [owner] 的 [plan] 仍有效时展示 [item] 的候选键与 [options]。
  const ExportOptionsDialog({
    super.key,
    required this.owner,
    required this.plan,
    required this.item,
    required this.options,
  });

  /// 接收当前页面的隐私和生命周期变化。
  final NetCorgiController owner;

  /// 候选键可能来自本机路径，失效后必须撤下整个表单。
  final MockExportPreview plan;

  /// 待补齐的字段名称。
  final MockExportItem item;

  /// 上次由用户输入的值。
  final MockExportOptions options;

  /// 关闭弹窗后释放字段状态。
  @override
  State<ExportOptionsDialog> createState() => _OptionsState();
}

/// 必须填全缺失范围，端口不设默认值。
final class _OptionsState extends State<ExportOptionsDialog> {
  /// 一次性保存已通过基本表单检查的字符串。
  final _form = GlobalKey<FormState>();

  /// 用户输入的范围及候选键。
  final _values = <String, String>{};

  /// 保留本轮已补齐的范围，以便继续修正外部键。
  void _submit() {
    if (!widget.plan.checkVisibility()) {
      setState(() {});
      return;
    }
    final form = _form.currentState!;
    if (!form.validate()) return;
    form.save();
    final old = widget.options;
    Navigator.pop(
      context,
      MockExportOptions(
        key: _values['key'] ?? old.key,
        method: _values['method'] ?? old.method,
        scheme: _values['scheme'] ?? old.scheme,
        host: _values['host'] ?? old.host,
        path: _values['path'] ?? old.path,
        port: int.tryParse(_values['port'] ?? '') ?? old.port,
        client: _values['client'] ?? old.client,
      ),
    );
  }

  /// 弹窗是独立路由，底层页面重建时不会自动撤销已填入的候选键。
  @override
  Widget build(BuildContext context) => ReviewBuilder(
    listenable: widget.owner,
    builder: (context, _) {
      if (widget.plan.checkVisibility()) return _fields(context);
      return AlertDialog(
        content: Text(expiredMessage(context)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.nc('关闭', 'Close')),
          ),
        ],
      );
    },
  );

  /// 展示可编辑的补充项，核心随后复核目标和隐私。
  Widget _fields(BuildContext context) {
    final options = widget.options;
    final initial = {
      'method': options.method,
      'host': options.host,
      'scheme': options.scheme,
      'path': options.path,
      'port': options.port?.toString(),
      'client': options.client,
      'key': options.key ?? widget.item.candidateKey,
    };
    final fields = {
      ...widget.item.missing,
      for (final entry in initial.entries)
        if (entry.key != 'key' && entry.value != null) entry.key,
      if (widget.item.keyEditable) 'key',
    };
    return AlertDialog(
      title: Text(context.nc('补充导出副本', 'Edit export copy')),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.nc(
                '仅此副本生效，请确认匹配范围。',
                'Confirm the scope for this copy only.',
              ),
            ),
            for (final field in fields)
              TextFormField(
                key: Key('mock-option-$field'),
                initialValue: initial[field],
                decoration: InputDecoration(labelText: field),
                autocorrect: false,
                enableSuggestions: false,
                maxLength: field == 'path' ? 4096 : 253,
                validator: (text) {
                  if (text == null || text.trim().isEmpty) {
                    return context.nc('请填写', 'Required');
                  }
                  if (field == 'port') {
                    final value = int.tryParse(text);
                    if (value == null || value < 1 || value > 65535) {
                      return '1–65535';
                    }
                  }
                  return null;
                },
                onSaved: (value) => _values[field] = value!.trim(),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.nc('取消', 'Cancel')),
        ),
        FilledButton(
          key: const Key('mock-option-confirm'),
          onPressed: _submit,
          child: Text(context.nc('确认范围', 'Confirm scope')),
        ),
      ],
    );
  }
}
