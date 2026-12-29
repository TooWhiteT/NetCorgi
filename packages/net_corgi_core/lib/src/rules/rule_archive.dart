part of 'rules.dart';

/// 每个存储实例由一个检查器独占。实现须原子替换整份快照，不能保存历史记录。
abstract interface class RuleStorage {
  /// 读取上次提交的快照。首次使用返回空，损坏或版本不兼容时抛错。
  Future<RuleArchive?> read();

  /// 提交 [archive]，完成后下次启动可以恢复。
  Future<void> write(RuleArchive archive);

  /// 撤回同意时删除已持久化的数据，包括无法正常解码的存档。
  Future<void> clear();

  /// 释放资源，保留已提交的规则。
  Future<void> close();
}

/// 规则表的可移植快照，按列表位置关联定义和命中次数。
final class RuleArchive {
  /// 仅接收已经冻结、通过校验的规则。
  const RuleArchive._(this.sequence, this.enabled, this.rules, this.revision);

  /// 已分配的最大序号。删除规则后也不复用旧标识。
  final int sequence;

  /// 干预总开关。
  final bool enabled;

  /// 只包含可以持久化的规则，保持同优先级下的匹配顺序。
  final List<Rule> rules;

  /// 同一进程内标记规则定义及顺序，仅命中次数改变时保持相同。
  final Object revision;

  /// 可独立更新的元数据，存储实现可以跳过重复写入正文。
  Map<String, Object?> get metadata => {
    'format': 1,
    'sequence': sequence,
    'enabled': enabled,
    'hits': [for (final rule in rules) rule.hits],
  };

  /// 编码规则定义，不包含回调或请求上下文。
  List<Map<String, Object?>> get definitions => [
    for (final rule in rules) _encodeRule(rule),
  ];

  /// 组合元数据与有序规则，供独立存储实现使用。
  Map<String, Object?> toJson() => {...metadata, 'rules': definitions};

  /// 校验存档结构、计数和标识，失败时不会返回部分生效的规则。
  factory RuleArchive.fromJson(Map<String, Object?> json) {
    try {
      final sequence = json['sequence'] as int;
      final items = json['rules'] as List;
      final counts = json['hits'] as List;
      if (json['format'] != 1 ||
          sequence < 0 ||
          sequence >= 0x7fffffffffffffff ||
          items.length != counts.length ||
          items.length > 1000) {
        throw const FormatException();
      }
      final ids = <String>{};
      final rules = <Rule>[];
      var bytes = 0;
      for (var index = 0; index < items.length; index++) {
        final rule = _decodeRule(
          items[index] as Map<String, Object?>,
          counts[index] as int,
        );
        final serial = int.tryParse(rule.id.replaceFirst('rule-', ''));
        bytes += rule._bytes;
        if (serial == null ||
            serial <= 0 ||
            serial > sequence ||
            rule.id != 'rule-$serial' ||
            !ids.add(rule.id) ||
            rule.version < 1 ||
            rule.version >= 0x7fffffffffffffff ||
            rule.hits < 0 ||
            rule.hits >= 0x7fffffffffffffff ||
            (rule.remaining ?? 0) < 0 ||
            bytes > _JsonBudget._limit ||
            !_canStore(rule, const PrivacyConfig())) {
          throw const FormatException();
        }
        rules.add(rule);
      }
      return RuleArchive._(
        sequence,
        json['enabled'] as bool,
        List.unmodifiable(rules),
        Object(),
      );
    } catch (_) {
      // 不向日志或界面传递可能带有原文的类型错误或解析异常。
      throw const FormatException('规则存档损坏或版本不支持');
    }
  }
}

/// 使用固定字段保留空匹配条件、空正文与微秒级延迟。
Map<String, Object?> _encodeRule(Rule rule) => {
  'id': rule.id,
  'version': rule.version,
  'enabled': rule.enabled,
  'kind': rule.kind.name,
  'name': rule.name,
  'client': rule.client,
  'scheme': rule.scheme,
  'host': rule.host,
  'port': rule.port,
  'method': rule.method,
  'path': rule.path,
  'query': rule.query,
  'times': rule.times,
  'priority': rule.priority,
  'statusCode': rule.statusCode,
  'contentType': rule.contentType,
  'delayUs': rule.delay.inMicroseconds,
  'error': rule.error?.name,
  'body': rule.body,
  'fields': rule.fields,
  'edits': rule.fields != null || rule.edits.isEmpty
      ? null
      : [
          for (final edit in rule.edits)
            [edit.operation.name, edit.path, edit.value],
        ],
};

/// 缺少可空匹配条件时也拒绝加载，防止损坏的规则意外扩大作用域。
Rule _decodeRule(Map<String, Object?> item, int hits) {
  const keys = {
    'id',
    'version',
    'enabled',
    'kind',
    'name',
    'client',
    'scheme',
    'host',
    'port',
    'method',
    'path',
    'query',
    'times',
    'priority',
    'statusCode',
    'contentType',
    'delayUs',
    'error',
    'body',
    'fields',
    'edits',
  };
  if (!keys.every(item.containsKey)) throw const FormatException();
  final rawQuery = item['query'] as Map<String, Object?>?;
  final rawEdits = item['edits'] as List?;
  final kind = RuleKind.values.byName(item['kind'] as String);
  final error = item['error'] as String?;
  if ((kind == RuleKind.mockError) != (error != null) ||
      (kind == RuleKind.rewrite) !=
          (rawEdits != null || item['fields'] != null) ||
      kind != RuleKind.mock && item['body'] != null) {
    throw const FormatException();
  }
  final source = Rule._(
    kind: kind,
    name: item['name'] as String,
    client: item['client'] as String?,
    scheme: item['scheme'] as String?,
    host: item['host'] as String?,
    port: item['port'] as int?,
    method: item['method'] as String?,
    path: item['path'] as String?,
    query: rawQuery?.map(
      (key, value) => MapEntry(key, (value as List).cast<String>()),
    ),
    times: item['times'] as int?,
    priority: item['priority'] as int,
    statusCode: item['statusCode'] as int,
    contentType: item['contentType'] as String,
    delay: Duration(microseconds: item['delayUs'] as int),
    error: error == null ? null : NetError.values.byName(error),
    body: item['body'],
    fields: item['fields'] as Map<String, Object?>?,
    edits: rawEdits?.map((raw) {
      final parts = raw as List;
      if (parts.length != 3) throw const FormatException();
      return JsonEdit._(
        JsonOperation.values.byName(parts.first as String),
        (parts[1] as List).cast<Object>(),
        parts.last,
      );
    }).toList(),
  );
  return Rule._snapshot(
    source,
    id: item['id'] as String,
    version: item['version'] as int,
    enabled: item['enabled'] as bool,
    hits: hits,
  );
}

/// 敏感匹配条件不能直接删除或替换，否则重启后会匹配更多请求。
bool _canStore(Rule rule, PrivacyConfig privacy) {
  if (rule.onResponse != null) return false;
  for (final field in [
    rule.name,
    rule.path,
    rule.host,
    rule.client,
    rule.contentType,
    rule.method,
    rule.scheme,
  ]) {
    if (field != null && field.contains(privacyPlaceholder)) return false;
  }
  if (rule.query != null && !_safeValue(rule.query, privacy.forRequest) ||
      !_safeValue(rule.body, privacy)) {
    return false;
  }
  for (final edit in rule.edits) {
    if (edit.path.whereType<String>().any(privacy.sensitive) ||
        !_safeValue(edit.path, privacy) ||
        !_safeValue(edit.value, privacy)) {
      return false;
    }
  }
  return true;
}

/// 只遍历已校验深度的冻结 JSON，避免再次复制大正文。
bool _safeValue(Object? value, PrivacyConfig privacy) => switch (value) {
  String text => !text.contains(privacyPlaceholder),
  Map<String, Object?> map => map.entries.every(
    (entry) =>
        !privacy.sensitive(entry.key) &&
        !entry.key.contains(privacyPlaceholder) &&
        _safeValue(entry.value, privacy),
  ),
  List values => values.every((item) => _safeValue(item, privacy)),
  _ => true,
};
