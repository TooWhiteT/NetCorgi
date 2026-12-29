part of 'response_draft.dart';

/// 扫描解码后的值和键，避免 Unicode 转义绕过占位符检查。
bool containsPrivacyPlaceholder(Object? value) => switch (value) {
  String text => text.contains(privacyPlaceholder),
  List<Object?> list => list.any(containsPrivacyPlaceholder),
  Map<String, Object?> map =>
    map.keys.any(containsPrivacyPlaceholder) ||
        map.values.any(containsPrivacyPlaceholder),
  _ => false,
};

/// 从新旧 JSON 值提取字段级操作。未改动的字段不进入规则。
final class _Changes {
  /// 限制大量小字段的变更数，避免超长操作列表。
  static const _maxChanges = 4096;

  /// 保留操作顺序，特别是数组增删导致的下标移动。
  final List<JsonEdit> _edits = [];

  /// 从根节点递归计算差异，根值变更须显式选择整段替换。
  List<JsonEdit> collect(Object? before, Object? after) {
    _compare([], before, after);
    if (_edits.isEmpty) throw DraftIssue.unchanged;
    return _edits;
  }

  /// 仅添加未超出操作上限的变更。
  void _add(JsonEdit edit) {
    if (_edits.length >= _maxChanges) throw DraftIssue.limit;
    _edits.add(edit);
  }

  /// 对象按键名比较，避免把含点键误解释成多段路径。
  void _compare(List<Object> path, Object? before, Object? after) {
    if (before == after) return;
    if (before is Map<String, Object?> && after is Map<String, Object?>) {
      for (final key in before.keys) {
        if (!after.containsKey(key)) _add(JsonEdit.remove([...path, key]));
      }
      for (final entry in after.entries) {
        final nested = [...path, entry.key];
        if (before.containsKey(entry.key)) {
          _compare(nested, before[entry.key], entry.value);
        } else {
          _add(JsonEdit.add(nested, entry.value));
        }
      }
    } else if (before is List<Object?> && after is List<Object?>) {
      _array(path, before, after);
    } else {
      if (path.isEmpty) throw DraftIssue.wholeRequired;
      if (before != null &&
          after != null &&
          !(before is num && after is num) &&
          before.runtimeType != after.runtimeType) {
        throw DraftIssue.wholeRequired;
      }
      _add(JsonEdit.replace(path, after));
    }
  }

  /// 长度变化时保留相同后缀，防止插入元素时把后续全部字段写死。
  void _array(List<Object> path, List<Object?> before, List<Object?> after) {
    var oldEnd = before.length;
    var newEnd = after.length;
    if (oldEnd != newEnd) {
      while (oldEnd > 0 &&
          newEnd > 0 &&
          _equal(before[oldEnd - 1], after[newEnd - 1])) {
        oldEnd--;
        newEnd--;
      }
    }
    for (var i = 0; i < oldEnd && i < newEnd; i++) {
      _compare([...path, i], before[i], after[i]);
    }
    // 从尾向头删除，保留前面元素的原索引。插入则按新草稿顺序进行。
    for (var i = oldEnd - 1; i >= newEnd; i--) {
      _add(JsonEdit.remove([...path, i]));
    }
    for (var i = oldEnd; i < newEnd; i++) {
      _add(JsonEdit.add([...path, i], after[i]));
    }
  }

  /// 只在数组长度变化时检查后缀内的完整 JSON 值。
  bool _equal(Object? a, Object? b) {
    if (a is Map<String, Object?> && b is Map<String, Object?>) {
      return a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _equal(a[key], b[key]));
    }
    if (a is List<Object?> && b is List<Object?>) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_equal(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}
