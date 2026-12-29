part of 'editor.dart';

/// 提供 JSON 草稿编辑、格式化和定位。
class _JsonInput extends StatefulWidget {
  /// 绑定共享的 [draft]。
  const _JsonInput({required this.draft});

  /// 当前草稿。
  final ResponseDraft draft;

  /// 为文本编辑和搜索创建局部状态。
  @override
  State<_JsonInput> createState() => _JsonInputState();
}

/// 仅在文本视图挂载期间持有编辑控制器和选区。
class _JsonInputState extends State<_JsonInput> {
  /// 编辑框控制器。
  late final _input = TextEditingController(text: widget.draft.text);

  /// 为搜索命中和语法错误定位光标。
  final _focus = FocusNode();

  /// 保存搜索词，离开编辑器时释放。
  final _query = TextEditingController();

  /// 是否显示搜索框。
  bool _searching = false;

  /// 搜索不到文本时的提示状态。
  bool _noMatch = false;

  /// 格式化或树操作后同步文本，普通输入不覆盖选区及输入法组合区。
  @override
  void didUpdateWidget(_JsonInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_input.text != widget.draft.text) _input.text = widget.draft.text;
  }

  /// 释放全部输入状态。
  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  /// 定位解析器的 UTF-16 偏移或搜索命中，允许指向文本末尾。
  void _select(int start, int end) {
    _focus.requestFocus();
    _input.selection = TextSelection(baseOffset: start, extentOffset: end);
  }

  /// 搜索时从选区之后开始，到末尾后回绕。
  void _next() {
    final term = _query.text;
    if (term.isEmpty) return;
    final start = _input.selection.end.clamp(0, _input.text.length);
    var hit = _input.text.indexOf(term, start);
    if (hit < 0) hit = _input.text.indexOf(term);
    setState(() => _noMatch = hit < 0);
    if (hit >= 0) _select(hit, hit + term.length);
  }

  /// 格式化后仍使用同一草稿。
  void _format() {
    try {
      widget.draft.format();
    } on DraftIssue catch (issue) {
      _showIssue(context, issue);
    }
  }

  /// 给出可点击的错误行列，或当前隐私限制。
  Widget _status() {
    final draft = widget.draft;
    final offset = draft.offset;
    final issue = draft.record.pathHidden ? DraftIssue.hiddenPath : draft.issue;
    final String text;
    if (issue != null) {
      text = issue.label(context);
    } else if (draft.needsInput) {
      text = context.nc('原文不完整，仅保存合成数据', 'Synthetic data only');
    } else if (draft.snapshot.bodyRedacted) {
      text = context.nc('部分字段已脱敏', 'Some fields masked');
    } else {
      text = draft.record.uri.path;
    }
    if (offset == null) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: issue == null ? null : Theme.of(context).colorScheme.error,
        ),
      );
    }
    final before = draft.text.substring(0, offset);
    final line = '\n'.allMatches(before).length + 1;
    final column = offset - before.lastIndexOf('\n');
    return TextButton(
      key: const Key('nc-editor-error'),
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.error,
      ),
      onPressed: () => _select(offset, offset),
      child: Text(
        '$text  $line:$column',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// 搜索框与格式化控件共享同一行，为小屏键盘保留输入区域。
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: _searching
                    ? TextField(
                        key: const Key('nc-editor-query'),
                        controller: _query,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _next(),
                        decoration: InputDecoration(
                          hintText: context.nc('查找文本', 'Find text'),
                          suffixText: _noMatch
                              ? context.nc('无匹配', 'No matches')
                              : null,
                        ),
                      )
                    : _status(),
              ),
              if (_searching)
                IconButton(
                  key: const Key('nc-editor-next'),
                  tooltip: context.nc('下一项', 'Next'),
                  onPressed: _next,
                  icon: const Icon(Icons.arrow_downward),
                )
              else
                IconButton(
                  key: const Key('nc-editor-format'),
                  tooltip: context.nc('格式化', 'Format'),
                  onPressed: widget.draft.issue == null ? _format : null,
                  icon: const Icon(Icons.format_align_left),
                ),
              IconButton(
                key: const Key('nc-editor-search'),
                tooltip: _searching
                    ? context.nc('关闭', 'Close')
                    : context.nc('搜索', 'Search'),
                onPressed: () => setState(() {
                  _searching = !_searching;
                  _noMatch = false;
                }),
                icon: Icon(_searching ? Icons.close : Icons.search),
              ),
            ],
          ),
        ),
        Expanded(
          child: TextField(
            key: const Key('nc-editor-json'),
            controller: _input,
            focusNode: _focus,
            expands: true,
            minLines: null,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            enableSuggestions: false,
            autocorrect: false,
            smartQuotesType: SmartQuotesType.disabled,
            smartDashesType: SmartDashesType.disabled,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
              height: 1.5,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              filled: true,
              contentPadding: EdgeInsets.all(16),
            ),
            onChanged: widget.draft.input,
          ),
        ),
      ],
    );
  }
}
