import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';

/// 在列表和详情之间复用路径、状态、来源以及时间的展示规则。
extension RequestLabels on RequestRecord {
  /// 保留脱敏路径的原有编码和尾斜杠，空路径按根路径展示和复制。
  String pathText(BuildContext context) {
    if (pathHidden) return context.nc('路径已隐藏', 'Path hidden');
    return uri.path.isEmpty ? '/' : uri.path;
  }

  /// 返回本地化的请求状态。
  String stateText(BuildContext context) => switch (state) {
    RequestState.pending => context.nc('进行中', 'Pending'),
    RequestState.completed => context.nc('完成', 'Completed'),
    RequestState.failed => context.nc('失败', 'Failed'),
    RequestState.cancelled => context.nc('取消', 'Cancelled'),
    RequestState.unknown => context.nc('结果未知', 'Unknown'),
  };

  /// 将本地模拟与真实传输上的响应改写分开标记。
  String sourceText(BuildContext context) {
    if (error == NetError.local) return context.nc('本地', 'Local');
    if (local) return 'Mock';
    if (result != null) return 'Rewrite';
    return context.nc('网络', 'Network');
  }

  /// 使用系统本地时区显示请求开始时刻。
  String get timeText {
    final time = startedAt.toLocal();
    return [
      time.hour,
      time.minute,
      time.second,
    ].map((n) => n.toString().padLeft(2, '0')).join(':');
  }

  /// 进行中的记录不伪造完成耗时。
  String get elapsedText {
    if (state == RequestState.pending) return '—';
    if (elapsed.inMilliseconds >= 1000) {
      return '${(elapsed.inMilliseconds / 1000).toStringAsFixed(2)} s';
    }
    if (elapsed.inMilliseconds == 0 && elapsed.inMicroseconds > 0) {
      return '<1 ms';
    }
    return '${elapsed.inMilliseconds} ms';
  }
}

/// 列表的状态与数据来源筛选项。
enum RequestFilter {
  /// 全部记录。
  all,

  /// 正在等待响应。
  pending,

  /// 已完成的请求。
  completed,

  /// 失败的请求。
  failed,

  /// 达到慢请求阈值。
  slow,

  /// 本地模拟返回。
  mock,

  /// 命中响应改写。
  rewrite,

  /// 取消的请求。
  cancelled,

  /// 缺少结束回调的请求。
  unknown;

  /// 只读取摘要字段，不访问正文、请求头或规则内容。
  bool accepts(RequestRecord record) => switch (this) {
    all => true,
    pending => record.state == RequestState.pending,
    completed => record.state == RequestState.completed,
    failed => record.state == RequestState.failed,
    slow => record.slow,
    mock => record.local && record.error != NetError.local,
    rewrite =>
      record.result != null && !record.local && record.error != NetError.local,
    cancelled => record.state == RequestState.cancelled,
    unknown => record.state == RequestState.unknown,
  };

  /// 生成筛选条的中英文标签。
  String label(BuildContext context) => switch (this) {
    all => context.nc('全部', 'All'),
    pending => context.nc('进行中', 'Pending'),
    completed => context.nc('完成', 'Completed'),
    failed => context.nc('失败', 'Failed'),
    slow => context.nc('慢请求', 'Slow'),
    mock => 'Mock',
    rewrite => 'Rewrite',
    cancelled => context.nc('取消', 'Cancelled'),
    unknown => context.nc('结果未知', 'Unknown'),
  };
}
