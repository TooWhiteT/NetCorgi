part of 'rules.dart';

/// JSON 路径末段的操作。设为 null 属于替换，删除才会移除字段。
enum JsonOperation {
  /// 替换现有值或整个正文。
  replace,

  /// 新增键或在指定下标插入元素。
  add,

  /// 移除已有键或下标上的元素。
  remove,
}

/// 不可变的 JSON 修改，路径段区分字符串键和整数下标。
final class JsonEdit {
  /// 替换 [path] 的值，空路径表示显式替换整段正文。
  factory JsonEdit.replace(List<Object> path, Object? value) =>
      JsonEdit._(JsonOperation.replace, path, value);

  /// 在 [path] 新增 [value]，数组允许插到末尾。
  factory JsonEdit.add(List<Object> path, Object? value) =>
      JsonEdit._(JsonOperation.add, path, value);

  /// 从当前草稿中删除 [path] 对应的字段或元素。
  factory JsonEdit.remove(List<Object> path) =>
      JsonEdit._(JsonOperation.remove, path, null);

  /// 冻结路径和修改值，拒绝无效索引和无法序列化的值。
  factory JsonEdit._(
    JsonOperation operation,
    List<Object> path,
    Object? value,
  ) {
    if (path.isEmpty && operation != JsonOperation.replace) {
      throw ArgumentError('空路径仅允许替换整个正文');
    }
    if (path.length > _JsonBudget.maxDepth ||
        path.any((part) => part is! String && (part is! int || part < 0))) {
      throw ArgumentError('路径须由字符串键和非负整数下标组成');
    }
    final budget = _JsonBudget()..copy(path);
    final frozen = budget.copy(value, freeze: true, depth: path.length);
    return JsonEdit._frozen(
      operation,
      List.unmodifiable(path),
      frozen,
      budget.bytes,
    );
  }

  /// 使用已校验的操作与快照创建只读编辑项。
  JsonEdit._frozen(this.operation, this.path, this.value, this._bytes);

  /// 应用到目标位置的操作。
  final JsonOperation operation;

  /// 从根节点开始的键名和数组下标，可直接保存含点的原始键。
  final List<Object> path;

  /// 新增或替换的只读 JSON 值。
  final Object? value;

  /// 计入规则容量的路径及正文大小。
  final int _bytes;

  /// 在同一独立副本上顺序执行 [edits]，失败时 [original] 保持不变。
  static Object? apply(Object? original, List<JsonEdit> edits) {
    final budget = _JsonBudget();
    Object? draft = edits.isNotEmpty && edits.first.path.isEmpty
        ? null
        : budget.copy(original);
    for (final edit in edits) {
      draft = edit._applyTo(draft, budget);
    }
    return draft;
  }

  /// 按当前草稿顺序解析每个索引，之前的插入或删除会影响后续位置。
  Object? _applyTo(Object? draft, _JsonBudget budget) {
    final next = budget.copy(value, depth: path.length);
    if (path.isEmpty) return next;
    Object? parent = draft;
    for (var i = 0; i < path.length - 1; i++) {
      final segment = path[i];
      if (parent is Map<String, Object?> && segment is String) {
        parent = parent[segment];
      } else if (parent is List<Object?> &&
          segment is int &&
          segment < parent.length) {
        parent = parent[segment];
      } else {
        throw StateError('改写的父路径不存在或类型不匹配');
      }
    }
    final key = path.last;
    if (parent is Map<String, Object?> && key is String) {
      if (parent.containsKey(key) == (operation == JsonOperation.add)) {
        throw StateError('新增键已存在或目标键不存在');
      }
      if (operation == JsonOperation.remove) {
        parent.remove(key);
      } else {
        if (operation == JsonOperation.replace) _checkType(parent[key], next);
        parent[key] = next;
      }
    } else if (parent is List<Object?> && key is int) {
      if (key > parent.length ||
          key == parent.length && operation != JsonOperation.add) {
        throw StateError('数组下标超出范围');
      }
      switch (operation) {
        case JsonOperation.add:
          parent.insert(key, next);
        case JsonOperation.replace:
          _checkType(parent[key], next);
          parent[key] = next;
        case JsonOperation.remove:
          parent.removeAt(key);
      }
    } else {
      throw StateError('改写目标类型不匹配');
    }
    return draft;
  }

  /// 数字类型可互换，空值允许与其他 JSON 值互换。
  static void _checkType(Object? before, Object? after) {
    final valid = switch ((before, after)) {
      (null, _) || (_, null) => true,
      (String(), String()) ||
      (bool(), bool()) ||
      (num(), num()) ||
      (List<Object?>(), List<Object?>()) ||
      (Map<String, Object?>(), Map<String, Object?>()) => true,
      _ => false,
    };
    if (!valid) throw StateError('改写前后字段的 JSON 类型不一致');
  }
}

/// 解析点路径与数组下标。含分隔符的键应直接使用 [JsonEdit] 的路径段。
List<Object> _fieldPath(String source) {
  final result = <Object>[];
  final segment = RegExp(r'([^.[\]]+)|\[([0-9]+)\]');
  var cursor = 0;
  while (cursor < source.length) {
    final dot = source[cursor] == '.';
    if (dot) cursor++;
    final match = segment.matchAsPrefix(source, cursor);
    if (match == null || result.length >= _JsonBudget.maxDepth) {
      throw ArgumentError('字段路径无效或过深');
    }
    final key = match.group(1);
    if (key != null) {
      if (dot == result.isEmpty) throw ArgumentError('点分隔符位置错误');
      result.add(key);
    } else {
      if (dot) throw ArgumentError('数组下标前不能有点');
      final index = int.tryParse(match.group(2)!);
      if (index == null) throw ArgumentError('数组下标过大');
      result.add(index);
    }
    cursor = match.end;
  }
  if (result.isEmpty) throw ArgumentError('空路径请显式替换正文');
  return result;
}
