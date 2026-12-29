part of 'rules.dart';

/// 检查 JSON 可表达性，在复制时累计数据量，避免先序列化整份大正文。
final class _JsonBudget {
  /// 限制单份临时副本，即使尚未加入规则表也不能无限扩张。
  static const _limit = 20 * 1024 * 1024;

  /// 深度上限同时约束 JSON 路径和遍历栈。
  static const maxDepth = 96;

  /// 小值组成的海量集合也需要限制节点数。
  static const _maxNodes = 250000;

  /// 已遍历的值个数。
  int _nodes = 0;

  /// 已累计的字节数，集合按 JSON 标点及元素估算。
  int bytes = 0;

  /// 累加 [count] 个字节，超出预算时停止遍历。
  void consume(int count) {
    bytes += count;
    if (bytes > _limit) throw ArgumentError('规则或响应超过单份数据上限');
  }

  /// 计算带引号和转义的 UTF-8 字节数，不创建中间编码数组。
  void string(String text) {
    consume(2);
    if (text.length > _limit - bytes) throw ArgumentError('文本过长');
    for (final rune in text.runes) {
      consume(switch (rune) {
        0x22 || 0x5c || 8 || 9 || 10 || 12 || 13 => 2,
        < 32 || >= 0xd800 && <= 0xdfff => 6,
        < 128 => 1,
        < 2048 => 2,
        < 65536 => 3,
        _ => 4,
      });
    }
  }

  /// 空字符串等小值也需要占用集合元素或映射键的空间。
  void reserve(int count) {
    _nodes += count;
    if (_nodes > _maxNodes) throw ArgumentError('JSON 或规则节点过多');
  }

  /// 只接受有界的 JSON 值。循环引用亦会在深度检查时被拒绝。
  Object? copy(Object? value, {bool freeze = false, int depth = 0}) {
    if (depth > maxDepth) throw ArgumentError('JSON 结构过深');
    reserve(1);
    switch (value) {
      case null:
      case bool():
        consume(value == false ? 5 : 4);
        return value;
      case num number when number.isFinite:
        consume(number.toString().length);
        return number;
      case String text:
        string(text);
        return text;
      case List<Object?> list:
        consume(2);
        final result = <Object?>[];
        for (final item in list) {
          if (result.isNotEmpty) consume(1);
          result.add(copy(item, freeze: freeze, depth: depth + 1));
        }
        return freeze ? List<Object?>.unmodifiable(result) : result;
      case Map<Object?, Object?> map:
        consume(2);
        final result = <String, Object?>{};
        for (final entry in map.entries) {
          final key = entry.key;
          if (key is! String) throw ArgumentError('JSON 对象的键必须为字符串');
          string(key);
          consume(result.isEmpty ? 1 : 2);
          result[key] = copy(entry.value, freeze: freeze, depth: depth + 1);
        }
        return freeze ? Map<String, Object?>.unmodifiable(result) : result;
      default:
        throw ArgumentError('只支持 JSON 值、字符串和空正文');
    }
  }
}
