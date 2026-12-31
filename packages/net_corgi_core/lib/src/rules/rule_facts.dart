part of 'rules.dart';

/// 每条不可变定义仅保留最近一组敏感键匹配结果，不保存策略回调或完整编码。
final class _RuleFacts {
  /// 最近一次检查时的键快照，宿主原地修改集合也会失效。
  Set<String>? _keys;

  /// 当前正文能否安全展示。
  bool _safe = false;

  /// 冻结部分的 UTF-8 长度。身份、版本与启停状态另算。
  int? _bytes;

  /// 只缓存依赖正文和敏感键的递归遍历。主机、路径、开关仍由调用方逐次检查。
  bool bodySafe(Object? body, PrivacyConfig privacy) {
    if (body == null) return true;
    final keys = privacy.sensitiveKeys;
    final previous = _keys;
    if (previous == null ||
        previous.length != keys.length ||
        !previous.containsAll(keys)) {
      _safe = isSafeJsonValue(body, privacy);
      _keys = Set.unmodifiable(keys);
    }
    return _safe;
  }

  /// 静态字段与动态字段分别按对象编码。拼接时以一个逗号代替一对花括号。
  int encodedBytes(Rule rule, int format) {
    final fixed = _bytes ??= _measureJson(_fixedFields(rule));
    return fixed + _measureJson(_identityFields(rule, format)) - 1;
  }
}

/// 流式统计 JSON 编码长度，限制临时分片，不持有正文副本。
int _measureJson(Object value) {
  final sink = _ByteCount();
  final encoder = JsonUtf8Encoder(
    null,
    null,
    8192,
  ).startChunkedConversion(sink);
  encoder.add(value);
  encoder.close();
  return sink.length;
}

/// 分片只累计长度，用后即可释放。
final class _ByteCount implements Sink<List<int>> {
  /// 已收到的 UTF-8 字节数。
  int length = 0;

  /// 追加本次编码长度。
  @override
  void add(List<int> data) => length += data.length;

  /// 无外部资源需要释放。
  @override
  void close() {}
}
