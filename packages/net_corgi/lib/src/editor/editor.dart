import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'response_draft.dart';

part 'edit_dialog.dart';
part 'json_input.dart';
part 'save_sheet.dart';
part 'tree_editor.dart';

/// 从一份脱敏快照创建草稿，保存后仅在下一次匹配的请求上生效。
class NetResponseEditor extends StatefulWidget {
  /// 以 [record] 的匹配范围和 [snapshot] 的内容创建编辑器。
  const NetResponseEditor({
    super.key,
    required this.controller,
    required this.record,
    required this.snapshot,
  });

  /// 管理规则与生命周期的实例。
  final NetCorgiController controller;

  /// 允许预填来源、方法和脱敏地址的记录。
  final RequestRecord record;

  /// 允许展示的原始或交付快照。
  final PayloadSnapshot snapshot;

  /// 创建仅在本路由存活的草稿。
  @override
  State<NetResponseEditor> createState() => _EditorState();
}

/// 协调树、文本和只读视图以及保存面板。
class _EditorState extends State<NetResponseEditor> {
  /// 所有视图共享的单份草稿。
  late ResponseDraft _draft;

  /// 初始绑定当前记录与实例。
  @override
  void initState() {
    super.initState();
    _bind();
  }

  /// 创建全新草稿，不携带其他记录的编辑内容。
  void _bind() {
    _draft = ResponseDraft(widget.controller, widget.record, widget.snapshot);
  }

  /// 复用页面切换目标时丢弃旧草稿。
  @override
  void didUpdateWidget(NetResponseEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller ||
        widget.record.id != oldWidget.record.id ||
        widget.snapshot != oldWidget.snapshot) {
      _draft.dispose();
      _bind();
    }
  }

  /// 放弃和保存都会清理当前编辑状态。
  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  /// 仅成功注册规则后才返回响应详情，取消保存面板时保留草稿。
  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final selected = _draft;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => _SaveSheet(draft: selected),
    );
    if (saved == true && mounted && _draft == selected && selected.active) {
      Navigator.of(context).pop();
    }
  }

  /// 无效 JSON 允许继续编辑，禁止保存或使用过时的解析结果。
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _draft,
      builder: (context, _) {
        if (!_draft.active) return const SizedBox.shrink();
        final ready = _draft.issue == null && !widget.record.pathHidden;
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: Text(context.nc('编辑响应', 'Edit response')),
              actions: [
                TextButton(
                  key: const Key('nc-editor-save'),
                  onPressed: ready ? _save : null,
                  child: Text(context.nc('保存', 'Save')),
                ),
              ],
              bottom: TabBar(
                onTap: (_) => FocusScope.of(context).unfocus(),
                tabs: const [
                  Tab(text: 'JSON'),
                  Tab(text: 'Tree'),
                  Tab(text: 'Raw'),
                ],
              ),
            ),
            body: SafeArea(
              child: TabBarView(
                children: [
                  _JsonInput(draft: _draft),
                  if (_draft.issue == null)
                    _TreeEditor(draft: _draft)
                  else
                    Center(child: Text(_draft.issue!.label(context))),
                  _RawPreview(draft: _draft),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 仅展示当前草稿内容，纯文本正文不额外加引号。
class _RawPreview extends StatelessWidget {
  /// 在切换到只读视图时按需构建。
  const _RawPreview({required this.draft});

  /// 当前共享草稿。
  final ResponseDraft draft;

  /// 无效 JSON 保留用户原文，禁止回读真实响应。
  @override
  Widget build(BuildContext context) {
    final value = draft.value;
    final text = draft.issue == null && value is String ? value : draft.text;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        text,
        style: const TextStyle(fontFamily: 'monospace'),
      ),
    );
  }
}

/// 编辑器统一的中英文提示。
extension _IssueLabel on DraftIssue {
  /// 根据检查器语言返回不带原始数据的提示。
  String label(BuildContext context) => switch (this) {
    DraftIssue.missing => context.nc('请输入完整的测试数据', 'Enter complete test data'),
    DraftIssue.invalid => context.nc('JSON 语法错误', 'Invalid JSON'),
    DraftIssue.limit => context.nc(
      '草稿或规则超出容量限制',
      'Draft or rule limit exceeded',
    ),
    DraftIssue.hiddenPath => context.nc(
      '路径已隐藏，无法保存',
      'Hidden path cannot be saved',
    ),
    DraftIssue.placeholder => context.nc(
      '请用测试数据替换脱敏标记',
      'Replace masked values with test data',
    ),
    DraftIssue.unchanged => context.nc(
      '请先修改要改写的字段',
      'Change at least one field first',
    ),
    DraftIssue.wholeRequired => context.nc(
      '此修改需要选择整段替换',
      'Choose whole body replacement',
    ),
    DraftIssue.options => context.nc(
      '请检查状态码、延迟和内容类型',
      'Check status, delay and media type',
    ),
    DraftIssue.disabled => context.nc('此功能已关闭', 'This feature is disabled'),
    DraftIssue.incompatible => context.nc(
      '请检查键名、索引与值类型',
      'Check the key, index and value type',
    ),
  };
}

/// 在当前检查器所属的 Scaffold 中提示编辑错误。
void _showIssue(BuildContext context, DraftIssue issue) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(issue.label(context))));
}
