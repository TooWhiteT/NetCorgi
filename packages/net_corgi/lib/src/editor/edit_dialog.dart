part of 'editor.dart';

/// 所选字段的编辑器。新增到数组时允许指定插入下标。
class _EditDialog extends StatefulWidget {
  /// 保存 [path]，新增时 [value] 表示所属的对象或数组。
  const _EditDialog({
    required this.path,
    required this.value,
    required this.add,
  });

  /// 编辑位置或新增容器。
  final List<Object> path;

  /// 目标当前的值。
  final Object? value;

  /// 指示是否正在新增键或元素。
  final bool add;

  /// 创建临时输入状态。
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

/// 局部编辑完成校验后才返回新的 JSON 操作。
class _EditDialogState extends State<_EditDialog> {
  /// 数组新增时默认追加到末尾。
  bool get _array => widget.add && widget.value is List<Object?>;

  /// 已有字符串使用普通文本框，无需用户手写引号。
  bool get _plain => !widget.add && widget.value is String;

  /// 已有数字使用带小数点和负号的输入控件。
  bool get _number => !widget.add && widget.value is num;

  /// 新键或数组下标。
  late String _key = _array
      ? (widget.value as List<Object?>).length.toString()
      : '';

  /// 输入的普通文本或 JSON 片段。
  late String _text = widget.add
      ? ''
      : _plain
      ? widget.value as String
      : jsonEncode(widget.value);

  /// 仅展示可本地化的错误原因。
  DraftIssue? _error;

  /// 保留原始键名，索引须为非负整数。
  Object _target() {
    if (!_array) {
      if ((widget.value as Map<String, Object?>).containsKey(_key)) {
        throw DraftIssue.incompatible;
      }
      return _key;
    }
    final index = int.tryParse(_key);
    if (index == null ||
        index < 0 ||
        index > (widget.value as List<Object?>).length) {
      throw DraftIssue.incompatible;
    }
    return index;
  }

  /// 在独立输入中先校验语法，禁止非法值污染草稿。
  void _submit() {
    try {
      if (_text.length > ResponseDraft.maxChars) throw DraftIssue.limit;
      final result = _plain ? _text : ResponseDraft.decode(_text);
      if (_number && result is! num) throw DraftIssue.incompatible;
      final edit = widget.add
          ? JsonEdit.add([...widget.path, _target()], result)
          : JsonEdit.replace(widget.path, result);
      Navigator.of(context).pop(edit);
    } on FormatException {
      setState(() => _error = DraftIssue.invalid);
    } on DraftIssue catch (issue) {
      setState(() => _error = issue);
    } on ArgumentError {
      setState(() => _error = DraftIssue.incompatible);
    }
  }

  /// 按值类型选择输入方式，取消时丢弃本弹窗内容。
  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.add ? context.nc('新增', 'Add') : context.nc('编辑值', 'Edit value'),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.add)
            TextFormField(
              key: const Key('nc-tree-key'),
              initialValue: _key,
              onChanged: (value) => _key = value,
              keyboardType: _array ? TextInputType.number : TextInputType.text,
              decoration: InputDecoration(
                labelText: _array
                    ? context.nc('下标', 'Index')
                    : context.nc('键名', 'Key'),
              ),
            ),
          TextFormField(
            key: const Key('nc-tree-value'),
            initialValue: _text,
            onChanged: (value) => _text = value,
            autocorrect: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            keyboardType: _number
                ? const TextInputType.numberWithOptions(
                    signed: true,
                    decimal: true,
                  )
                : TextInputType.multiline,
            maxLines: _number ? 1 : 6,
            minLines: 1,
            decoration: InputDecoration(
              labelText: _plain || _number
                  ? context.nc('值', 'Value')
                  : context.nc('JSON 值', 'JSON value'),
              hintText: _plain || _number ? null : '"abc", 19, true, null',
              errorText: _error?.label(context),
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.nc('取消', 'Cancel')),
        ),
        FilledButton(
          key: const Key('nc-tree-apply'),
          onPressed: _submit,
          child: Text(context.nc('应用', 'Apply')),
        ),
      ],
    );
  }
}
