part of 'sqlite_rule_storage.dart';

/// 元数据仅含版本、开关和有限个整数，先限制条数再编码并核对实际字节数。
String _checkedMetadata(RuleArchive archive) {
  if (archive.rules.length > SqliteRuleStorage._maxRules) {
    throw StateError('持久化规则过多');
  }
  final metadata = jsonEncode(archive.metadata);
  if (utf8.encode(metadata).length > SqliteRuleStorage._chunk) {
    throw StateError('规则元数据过大');
  }
  return metadata;
}

/// 正式写入时分片编码，仍按实际输出复核总容量。
List<Uint8List> _encodeDefinitions(RuleArchive archive) {
  final output = _DefinitionSink();
  final encoder = JsonUtf8Encoder(
    null,
    null,
    SqliteRuleStorage._chunk,
  ).startChunkedConversion(output);
  encoder.add(archive.definitions);
  encoder.close();
  return output.parts;
}

/// 限制定义的累计编码量，避免在发现超限前构造巨大的连续数组。
final class _DefinitionSink implements Sink<List<int>> {
  /// 按输出顺序保存有界的 BLOB 分片。
  final List<Uint8List> parts = [];

  /// 含 JSON 标点、转义和 UTF-8 多字节字符的真实长度。
  int _length = 0;

  /// 在保留每个分块前检查上限，超限时中断本次编码。
  @override
  void add(List<int> data) {
    _length += data.length;
    if (_length > SqliteRuleStorage._maxBytes) throw StateError('规则存档过大');
    parts.add(data is Uint8List ? data : Uint8List.fromList(data));
  }

  /// 不持有文件、连接或其他需要关闭的外部资源。
  @override
  void close() {}
}
