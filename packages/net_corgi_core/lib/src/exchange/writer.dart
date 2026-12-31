part of '../rules/rules.dart';

/// 以固定的协议字段顺序输出，保留文件来源和规则顺序，复用冻结的正文。
Uint8List _encodeDocument(MockDocument document) {
  final output = _BoundedBytes();
  final sink = JsonUtf8Encoder().startChunkedConversion(output);
  sink.add({
    'format': MockExchange.format,
    'version': MockExchange.version,
    'name': document.name,
    'source': ?document.source,
    'rules': [for (final draft in document.rules) _encodeDraft(draft)],
  });
  sink.close();
  return output.buffer.takeBytes();
}

/// 显式写入初始开关和有效端口。省略其他缺省值及所有本地运行状态。
Map<String, Object?> _encodeDraft(MockRuleDraft draft) {
  final rule = draft.definition;
  return {
    'key': draft.key,
    'name': rule.name,
    'scenario': ?draft.scenario,
    'enabled': draft.enabled,
    if (rule.priority != 0) 'priority': rule.priority,
    'times': ?rule.times,
    'match': {
      'client': ?rule.client,
      'method': rule.method,
      'scheme': rule.scheme,
      'host': rule.host,
      'port': rule.port,
      'path': rule.path,
      'query': ?rule.query,
    },
    'action': {
      'type': rule.kind.name,
      if (rule.kind == RuleKind.mock) ...{
        'statusCode': rule.statusCode,
        if (rule.contentType != 'application/json')
          'contentType': rule.contentType,
      } else
        'error': rule.error!.name,
      if (rule.delay != Duration.zero) 'delayMs': rule.delay.inMilliseconds,
      if (rule.kind == RuleKind.mock) 'body': rule.body,
    },
  };
}

/// 在编码器交付每个 UTF-8 分块时检查预算，超限即中断。
final class _BoundedBytes implements Sink<List<int>> {
  /// 初始化仅供一次编码使用的缓冲区。
  _BoundedBytes();

  /// 直接接管编码器产出的分块，最终只合并一次。
  final BytesBuilder buffer = BytesBuilder(copy: false);

  /// 不保留会突破文件上限的 [data]。
  @override
  void add(List<int> data) {
    if (data.length > MockExchange.maxBytes - buffer.length) {
      throw MockExchangeException._([_tooLarge]);
    }
    buffer.add(data);
  }

  /// 编码器关闭时无需释放外部资源。
  @override
  void close() {}
}
