import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'request_labels.dart';

/// 可横向滚动的筛选项与采集操作，避免小屏和软键盘压缩内容。
final class RequestToolbar extends StatelessWidget {
  /// 只持有显示参数，搜索与筛选状态由列表管理。
  const RequestToolbar({
    super.key,
    required this.controller,
    required this.clients,
    required this.total,
    required this.matched,
    required this.search,
    required this.filter,
    required this.client,
    required this.onSearch,
    required this.onClient,
    required this.onFilter,
  });

  /// 采集开关和清空操作的目标。
  final NetCorgiController controller;

  /// 所有可选择的来源。
  final Set<String> clients;

  /// 未筛选的历史条数。
  final int total;

  /// 实际显示的条数。
  final int matched;

  /// 列表拥有并释放的搜索控制器。
  final TextEditingController search;

  /// 已选中的状态。
  final RequestFilter filter;

  /// 已选中的来源。
  final String? client;

  /// 文本变化后触发筛选。
  final VoidCallback onSearch;

  /// 限定来源或清除来源筛选。
  final ValueChanged<String?> onClient;

  /// 切换高亮的状态。
  final ValueChanged<RequestFilter> onFilter;

  /// 构建搜索框、监控操作及组合筛选条件。
  @override
  Widget build(BuildContext context) {
    final paused = controller.paused;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('request-search'),
                  controller: search,
                  onChanged: (_) => onSearch(),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    filled: true,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    prefixIcon: const Icon(Icons.search, size: 20),
                    hintText: context.nc('路径、域名、方法', 'Path, host, method'),
                    suffixIcon: search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: context.nc('清除搜索', 'Clear search'),
                            onPressed: () {
                              search.clear();
                              onSearch();
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('pause-capture'),
                tooltip: paused
                    ? context.nc('继续采集', 'Resume capture')
                    : context.nc('暂停采集', 'Pause capture'),
                onPressed: () => controller.paused = !paused,
                icon: Icon(
                  paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                ),
              ),
              IconButton(
                key: const ValueKey('clear-records'),
                tooltip: context.nc('清空记录', 'Clear records'),
                onPressed: total == 0 ? null : controller.clearRecords,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
          child: Row(
            spacing: 8,
            children: [
              Text(
                '$matched/$total',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              if (clients.length > 1 || client != null)
                _ClientFilter(
                  clients: clients,
                  selected: client,
                  onSelected: onClient,
                ),
              for (final filter in RequestFilter.values)
                ChoiceChip(
                  key: ValueKey('filter-${filter.name}'),
                  label: Text(filter.label(context)),
                  selected: filter == this.filter,
                  showCheckmark: false,
                  onSelected: (value) =>
                      onFilter(value ? filter : RequestFilter.all),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}

/// 当前可选客户端列表，使用下标区分全部来源和名称为空的客户端。
final class _ClientFilter extends StatelessWidget {
  /// 绑定可用来源、当前选择和筛选回调。
  const _ClientFilter({
    required this.clients,
    required this.selected,
    required this.onSelected,
  });

  /// 当前历史中的来源名称。
  final Set<String> clients;

  /// 空值代表所有客户端。
  final String? selected;

  /// 传递选中的客户端或清空筛选。
  final ValueChanged<String?> onSelected;

  /// 提供精确匹配的来源菜单。
  @override
  Widget build(BuildContext context) {
    final items = clients.toList();
    return PopupMenuButton<int>(
      key: const ValueKey('request-client'),
      onSelected: (index) => onSelected(index == -1 ? null : items[index]),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: -1,
          child: Text(context.nc('全部客户端', 'All clients')),
        ),
        for (final (index, item) in items.indexed)
          PopupMenuItem(
            value: index,
            child: Text(item, overflow: TextOverflow.ellipsis),
          ),
      ],
      child: Row(
        children: [
          Text(selected ?? context.nc('客户端', 'Client')),
          const Icon(Icons.arrow_drop_down),
        ],
      ),
    );
  }
}
