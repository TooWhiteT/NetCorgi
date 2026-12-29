import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import '../editor/editor.dart';
import 'json_viewer.dart';

/// 请求与响应共享的安全快照视图，仅响应页提供编辑入口。
final class PayloadView extends StatefulWidget {
  /// 通过 [response] 选择当前展示的快照类别。
  const PayloadView({
    super.key,
    required this.controller,
    required this.record,
    required this.response,
  });

  /// 创建规则的目标实例。
  final NetCorgiController controller;

  /// 可展示的历史记录。
  final RequestRecord record;

  /// 当前是否处于响应页。
  final bool response;

  /// 记住在同一条响应里选择的快照。
  @override
  State<PayloadView> createState() => _PayloadViewState();
}

/// 默认展示交付值，仅当存在独立原始快照时提供切换。
final class _PayloadViewState extends State<PayloadView> {
  /// 是否在查看改写前的原始值。
  bool _original = false;

  /// 进入编辑器只能使用当前选择的脱敏副本。
  void _edit(PayloadSnapshot selected) {
    FocusScope.of(context).unfocus();
    final controller = widget.controller;
    final record = widget.record;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NetResponseEditor(
          controller: controller,
          record: record,
          snapshot: selected,
        ),
      ),
    );
  }

  /// 大正文由按需展开的查看器处理，完全隐藏时不生成 JSON 视图。
  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final canSwitch =
        widget.response &&
        record.original != null &&
        record.delivered != null &&
        !identical(record.original, record.delivered);
    final selected = !widget.response
        ? record.request
        : canSwitch && _original
        ? record.original
        : record.delivered ?? record.original;
    if (selected == null) {
      return Center(
        child: Text(
          record.state == RequestState.pending
              ? context.nc('正在等待响应', 'Waiting for response')
              : context.nc('未收到响应', 'No response received'),
        ),
      );
    }
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (widget.response)
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (canSwitch)
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: Text(context.nc('原始', 'Original')),
                    ),
                    ButtonSegment(
                      value: false,
                      label: Text(context.nc('交付', 'Delivered')),
                    ),
                  ],
                  selected: {_original},
                  onSelectionChanged: (values) =>
                      setState(() => _original = values.single),
                ),
              if (!record.pathHidden)
                FilledButton.tonalIcon(
                  key: const ValueKey('edit-response'),
                  onPressed: () => _edit(selected),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(context.nc('编辑响应', 'Edit response')),
                ),
            ],
          ),
        _PayloadMetadata(snapshot: selected),
      ],
    );
    if (selected.hidden) {
      return ListView(padding: const EdgeInsets.all(16), children: [header]);
    }
    return NetJsonViewer(
      key: ObjectKey(selected),
      value: selected.body,
      header: header,
    );
  }
}

/// 统一显示大小来源、内容类型、头字段，以及正文不可直接保存的原因。
final class _PayloadMetadata extends StatelessWidget {
  /// 仅接收当前选择的快照。
  const _PayloadMetadata({required this.snapshot});

  /// 本次展示的脱敏信息。
  final PayloadSnapshot snapshot;

  /// 不用格式化后的字符数推断网络流量。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = switch (snapshot.sizeSource) {
      PayloadSizeSource.declared => context.nc(
        '声明 ${snapshot.sizeBytes} B',
        'Declared ${snapshot.sizeBytes} B',
      ),
      PayloadSizeSource.estimated => context.nc(
        '估算 ${snapshot.sizeBytes} B',
        'Estimated ${snapshot.sizeBytes} B',
      ),
      PayloadSizeSource.unknown => context.nc('大小未知', 'Size unknown'),
    };
    final notes = [
      if (snapshot.redacted) context.nc('敏感字段已隐藏', 'Sensitive fields redacted'),
      if (snapshot.truncated) context.nc('预览不完整', 'Preview truncated'),
      if (snapshot.hidden) context.nc('仅保留元数据', 'Metadata only'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(
          [?snapshot.contentType, size].join(' · '),
          style: theme.textTheme.labelLarge,
        ),
        if (notes.isNotEmpty)
          Text(
            notes.join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.tertiary,
            ),
          ),
        if (snapshot.headers.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '${context.nc('头信息', 'Headers')} (${snapshot.headers.length})',
            ),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final entry in snapshot.headers.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SelectableText('${entry.key}  ${entry.value}'),
                ),
            ],
          ),
      ],
    );
  }
}
