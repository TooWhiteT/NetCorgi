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

/// 存储可选的同步容量预检能力，不要求现有 [RuleStorage] 实现新增方法。
abstract interface class RuleStoragePreflight implements RuleStorage {
  /// 检查过滤后的完整 [archive] 是否可容纳，不打开数据库或写入存储。
  bool canStore(RuleArchive archive);
}

/// 规则表的可移植快照，按列表位置关联定义和命中次数。
final class RuleArchive {
  /// 与 [definitions] 的紧凑 JSON 编码一致，计入数组分隔符和当前格式身份字段。
  int get definitionBytes {
    var size = rules.isEmpty ? 2 : rules.length + 1;
    for (final rule in rules) {
      size += rule._facts.encodedBytes(rule, format);
    }
    return size;
  }

  /// 根据可保存项决定是否需要格式 2，已恢复的格式 2 不因过滤而退回旧格式。
  RuleArchive._(
    this.sequence,
    this.enabled,
    this.rules,
    this.revision, {
    int minimumFormat = 1,
  }) : format =
           minimumFormat == 2 ||
               rules.any(
                 (rule) => rule.externalKey != null || rule.scenario != null,
               )
           ? 2
           : 1;

  /// 内部存档版本，独立于 Mock 交换格式和数据库表结构。
  final int format;

  /// 为已经升级的存储保留格式 2，复用规则、正文和定义标记。
  RuleArchive asFormat2() => format == 2
      ? this
      : RuleArchive._(sequence, enabled, rules, revision, minimumFormat: 2);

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
    'format': format,
    'sequence': sequence,
    'enabled': enabled,
    'hits': [for (final rule in rules) rule.hits],
  };

  /// 格式 2 对每条定义显式写入外部键和场景，包括没有身份的手建项。
  List<Map<String, Object?>> get definitions => [
    for (final rule in rules) _encodeRule(rule, format),
  ];

  /// 组合元数据与有序规则，供独立存储实现使用。
  Map<String, Object?> toJson() => {...metadata, 'rules': definitions};

  /// 兼容格式 1 和 2，整份校验计数、本机标识与非空外部键的唯一性。
  factory RuleArchive.fromJson(Map<String, Object?> json) {
    try {
      final format = json['format'] as int;
      final sequence = json['sequence'] as int;
      final items = json['rules'] as List;
      final counts = json['hits'] as List;
      if ((format != 1 && format != 2) ||
          sequence < 0 ||
          sequence >= 0x7fffffffffffffff ||
          items.length != counts.length ||
          items.length > 1000) {
        throw const FormatException();
      }
      final ids = <String>{};
      final externalKeys = <String>{};
      final rules = <Rule>[];
      var bytes = 0;
      for (var index = 0; index < items.length; index++) {
        final rule = _decodeRule(
          items[index] as Map<String, Object?>,
          counts[index] as int,
          format,
        );
        final key = rule.externalKey;
        if (key != null && !externalKeys.add(key)) {
          throw const FormatException();
        }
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
        minimumFormat: format,
      );
    } catch (_) {
      // 不向日志或界面传递可能带有原文的类型错误或解析异常。
      throw const FormatException('规则存档损坏或版本不支持');
    }
  }
}

/// 按 [format] 保存身份，其余字段保留旧版表示、空正文与微秒级延迟。
Map<String, Object?> _encodeRule(Rule rule, int format) => {
  ..._identityFields(rule, format),
  ..._fixedFields(rule),
};

/// 每次预检按当前快照计算的可变字段。
Map<String, Object?> _identityFields(Rule rule, int format) => {
  'id': rule.id,
  if (format == 2) 'externalKey': rule.externalKey,
  if (format == 2) 'scenario': rule.scenario,
  'version': rule.version,
  'enabled': rule.enabled,
};

/// 不随计次、开关、版本与身份变化的定义部分。
Map<String, Object?> _fixedFields(Rule rule) => {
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

/// 校验声明的版本与身份字段一致，缺少可空条件也不能扩大匹配范围。
Rule _decodeRule(Map<String, Object?> item, int hits, int format) {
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
  if (item.containsKey('externalKey') != (format == 2) ||
      item.containsKey('scenario') != (format == 2)) {
    throw const FormatException();
  }
  final key = item['externalKey'] as String?;
  final scenario = item['scenario'] as String?;
  if (key != null && !_keyPattern.hasMatch(key) ||
      scenario != null && !_scenarioPattern.hasMatch(scenario)) {
    throw const FormatException();
  }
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
    externalKey: key,
    scenario: scenario,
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
  if (rule.query != null && !isSafeJsonValue(rule.query, privacy.forRequest) ||
      !rule._facts.bodySafe(rule.body, privacy)) {
    return false;
  }
  for (final edit in rule.edits) {
    if (edit.path.whereType<String>().any(privacy.sensitive) ||
        !isSafeJsonValue(edit.path, privacy) ||
        !isSafeJsonValue(edit.value, privacy)) {
      return false;
    }
  }
  return true;
}
