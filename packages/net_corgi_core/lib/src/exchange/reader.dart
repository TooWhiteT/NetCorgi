part of '../rules/rules.dart';

/// 普通整数列表必须先检查范围，避免缓冲区把非字节值截断为低八位。
void _checkBytes(List<int> bytes, int remaining) {
  if (bytes.length > remaining) throw MockExchangeException._([_tooLarge]);
  if (bytes is! Uint8List && bytes.any((n) => n < 0 || n > 255)) {
    throw MockExchangeException._([
      const MockExchangeIssue._('invalid_utf8', '', '请使用有效的 UTF-8 字节'),
    ]);
  }
}

/// 在构造集合时检查原始 JSON，避免通用解码器覆盖同名键或将大整数转换为浮点数。
final class _JsonReader {
  /// 输入已经过字节上限及 UTF-8 检查。
  _JsonReader(this._text);

  /// 仅在本次读取期间保留原文。
  final String _text;

  /// 下一个待处理的 UTF-16 码元下标。
  int _offset = 0;

  /// 所有标量、对象和数组的累计数量，不包含键名。
  int _values = 0;

  /// 限制 JSON 数字的合法前缀，分隔符由外围结构校验。
  static final _numberToken = RegExp(
    r'-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?',
  );

  /// 严格读取一个根值，拒绝尾随的非空白内容。
  static Object? read(List<int> bytes) {
    _checkBytes(bytes, MockExchange.maxBytes);
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      _fail('invalid_utf8', '', '请使用有效的 UTF-8 编码');
    }
    final reader = _JsonReader(text);
    final root = reader._value('', 0);
    reader._whitespace();
    if (reader._offset != text.length) reader._syntax('');
    return root;
  }

  /// 在构造值之前检查两项预算，根的 [depth] 为零。
  Object? _value(String path, int depth) {
    if (depth > MockExchange.maxDepth) {
      _fail('too_deep', path, '请将 JSON 嵌套深度减至 64 以内');
    }
    if (++_values > MockExchange.maxValues) {
      _fail('too_many_values', path, '每份文件最多包含 100000 个 JSON 值');
    }
    _whitespace();
    if (_take('{')) return _object(path, depth);
    if (_take('[')) return _array(path, depth);
    if (_take('true')) return true;
    if (_take('false')) return false;
    if (_take('null')) return null;
    if (_text.startsWith('"', _offset)) return _string(path);
    return _number(path);
  }

  /// 用解码后的键检查重名。遇到重复键时不读取或覆盖其值。
  Map<String, Object?> _object(String path, int depth) {
    // 业务对象按键排序，冻结后即可稳定编码，无需再复制整棵正文树。
    final result = path.endsWith('/body') || path.endsWith('/query')
        ? SplayTreeMap<String, Object?>()
        : <String, Object?>{};
    _whitespace();
    if (_take('}')) return result;
    do {
      _whitespace();
      final key = _string(path);
      final child = _childPath(path, key, depth);
      if (result.containsKey(key)) {
        throw MockExchangeIssue._(
          'duplicate_field',
          child,
          '同一对象内的字段名不能重复',
          offset: _offset,
        );
      }
      _whitespace();
      if (!_take(':')) _syntax(child);
      result[key] = _value(child, depth + 1);
      _whitespace();
    } while (_take(','));
    if (!_take('}')) _syntax(path);
    return result;
  }

  /// 只在根对象的规则数组中生成下标，正文内的路径不对外透露。
  List<Object?> _array(String path, int depth) {
    final result = <Object?>[];
    final rules = depth == 1 && path == '/rules';
    _whitespace();
    if (_take(']')) return result;
    do {
      if (rules && result.length == MockExchange.maxRules) {
        _fail('invalid_rule_count', path, '每份文件需要 1 至 100 条规则');
      }
      final child = rules ? '$path/${result.length}' : path;
      result.add(_value(child, depth + 1));
      _whitespace();
    } while (_take(','));
    if (!_take(']')) _syntax(path);
    return result;
  }

  /// 扫描完整字符串，只有出现转义时才调用标准解码器解析单个字符串。
  String _string(String path) {
    final start = _offset;
    if (!_take('"')) _syntax(path);
    var escaped = false;
    while (_offset < _text.length) {
      final unit = _text.codeUnitAt(_offset++);
      if (unit < 0x20) _syntax(path);
      if (unit == 0x5c) {
        escaped = true;
        if (_offset == _text.length) _syntax(path);
        _offset++;
      } else if (unit == 0x22) {
        if (!escaped) return _text.substring(start + 1, _offset - 1);
        final String value;
        try {
          value = jsonDecode(_text.substring(start, _offset)) as String;
        } on FormatException {
          _syntax(path);
        }
        if (value.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) {
          _fail('invalid_unicode', path, '请补齐或移除孤立的 Unicode 代理项');
        }
        return value;
      }
    }
    _syntax(path);
  }

  /// 整数词法只接受有符号 64 位，带小数点或指数的数字始终返回双精度值。
  num _number(String path) {
    final token = _numberToken.matchAsPrefix(_text, _offset);
    if (token == null) _syntax(path);
    _offset = token.end;
    final literal = token[0]!;
    if (literal.contains('.') ||
        literal.contains('e') ||
        literal.contains('E')) {
      final value = double.tryParse(literal);
      if (value == null || !value.isFinite) {
        _fail('non_finite', path, '请使用有限的双精度数值');
      }
      return value;
    }
    final value = literal.length <= 20
        ? int.tryParse(literal, radix: 10)
        : null;
    if (value == null) {
      _fail('integer_overflow', path, '请使用有符号 64 位范围内的整数');
    }
    return value;
  }

  /// 跳过 JSON 允许的四种空白。
  void _whitespace() {
    while (_offset < _text.length) {
      final unit = _text.codeUnitAt(_offset);
      if (unit != 32 && unit != 9 && unit != 10 && unit != 13) break;
      _offset++;
    }
  }

  /// 只有下一个标记等于 [token] 才前进。
  bool _take(String token) {
    if (!_text.startsWith(token, _offset)) return false;
    _offset += token.length;
    return true;
  }

  /// 仅提供偏移和安全位置，不附带源文本片段。
  Never _syntax(String path) => throw MockExchangeIssue._(
    'invalid_json',
    path,
    '请检查 JSON 语法和转义',
    offset: _offset,
  );
}

/// 只拼接已知协议字段。正文、查询条件和未知字段始终定位到父级。
String _childPath(String path, String key, int depth) {
  final known = switch (depth) {
    0 => _documentFields.contains(key),
    2 when path.startsWith('/rules/') => _ruleFields.contains(key),
    3 when path.endsWith('/match') => _matchFields.contains(key),
    3 when path.endsWith('/action') =>
      _mockFields.contains(key) || _errorFields.contains(key),
    _ => false,
  };
  return known ? '$path/$key' : path;
}
