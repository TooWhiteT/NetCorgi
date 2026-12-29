part of 'editor.dart';

/// 确认规则范围、动作和生效次数的保存面板。
class _SaveSheet extends StatefulWidget {
  /// 操作 [draft]，关闭面板不丢失原编辑内容。
  const _SaveSheet({required this.draft});

  /// 即将保存的草稿。
  final ResponseDraft draft;

  /// 创建当前面板的设置状态。
  @override
  State<_SaveSheet> createState() => _SaveSheetState();
}

/// 只保存本次选择，不缓存历史规则或凭据。
class _SaveSheetState extends State<_SaveSheet> {
  /// 默认优先选择在本地完成的 Mock。
  late bool _rewrite = !widget.draft.controller.config.enableMock;

  /// 默认仅影响下一次请求。
  bool _once = true;

  /// 整段替换必须由用户明确选择。
  bool _whole = false;

  /// 当前选项对应的 HTTP 状态码。
  late String _status = (widget.draft.record.statusCode ?? 200).toString();

  /// 模拟延迟只影响本地返回。
  String _delay = '0';

  /// 不沿用包含凭据的完整头，媒体类型取自已脱敏快照。
  late String _type = widget.draft.snapshot.contentType ?? 'application/json';

  /// 保存失败时在面板内显示提示，不关闭编辑器。
  DraftIssue? _error;

  /// 保存期间阻止重复注册同一条规则。
  bool _saving = false;

  /// 向控制器注册规则，等待本轮存储完成再关闭面板。
  Future<void> _confirm() async {
    if (_saving) return;
    try {
      widget.draft.save(
        rewrite: _rewrite,
        once: _once,
        whole: _whole,
        statusCode: int.tryParse(_status) ?? -1,
        delayMs: int.tryParse(_delay) ?? -1,
        contentType: _type.trim(),
      );
      _saving = true;
      await widget.draft.controller.flushRules();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } on DraftIssue catch (error) {
      setState(() => _error = error);
    }
  }

  /// 根据调用能力展示可用操作，严格模式禁止依赖真实传输的改写。
  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final record = draft.record;
    final config = draft.controller.config;
    final theme = Theme.of(context);
    final uri = record.uri;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.nc('保存规则', 'Save rule'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              '${record.client} · ${record.method} ${uri.scheme}://${uri.host}:${uri.port}${uri.path}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: [
                ChoiceChip(
                  key: const Key('nc-editor-mock'),
                  label: const Text('Mock'),
                  selected: !_rewrite,
                  onSelected: config.enableMock
                      ? (_) => setState(() {
                          _rewrite = false;
                          _error = null;
                        })
                      : null,
                ),
                ChoiceChip(
                  key: const Key('nc-editor-rewrite'),
                  label: const Text('Rewrite'),
                  selected: _rewrite,
                  onSelected: config.enableRewrite && !config.strictMock
                      ? (_) => setState(() {
                          _rewrite = true;
                          _error = null;
                        })
                      : null,
                ),
              ],
            ),
            Text(
              _rewrite
                  ? context.nc(
                      '请求仍会到达服务器，仅修改收到的正文。',
                      'Requests still reach the server. Only the response body changes.',
                    )
                  : context.nc(
                      '在本地返回完整的模拟响应。',
                      'Return the mock response locally.',
                    ),
              style: theme.textTheme.bodySmall,
            ),
            Wrap(
              spacing: 10,
              children: [
                ChoiceChip(
                  key: const Key('nc-editor-once'),
                  label: Text(context.nc('仅一次', 'Once')),
                  selected: _once,
                  onSelected: (_) => setState(() => _once = true),
                ),
                ChoiceChip(
                  key: const Key('nc-editor-always'),
                  label: Text(context.nc('持续生效', 'Always')),
                  selected: !_once,
                  onSelected: (_) => setState(() => _once = false),
                ),
              ],
            ),
            if (_rewrite)
              SwitchListTile(
                key: const Key('nc-editor-whole'),
                contentPadding: EdgeInsets.zero,
                value: _whole,
                onChanged: (value) => setState(() {
                  _whole = value;
                  _error = null;
                }),
                title: Text(context.nc('整段替换正文', 'Replace whole body')),
                subtitle: Text(
                  context.nc(
                    '默认只改动编辑过的字段',
                    'By default, only edited fields change',
                  ),
                ),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('nc-editor-status'),
                      initialValue: _status,
                      onChanged: (value) => _status = value,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.nc('状态码', 'Status'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      key: const Key('nc-editor-delay'),
                      initialValue: _delay,
                      onChanged: (value) => _delay = value,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.nc('延迟（毫秒）', 'Delay (ms)'),
                      ),
                    ),
                  ),
                ],
              ),
              TextFormField(
                key: const Key('nc-editor-type'),
                initialValue: _type,
                onChanged: (value) => _type = value,
                decoration: InputDecoration(
                  labelText: context.nc('内容类型', 'Content type'),
                ),
              ),
            ],
            if (_error case final error?)
              Text(
                error.label(context),
                key: const Key('nc-editor-rule-error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('nc-editor-confirm'),
              onPressed: _confirm,
              child: Text(context.nc('保存规则', 'Save rule')),
            ),
          ],
        ),
      ),
    );
  }
}
