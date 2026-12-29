import 'dart:async';

import '../contract.dart';
import '../rules/rules.dart';
import 'models.dart';
import 'privacy.dart';
import 'snapshot.dart';

/// 有界的内存历史。只持有脱敏副本，不负责规则执行或宿主请求的调度。
final class RecordStore {
  /// 初始化历史容量。所有上限允许为零，负数会抛出 [ArgumentError]。
  RecordStore({
    this.maxRecords = 200,
    this.maxBodySize = 256 * 1024,
    this.maxHistoryBytes = 20 * 1024 * 1024,
    this.slowRequestThreshold = const Duration(seconds: 3),
    this.privacy = const PrivacyConfig(),
  }) {
    if (maxRecords < 0 ||
        maxBodySize < 0 ||
        maxHistoryBytes < 0 ||
        slowRequestThreshold.isNegative) {
      throw ArgumentError('记录上限与慢请求阈值不能为负');
    }
  }

  /// 最大记录条数，达到上限优先淘汰最早结束的历史记录。
  final int maxRecords;

  /// 单份预览最大 UTF-8 字节数。
  final int maxBodySize;

  /// 请求、原始响应与交付快照共享的内容预算。
  final int maxHistoryBytes;

  /// 达到此耗时即标记为慢请求，不改变宿主超时配置。
  final Duration slowRequestThreshold;

  /// 生成快照时先执行的过滤和脱敏策略。
  final PrivacyConfig privacy;

  /// 仅在首次采集时合并额外的请求脱敏字段。
  late final PrivacyConfig _requestPrivacy = privacy.forRequest;

  /// 按请求开始的先后顺序保存，原位更新不改变顺序。
  final _entries = <int, RequestRecord>{};

  /// 只传递变更信号，不通过订阅队列持有快照。
  final _changes = StreamController<void>.broadcast();

  /// 历史数据、暂停状态或批次发生变化时通知订阅者。
  Stream<void> get changes => _changes.stream;

  /// 最新请求排在最前，列表只复制只读记录的引用。
  List<RequestRecord> get records =>
      List.unmodifiable(_entries.values.toList(growable: false).reversed);

  /// 记录数据已占用的字节数。
  int _historyBytes = 0;

  /// 统计快照内容预算，不代表整个进程的堆占用。
  int get historyBytes => _historyBytes;

  /// 清空历史时递增，以便上层主动丢弃迟到的回调。
  int _generation = 0;

  /// 当前历史批次。
  int get generation => _generation;

  /// 仅跳过新尝试的采集，不妨碍现有记录更新。
  bool _paused = false;

  /// 当前是否暂停接收新记录。
  bool get paused => _paused;

  /// 更新暂停状态，并通知列表刷新。
  set paused(bool value) {
    if (_changes.isClosed || value == _paused) return;
    _paused = value;
    _changes.add(null);
  }

  /// 接收不复用的尝试 [id]，返回是否已创建进行中的记录。
  /// 跳过记录不应影响宿主请求与规则执行。
  bool start(int id, NetRequest request, DateTime startedAt) {
    if (_changes.isClosed ||
        _paused ||
        maxRecords == 0 ||
        _entries.containsKey(id)) {
      return false;
    }
    final batch = generation;
    RequestRecord record;
    int? evict;
    try {
      if (!privacy.accepts(request.client, request.uri) ||
          request.client.length > 256 ||
          request.method.length > 64 ||
          request.uri.host.length > 256 ||
          request.uri.scheme.length > 32) {
        return false;
      }
      if (_entries.length >= maxRecords) {
        for (final oldest in _entries.values) {
          if (oldest.state != RequestState.pending) {
            evict = oldest.id;
            break;
          }
        }
        if (evict == null) return false;
      }
      final target = displayTarget(request.uri, _requestPrivacy);
      record = RequestRecord(
        id: id,
        client: request.client,
        method: request.method.toUpperCase(),
        uri: target.uri,
        pathHidden: target.pathHidden,
        startedAt: startedAt,
        request: snapshot(
          uri: target.uri,
          privacy: _requestPrivacy,
          maxBodySize: maxBodySize,
          headers: request.headers,
          contentType: request.contentType,
          body: request.body,
          metadataOnly: request.metadataOnly,
        ),
      );
    } catch (_) {
      // 宿主过滤回调抛错时拒绝采集，避免让日志处理干扰请求。
      return false;
    }
    if (_changes.isClosed || batch != generation || _paused) return false;
    if (evict != null) _historyBytes -= _entries.remove(evict)!.storedBytes;
    _save(record);
    return true;
  }

  /// 用单调时间差 [elapsed] 结束一次尝试；忽略迟到、重复及跨批次的事件。
  /// 真实响应未改写时省略 [delivered]，可避免重复构建快照。
  void finish(
    int id,
    Duration elapsed, {
    NetResponse? original,
    NetResponse? delivered,
    NetError? error,
    RuleResult? result,
    bool unknown = false,
    int? generation,
  }) {
    final before = _entries[id];
    if (before == null ||
        before.state != RequestState.pending ||
        (generation != null && generation != _generation)) {
      return;
    }
    final originalSnapshot = _response(before.uri, original);
    final deliveredSnapshot =
        delivered == null || identical(delivered, original)
        ? originalSnapshot
        : _response(before.uri, delivered);
    if (!identical(_entries[id], before)) return;
    _save(
      before.copyWith(
        elapsed: elapsed,
        slow: elapsed >= slowRequestThreshold,
        statusCode: delivered?.statusCode ?? original?.statusCode,
        state: unknown
            ? RequestState.unknown
            : switch (error) {
                NetError.cancelled => RequestState.cancelled,
                null => RequestState.completed,
                _ => RequestState.failed,
              },
        error: error,
        result: result,
        original: originalSnapshot,
        delivered: deliveredSnapshot,
      ),
    );
  }

  /// 为存在的响应生成展示快照。
  PayloadSnapshot? _response(Uri uri, NetResponse? response) => response == null
      ? null
      : snapshot(
          uri: uri,
          privacy: privacy,
          maxBodySize: maxBodySize,
          headers: response.headers,
          contentType: response.contentType,
          body: response.body,
          metadataOnly: response.metadataOnly,
        );

  /// 保存记录并同步收紧内容预算，优先保留最新请求和交付值的快照。
  void _save(RequestRecord record) {
    _historyBytes +=
        record.storedBytes - (_entries[record.id]?.storedBytes ?? 0);
    _entries[record.id] = record;
    if (_historyBytes > maxHistoryBytes) {
      for (final entry in _entries.values) {
        if (entry.storedBytes == 0) continue;
        final trimmed = _trim(entry, _historyBytes - maxHistoryBytes);
        _historyBytes -= entry.storedBytes - trimmed.storedBytes;
        _entries[entry.id] = trimmed;
        if (_historyBytes <= maxHistoryBytes) break;
      }
    }
    _changes.add(null);
  }

  /// 同一记录按请求、原始值、交付值的顺序逐份释放，保留摘要可供筛选。
  RequestRecord _trim(RequestRecord record, int excess) {
    var request = record.request;
    var original = record.original;
    var delivered = record.delivered;
    if (request.storedBytes > 0) {
      excess -= request.storedBytes;
      request = request.withoutContent();
    }
    if (excess > 0 && original != null && original.storedBytes > 0) {
      excess -= original.storedBytes;
      final shared = identical(original, delivered);
      original = original.withoutContent();
      if (shared) delivered = original;
    }
    if (excess > 0 && delivered != null && delivered.storedBytes > 0) {
      delivered = delivered.withoutContent();
    }
    return record.copyWith(
      request: request,
      original: original,
      delivered: delivered,
    );
  }

  /// 释放全部历史并进入新批次，暂停状态保持不变。
  void clear() {
    if (_changes.isClosed) return;
    _reset();
    _changes.add(null);
  }

  /// 同步更新记录、预算和批次。
  void _reset() {
    _generation++;
    _entries.clear();
    _historyBytes = 0;
  }

  /// 清除历史并停止变更通知；重复调用或迟到更新均无效。
  void dispose() {
    if (_changes.isClosed) return;
    _reset();
    unawaited(_changes.close());
  }
}
