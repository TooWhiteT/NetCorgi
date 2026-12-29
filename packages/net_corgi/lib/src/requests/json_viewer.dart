import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'json_node.dart';

/// 可嵌入的 JSON 树与文本查看器。只应传入允许展示的脱敏值。
final class NetJsonViewer extends StatefulWidget {
  /// 展示一个 JSON [value]，可将 [header] 放在同一滚动区域内。
  const NetJsonViewer({super.key, required this.value, this.header});

  /// 已经过滤的 JSON 值或文本。
  final Object? value;

  /// 与正文一起滚动的详情信息。
  final Widget? header;

  /// 将展开状态和搜索关键字限制在本次查看期间。
  @override
  State<NetJsonViewer> createState() => _NetJsonViewerState();
}

/// 只为可见节点和显式请求的搜索结果生成行。
final class _NetJsonViewerState extends State<NetJsonViewer> {
  /// 已展开的节点编号。
  final _expanded = <String>{};

  /// 保存搜索行滚出视口后的输入，销毁查看器时一起释放。
  final _search = TextEditingController();

  /// 每次增加的最大结果行数。
  static const _chunk = 64;

  /// 本次渲染允许遍历的结果数量。
  int _limit = _chunk;

  /// 小写查询词，仅在输入后深入折叠的子树。
  String _query = '';

  /// 更换查看对象时丢弃旧树的定位信息。
  @override
  void didUpdateWidget(NetJsonViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.value, widget.value)) {
      _expanded.clear();
      _limit = _chunk;
      _query = '';
      _search.clear();
    }
  }

  /// 清除本次查看的查询文本和输入监听器。
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// 在用户明确要求复制时才生成完整 JSON 文本。
  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var copied = false;
    try {
      final value = widget.value;
      await Clipboard.setData(
        ClipboardData(text: value is String ? value : jsonEncode(value)),
      );
      copied = true;
    } catch (_) {
      // 平台拒绝剪贴板访问时不回显错误对象或原始输入。
    }
    if (!mounted) return;
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          copied
              ? context.nc('已复制正文', 'Body copied')
              : context.nc('复制失败', 'Copy failed'),
        ),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  /// 对空容器、普通文本和顶层标量保留独立的一行。
  List<JsonNode> _visibleRows() {
    final root = JsonNode('', '', widget.value, -1);
    final data = widget.value;
    if (data is Map && data.isNotEmpty || data is List && data.isNotEmpty) {
      return root.rows(_expanded, _query).take(_limit + 1).toList();
    }
    if (_query.isNotEmpty && !data.toString().toLowerCase().contains(_query)) {
      return const [];
    }
    return [root];
  }

  /// 让头信息、搜索和树共享一个可滚动区域，避免大正文生成嵌套长列表。
  @override
  Widget build(BuildContext context) {
    if (!NetCorgiController.buildEnabled) return const SizedBox.shrink();
    final rows = _visibleRows();
    return LayoutBuilder(
      builder: (context, constraints) {
        return SizedBox(
          height: constraints.hasBoundedHeight ? constraints.maxHeight : 360,
          child: ListView.builder(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 32),
            itemCount: 2 + (rows.isEmpty ? 1 : rows.length),
            itemBuilder: (context, index) {
              if (index == 0) return widget.header ?? const SizedBox.shrink();
              if (index == 1) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('body-search'),
                          controller: _search,
                          textInputAction: TextInputAction.search,
                          onChanged: (text) => setState(() {
                            _query = text.trim().toLowerCase();
                            _limit = _chunk;
                          }),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search, size: 20),
                            hintText: context.nc('搜索正文', 'Search body'),
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('copy-body'),
                        tooltip: context.nc('复制正文', 'Copy body'),
                        icon: const Icon(Icons.copy_outlined, size: 20),
                        onPressed: _copy,
                      ),
                    ],
                  ),
                );
              }
              if (rows.isEmpty) return Text(context.nc('无匹配项', 'No matches'));
              if (index - 2 == _limit) {
                return TextButton(
                  onPressed: () => setState(() => _limit += _chunk),
                  child: Text(context.nc('显示更多', 'Show more')),
                );
              }
              final row = rows[index - 2];
              return _JsonRow(
                key: ValueKey('json-node-${row.id}'),
                node: row,
                active: _expanded.contains(row.id),
                query: _query,
                onToggle: () => setState(() {
                  if (!_expanded.add(row.id)) _expanded.remove(row.id);
                }),
              );
            },
          ),
        );
      },
    );
  }
}

/// 显示一组键值。长字段仍可通过搜索和复制访问，避免单行生成巨量布局。
final class _JsonRow extends StatelessWidget {
  /// 只开放容器行的展开操作。
  const _JsonRow({
    super.key,
    required this.node,
    required this.active,
    required this.query,
    required this.onToggle,
  });

  /// 当前 JSON 成员。
  final JsonNode node;

  /// 当前成员是否已展开。
  final bool active;

  /// 搜索时保留完整字段路径，取消缩进。
  final String query;

  /// 切换当前容器的展开状态。
  final VoidCallback onToggle;

  /// 将特别长的字符串定位到首个命中处。
  String _preview(String text) {
    if (text.length <= 2048) return text;
    final hit = query.isEmpty ? 0 : text.toLowerCase().indexOf(query);
    var start = (hit - 160).clamp(0, text.length - 2048);
    var end = start + 2048;
    if (start > 0 && text.codeUnitAt(start) & 0xfc00 == 0xdc00) start--;
    if (end < text.length && text.codeUnitAt(end) & 0xfc00 == 0xdc00) end++;
    return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
  }

  /// 限制最大缩进，为小屏幕保留足够的正文宽度。
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final expandable =
        query.isEmpty && node.summary != null && node.id.isNotEmpty;
    final value = node.summary ?? node.value.toString();
    return InkWell(
      onTap: expandable ? onToggle : null,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: query.isEmpty ? node.depth.clamp(0, 6) * 12.0 : 0,
          top: 9,
          bottom: 9,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (expandable)
              Icon(active ? Icons.expand_more : Icons.chevron_right, size: 20),
            Expanded(
              child: Text.rich(
                TextSpan(
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontFamily: 'monospace'),
                  children: [
                    if (node.label.isNotEmpty)
                      TextSpan(
                        text: '${_preview(node.label)}  ',
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    TextSpan(
                      text: _preview(value),
                      style: TextStyle(
                        color: node.value is String
                            ? colors.onSurface
                            : colors.tertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
