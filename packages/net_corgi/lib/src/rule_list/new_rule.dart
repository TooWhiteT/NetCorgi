import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import '../editor/response_draft.dart';
import 'rule_input.dart';

/// 在当前导航栈中创建规则，停用或重建实例时卸载旧表单。
final class NewRulePage extends StatelessWidget {
  /// 记录打开页面时的 [generation]，防止草稿传播到新实例。
  const NewRulePage({
    super.key,
    required this.source,
    required this.generation,
  });

  /// 注册规则的目标。
  final NetCorgiController source;

  /// 打开表单时的实例代数。
  final int generation;

  /// 返回后不保留旧输入，关闭检查器时不允许继续提交。
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source,
    builder: (context, _) {
      if (!source.active || generation != source.generation) {
        return Scaffold(
          appBar: AppBar(),
          body: Center(child: Text(context.nc('检查器已重置', 'Inspector reset'))),
        );
      }
      return ScaffoldMessenger(
        child: _RuleForm(source: source, generation: generation),
      );
    },
  );
}

/// 仅在页面存活且目标实例未变化时保存手动输入。
final class _RuleForm extends StatefulWidget {
  /// 绑定本次提交的目标和代数。
  const _RuleForm({required this.source, required this.generation});

  /// 当前控制器。
  final NetCorgiController source;

  /// 保存时再次核对的代数。
  final int generation;

  /// 维护路由内独立的合成草稿。
  @override
  State<_RuleForm> createState() => _RuleFormState();
}

/// 保存前将文本交给规则输入模型校验，失败时留在当前页面。
final class _RuleFormState extends State<_RuleForm> {
  /// 优先选择本地响应。
  late final _input = RuleInput(
    widget.source.config.enableMock ? RuleAction.mock : RuleAction.rewrite,
  );

  /// 等待存储时避免重复新增。
  bool _saving = false;

  /// 等待本轮存储完成再返回上层列表。
  Future<void> _save() async {
    if (_saving) return;
    final source = widget.source;
    if (!source.active || widget.generation != source.generation) return;
    try {
      source.add(_input.toRule());
      _saving = true;
      await source.flushRules();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } on RuleInputIssue catch (issue) {
      _report(issue);
    } on FormatException {
      _report(RuleInputIssue.address);
    } on ArgumentError {
      _report(
        _input.action == RuleAction.rewrite
            ? RuleInputIssue.fields
            : RuleInputIssue.capacity,
      );
    } on StateError {
      _report(RuleInputIssue.capacity);
    }
  }

  /// 限制同屏错误提示数量，禁止将输入原文或解析异常带出页面。
  void _report(RuleInputIssue issue) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(issue.label(context))));
  }

  /// 在键盘上方保留滚动区域，保存按钮始终位于顶栏。
  @override
  Widget build(BuildContext context) {
    final config = widget.source.config;
    final rewrite = _input.action == RuleAction.rewrite;
    final actions = {
      if (config.enableMock) RuleAction.mock: 'Mock',
      if (config.enableRewrite && !config.strictMock)
        RuleAction.rewrite: 'Rewrite',
      if (config.enableMock) ...{
        RuleAction.timeout: context.nc('超时', 'Timeout'),
        RuleAction.connection: context.nc('连接失败', 'Offline'),
      },
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(context.nc('新增规则', 'New rule')),
        actions: [
          TextButton(
            key: const Key('save-rule'),
            onPressed: _save,
            child: Text(context.nc('保存', 'Save')),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final action in actions.entries)
                    ChoiceChip(
                      key: Key('rule-action-${action.key.name}'),
                      label: Text(action.value),
                      selected: action.key == _input.action,
                      showCheckmark: false,
                      onSelected: (_) =>
                          setState(() => _input.action = action.key),
                    ),
                ],
              ),
              if (rewrite)
                Text(
                  context.nc(
                    '请求仍会发送至服务器，仅修改返回的字段。',
                    'The request still reaches the server. Only response fields change.',
                  ),
                ),
              _RuleFields(_input),
            ],
          ),
        ),
      ),
    );
  }
}

/// 表单中的匹配范围、命中次数与动作参数。
final class _RuleFields extends StatelessWidget {
  /// 编辑同一份合成输入，切换动作时保留已填写的字段。
  const _RuleFields(this._input);

  /// 用户输入的规则草稿。
  final RuleInput _input;

  /// 文本控制器由表单字段内部管理，切换动作时按标识隔离输入。
  Widget _field(
    String id,
    String label,
    String value,
    ValueChanged<String> update, {
    bool number = false,
    bool json = false,
    String? hint,
  }) => TextFormField(
    key: Key('rule-$id'),
    initialValue: value,
    onChanged: update,
    maxLength: json
        ? ResponseDraft.maxChars
        : id == 'address'
        ? 4096
        : 128,
    minLines: json ? 3 : 1,
    maxLines: json ? 8 : 1,
    enableSuggestions: false,
    autocorrect: false,
    smartQuotesType: SmartQuotesType.disabled,
    smartDashesType: SmartDashesType.disabled,
    keyboardType: number
        ? TextInputType.numberWithOptions(signed: id == 'priority')
        : null,
    decoration: InputDecoration(
      labelText: label,
      helperText: hint,
      helperMaxLines: 3,
      border: const OutlineInputBorder(),
      counterText: '',
    ),
  );

  /// 根据动作展示合适的字段，不需要原始请求或响应。
  @override
  Widget build(BuildContext context) {
    final rewrite = _input.action == RuleAction.rewrite;
    final mock = _input.action == RuleAction.mock;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _field(
          'address',
          context.nc('地址或路径', 'URL or path'),
          _input.address,
          (value) => _input.address = value,
          hint: context.nc(
            '如 /products，仅填写路径会匹配所有域名。',
            'A path like /products matches every host.',
          ),
        ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: _field(
                'method',
                context.nc('方法', 'Method'),
                _input.method,
                (value) => _input.method = value,
              ),
            ),
            Expanded(
              child: _field(
                'client',
                context.nc('客户端（选填）', 'Client (optional)'),
                _input.client,
                (value) => _input.client = value,
              ),
            ),
          ],
        ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: _field(
                'times',
                context.nc('次数（空为不限）', 'Count (optional)'),
                _input.times,
                (value) => _input.times = value,
                number: true,
              ),
            ),
            Expanded(
              child: _field(
                'priority',
                context.nc('优先级', 'Priority'),
                _input.priority,
                (value) => _input.priority = value,
                number: true,
              ),
            ),
          ],
        ),
        if (!rewrite)
          Row(
            spacing: 12,
            children: [
              if (mock)
                Expanded(
                  child: _field(
                    'status',
                    context.nc('状态码', 'Status'),
                    _input.status,
                    (value) => _input.status = value,
                    number: true,
                  ),
                ),
              Expanded(
                child: _field(
                  'delay',
                  context.nc('延迟（毫秒）', 'Delay (ms)'),
                  _input.delay,
                  (value) => _input.delay = value,
                  number: true,
                ),
              ),
            ],
          ),
        if (mock || rewrite)
          _field(
            'body',
            rewrite ? context.nc('字段映射', 'Field map') : 'JSON',
            _input.body,
            (value) => _input.body = value,
            json: true,
            hint: rewrite ? '{"data.items[0].price": 19}' : null,
          ),
      ],
    );
  }
}

/// 表单本地化错误说明。
extension _IssueLabel on RuleInputIssue {
  /// 提供能够指导修正的中英文提示。
  String label(BuildContext context) => switch (this) {
    RuleInputIssue.address => context.nc(
      '请输入 HTTP 地址或以 / 开头的路径',
      'Enter an HTTP URL or a path starting with /',
    ),
    RuleInputIssue.method => context.nc('请输入请求方法', 'Enter a request method'),
    RuleInputIssue.numbers => context.nc(
      '次数应为正整数，优先级为整数，延迟不能为负',
      'Check count, priority and delay',
    ),
    RuleInputIssue.status => context.nc(
      '状态码应为 100 至 599',
      'Use a status from 100 to 599',
    ),
    RuleInputIssue.body => context.nc('请输入有效的 JSON', 'Enter valid JSON'),
    RuleInputIssue.fields => context.nc(
      '请输入有效的字段路径与值',
      'Enter valid field paths and values',
    ),
    RuleInputIssue.masked => context.nc('请替换脱敏标记', 'Replace masked values'),
    RuleInputIssue.capacity => context.nc('规则超出容量限制', 'Rule limit exceeded'),
  };
}
