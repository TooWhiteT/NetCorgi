import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';
import '../controller/controller.dart';
import 'payload_view.dart';
import 'request_labels.dart';

/// 带概览、请求和响应三个页签的完整请求详情页。
final class NetRequestDetail extends StatelessWidget {
  /// 直接展示宿主选定的脱敏 [record]，适用于自行管理记录的路由。
  const NetRequestDetail({
    super.key,
    required RequestRecord this._record,
    this.controller,
  }) : _id = null,
       _generation = null;

  /// 跟随历史中的 [id] 刷新，不让详情路由延长已淘汰快照的生命周期。
  const NetRequestDetail.tracked({
    super.key,
    required this.controller,
    required int this._id,
    required int this._generation,
  }) : _record = null;

  /// 存储历史与规则的实例。
  final NetCorgiController? controller;

  /// 宿主直接提供的记录。
  final RequestRecord? _record;

  /// 通过列表进入时仅保留记录编号。
  final int? _id;

  /// 区分重新启用后可能存在的同编号请求。
  final int? _generation;

  /// 进行中请求自动随记录更新，已清空或淘汰的记录不再提供正文。
  @override
  Widget build(BuildContext context) {
    final owner = controller ?? NetCorgiController.shared;
    return ListenableBuilder(
      listenable: owner,
      builder: (context, _) {
        final record =
            _record ??
            (_generation == owner.generation
                ? owner.records.where((row) => row.id == _id).firstOrNull
                : null);
        if (!owner.active) return const SizedBox.shrink();
        if (record == null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(child: Text(context.nc('记录已移除', 'Record removed'))),
          );
        }
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: Text(
                '${record.method} ${record.uri.path}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              bottom: TabBar(
                tabs: [
                  Tab(text: context.nc('概览', 'Overview')),
                  Tab(
                    key: const ValueKey('request-tab'),
                    text: context.nc('请求', 'Request'),
                  ),
                  Tab(
                    key: const ValueKey('response-tab'),
                    text: context.nc('响应', 'Response'),
                  ),
                ],
              ),
            ),
            body: SafeArea(
              top: false,
              child: TabBarView(
                children: [
                  _Overview(record: record),
                  PayloadView(
                    controller: owner,
                    record: record,
                    response: false,
                  ),
                  PayloadView(
                    controller: owner,
                    record: record,
                    response: true,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 只从摘要读取 URL、结果、耗时和来源。不触发正文序列化。
final class _Overview extends StatelessWidget {
  /// 展示 [record] 的诊断字段。
  const _Overview({required this.record});

  /// 该次请求的脱敏摘要。
  final RequestRecord record;

  /// 支持复制安全的 URL、错误类别与规则结果。
  @override
  Widget build(BuildContext context) {
    final result = record.result;
    final code = record.statusCode;
    final theme = Theme.of(context);
    final rows = [
      (context.nc('客户端', 'Client'), record.client),
      (context.nc('来源', 'Source'), record.sourceText(context)),
      (
        context.nc('状态', 'Status'),
        [?code, record.stateText(context)].join(' · '),
      ),
      (context.nc('开始时间', 'Started'), record.startedAt.toLocal().toString()),
      (
        context.nc('耗时', 'Duration'),
        [
          record.elapsedText,
          if (record.slow) context.nc('慢请求', 'Slow'),
        ].join(' · '),
      ),
      if (record.error case final error?)
        (context.nc('错误类别', 'Error'), error.name),
      if (result != null) ...[
        (context.nc('命中规则', 'Rule'), '${result.id} · v${result.version}'),
        (
          context.nc('执行结果', 'Outcome'),
          result.success
              ? context.nc('成功', 'Applied')
              : (result.reason ?? context.nc('失败', 'Failed')),
        ),
      ],
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              '${record.method} ${record.uri}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(flex: 3, child: SelectableText(value)),
              ],
            ),
          ),
      ],
    );
  }
}
