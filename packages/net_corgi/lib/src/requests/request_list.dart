import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'request_detail.dart';
import 'request_labels.dart';
import 'request_tile.dart';
import 'request_toolbar.dart';

/// 按路径、域名、客户端、方法与状态筛选的请求摘要列表。
final class NetRequestList extends StatelessWidget {
  /// 默认使用共享实例并打开完整详情。传入 [onSelected] 可接管行点击。
  const NetRequestList({super.key, this.controller, this.onSelected});

  /// 采集这些请求的检查器，省略时取默认实例。
  final NetCorgiController? controller;

  /// 接收用户选中的脱敏记录。
  final ValueChanged<RequestRecord>? onSelected;

  /// 只有在同一实例生命周期内才保留已输入的搜索词和来源。
  @override
  Widget build(BuildContext context) {
    final owner = controller ?? NetCorgiController.shared;
    return ListenableBuilder(
      listenable: owner,
      builder: (context, _) => owner.active
          ? _RequestPanel(
              key: ValueKey((owner, owner.generation)),
              controller: owner,
              onSelected: onSelected,
            )
          : const SizedBox.shrink(),
    );
  }
}

/// 使用实例代数隔离列表的局部状态。
final class _RequestPanel extends StatefulWidget {
  /// 接收本次有效控制器和可选的宿主回调。
  const _RequestPanel({
    super.key,
    required this.controller,
    required this.onSelected,
  });

  /// 读取本次采集状态。
  final NetCorgiController controller;

  /// 宿主可选择接管行点击。
  final ValueChanged<RequestRecord>? onSelected;

  /// 在同一代内保留筛选条件。
  @override
  State<_RequestPanel> createState() => _RequestPanelState();
}

/// 只保存筛选条件，记录生命周期由控制器独立管理。
final class _RequestPanelState extends State<_RequestPanel> {
  /// 路径、域名、方法、客户端和 HTTP 码的组合搜索词。
  final _search = TextEditingController();

  /// 可与关键词组合的状态筛选。
  RequestFilter _filter = RequestFilter.all;

  /// 精确限定来源，防止同名路径或客户端前缀互相混淆。
  String? _client;

  /// 观察活动控制器的合并通知，关闭列表只移除监听。
  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final records = controller.records;
    final words = _search.text.toLowerCase().trim().split(RegExp(r'\s+'));
    final clients = records.map((record) => record.client).toSet();
    if (_client != null) clients.add(_client!);
    final matches = records
        .where((record) {
          if (!_filter.accepts(record)) return false;
          if (_client != null && record.client != _client) return false;
          if (words.first.isEmpty) return true;
          final summary = [
            record.method,
            record.uri.host,
            record.uri.path,
            record.client,
            record.statusCode ?? '',
          ].join(' ').toLowerCase();
          return words.every(summary.contains);
        })
        .toList(growable: false);
    return Material(
      color: Colors.transparent,
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: RequestToolbar(
              controller: controller,
              clients: clients,
              total: records.length,
              matched: matches.length,
              search: _search,
              client: _client,
              filter: _filter,
              onSearch: () => setState(() {}),
              onClient: (client) => setState(() => _client = client),
              onFilter: (filter) => setState(() => _filter = filter),
            ),
          ),
          if (matches.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    records.isNotEmpty
                        ? context.nc('没有符合条件的请求', 'No matching requests')
                        : controller.paused
                        ? context.nc('已暂停采集', 'Capture paused')
                        : context.nc('等待下一次请求', 'Waiting for a request'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            )
          else
            SliverList.separated(
              itemCount: matches.length,
              separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
              itemBuilder: (context, index) {
                final record = matches[index];
                return RequestTile(
                  key: ValueKey('request-${record.id}'),
                  record: record,
                  onTap: () => _select(controller, record),
                );
              },
            ),
        ],
      ),
    );
  }

  /// 让宿主接管点击，或仅把记录编号传给详情页，防止路由长期持有大快照。
  void _select(NetCorgiController controller, RequestRecord record) {
    FocusScope.of(context).unfocus();
    if (widget.onSelected case final callback?) {
      callback(record);
      return;
    }
    final id = record.id;
    final generation = controller.generation;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NetRequestDetail.tracked(
          controller: controller,
          id: id,
          generation: generation,
        ),
      ),
    );
  }

  /// 释放搜索输入资源，保留宿主控制器。
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
}
