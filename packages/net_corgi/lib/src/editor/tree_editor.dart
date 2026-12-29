part of 'editor.dart';

/// 树视图逐层展开，避免一次性构造整个 JSON 的控件。
class _TreeEditor extends StatefulWidget {
  /// 直接操作与 JSON 视图共享的 [draft]。
  const _TreeEditor({required this.draft});

  /// 共享编辑状态。
  final ResponseDraft draft;

  /// 创建当前展开路径。
  @override
  State<_TreeEditor> createState() => _TreeEditorState();
}

/// 按原始路径段向下钻取，键名里的点不作为分隔符。
class _TreeEditorState extends State<_TreeEditor> {
  /// 当前展开的对象或数组路径。
  List<Object> _path = [];

  /// 切换文本后原有路径可能失效，找不到当前节点时回到根节点。
  Object? _current() {
    Object? current = widget.draft.value;
    for (final part in _path) {
      if (part is String &&
          current is Map<String, Object?> &&
          current.containsKey(part)) {
        current = current[part];
      } else if (part is int &&
          current is List<Object?> &&
          part < current.length) {
        current = current[part];
      } else {
        _path = [];
        return widget.draft.value;
      }
    }
    return current;
  }

  /// 应用一项修改，仅在成功时同步树和 JSON。
  void _apply(JsonEdit edit) {
    try {
      widget.draft.apply(edit);
    } on DraftIssue catch (issue) {
      _showIssue(context, issue);
    }
  }

  /// 根据当前值类型打开编辑、新增键或插入元素对话框。
  Future<void> _edit(
    List<Object> path,
    Object? value, {
    bool add = false,
  }) async {
    final edit = await showDialog<JsonEdit>(
      context: context,
      useRootNavigator: false,
      builder: (context) => _EditDialog(path: path, value: value, add: add),
    );
    if (mounted && edit != null && widget.draft.active) _apply(edit);
  }

  /// 一次只生成可见的同级节点。空对象和空数组也保留新增入口。
  @override
  Widget build(BuildContext context) {
    final current = _current();
    final keys = current is Map<String, Object?> ? current.keys.toList() : null;
    final array = current is List<Object?> ? current : null;
    final count = keys?.length ?? array?.length;
    return Column(
      children: [
        ListTile(
          leading: _path.isEmpty
              ? const Icon(Icons.account_tree_outlined)
              : IconButton(
                  key: const Key('nc-tree-up'),
                  onPressed: () => setState(
                    () => _path = _path.sublist(0, _path.length - 1),
                  ),
                  icon: const Icon(Icons.arrow_upward),
                  tooltip: context.nc('上一级', 'Parent'),
                ),
          title: Text(
            _path.isEmpty ? context.nc('根节点', 'Root') : jsonEncode(_path),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count != null)
                IconButton(
                  key: const Key('nc-tree-add'),
                  tooltip: context.nc('新增', 'Add'),
                  onPressed: () => _edit(_path, current, add: true),
                  icon: const Icon(Icons.add),
                ),
              IconButton(
                key: const Key('nc-tree-edit'),
                tooltip: context.nc('编辑当前值', 'Edit value'),
                onPressed: () => _edit(_path, current),
                icon: const Icon(Icons.edit_outlined),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: count == 0
              ? Center(child: Text(array == null ? '{}' : '[]'))
              : ListView.builder(
                  key: ValueKey(_path),
                  itemCount: count ?? 1,
                  itemBuilder: (context, i) {
                    final Object part = keys?[i] ?? i;
                    final path = count == null ? _path : [..._path, part];
                    final value = current is Map<String, Object?>
                        ? current[part]
                        : array == null
                        ? current
                        : array[i];
                    return _TreeRow(
                      label: count == null
                          ? context.nc('值', 'Value')
                          : part.toString(),
                      path: path,
                      value: value,
                      onEdit: () => _edit(path, value),
                      onOpen: () => setState(() => _path = path),
                      onApply: _apply,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 单个值的类型预览和常用操作。
class _TreeRow extends StatelessWidget {
  /// 只展示当前一层的键和值。
  const _TreeRow({
    required this.label,
    required this.path,
    required this.value,
    required this.onEdit,
    required this.onOpen,
    required this.onApply,
  });

  /// 键名或下标。
  final String label;

  /// 包含当前键的路径。
  final List<Object> path;

  /// 已脱敏的草稿值。
  final Object? value;

  /// 打开对应类型的编辑表单。
  final VoidCallback onEdit;

  /// 展开子节点。
  final VoidCallback onOpen;

  /// 提交单一编辑操作。
  final ValueChanged<JsonEdit> onApply;

  /// 点击复合值进入下一层，简单值直接编辑。
  @override
  Widget build(BuildContext context) {
    final preview = switch (value) {
      Map<String, Object?> map => '{ ${map.length} }',
      List<Object?> list => '[ ${list.length} ]',
      _ => jsonEncode(value),
    };
    final branch = value is Map<String, Object?> || value is List<Object?>;
    return ListTile(
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        preview,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'monospace',
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
      onTap: branch ? onOpen : onEdit,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (branch) const Icon(Icons.chevron_right),
          if (value case final bool flag)
            Switch(
              value: flag,
              onChanged: (next) => onApply(JsonEdit.replace(path, next)),
            ),
          PopupMenuButton<String>(
            onSelected: (action) {
              switch (action) {
                case 'edit':
                  onEdit();
                case 'null':
                  onApply(JsonEdit.replace(path, null));
                case 'remove':
                  onApply(JsonEdit.remove(path));
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'edit',
                child: Text(context.nc('编辑', 'Edit')),
              ),
              PopupMenuItem(
                value: 'null',
                child: Text(context.nc('设为 null', 'Set null')),
              ),
              if (path.isNotEmpty)
                PopupMenuItem(
                  value: 'remove',
                  child: Text(context.nc('删除', 'Delete')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
