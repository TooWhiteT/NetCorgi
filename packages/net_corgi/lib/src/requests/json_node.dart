/// 对应一个可展开的 JSON 成员，只保存指向展示快照的引用。
final class JsonNode {
  /// 通过下标序列 [id] 区分含点键名、数组成员和同名字段。
  const JsonNode(this.id, this.label, this.value, this.depth);

  /// 从根到当前位置的顺序编号，同一快照内唯一。
  final String id;

  /// 展示键名，搜索时使用包含父级的路径。
  final String label;

  /// 展示副本中的值。
  final Object? value;

  /// 嵌套层级。
  final int depth;

  /// 容器摘要，不串行化子树内容。
  String? get summary => switch (value) {
    Map map => '{ ${map.length} }',
    List list => '[ ${list.length} ]',
    _ => null,
  };

  /// 同一层使用整数下标定位，值保持与脱敏副本共享。
  Iterable<MapEntry<String, Object?>> get _entries sync* {
    switch (value) {
      case Map map:
        for (final entry in map.entries) {
          yield MapEntry(entry.key.toString(), entry.value);
        }
      case List list:
        for (var i = 0; i < list.length; i++) {
          yield MapEntry('[$i]', list[i]);
        }
    }
  }

  /// 仅遍历已展开的分支。用户输入搜索条件后才在整份脱敏副本中匹配。
  Iterable<JsonNode> rows(Set<String> expanded, String query) sync* {
    if (depth >= 64) return;
    final searching = query.isNotEmpty;
    // 限制重复拼接父路径的代价，特别是超长键下有大量数组成员时。
    final parent = label.length <= 256 ? label : '…';
    var index = 0;
    for (final entry in _entries) {
      final key = entry.key;
      final member = JsonNode(
        '$id.${index++}',
        searching && parent.isNotEmpty ? '$parent › $key' : key,
        entry.value,
        depth + 1,
      );
      final container = member.summary != null;
      if (!searching ||
          key.toLowerCase().contains(query) ||
          (!container &&
              entry.value.toString().toLowerCase().contains(query))) {
        yield member;
      }
      if (container && (searching || expanded.contains(member.id))) {
        yield* member.rows(expanded, query);
      }
    }
  }
}
