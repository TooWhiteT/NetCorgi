part of '../rules/rules.dart';

/// 匹配条件白名单，防止错拼条件被忽略后扩大范围。
const _matchFields = {
  'client',
  'method',
  'scheme',
  'host',
  'port',
  'path',
  'query',
};

/// 已与 URI 各分量核对的匹配草稿，查询条件保持解码后的顺序。
typedef _Target = ({
  String? client,
  String method,
  Uri uri,
  Map<String, List<String>>? query,
});

/// 方法仅允许 ASCII 标识符，避免大小写转换扩大字符集。
final _methodPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$');

/// 主机每一段的长度和连字符位置均按域名处理。
final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

/// 四段纯数字主机还需检查各段的范围。
final _ipv4Pattern = RegExp(r'^[0-9]+(?:\.[0-9]+){3}$');

/// 拒绝非法转义、分量分隔符、模板和路径分隔符的歧义写法。
final _invalidPath = RegExp(
  r'[\s?#{}\\]|%(?![0-9a-f]{2})|%(?:7b|7d|5c)|(?:^|/):[a-z_][a-z0-9_]*(?:/|$)',
  caseSensitive: false,
);

/// 点段中可能混有转义后的点，不能交给 URI 自动折叠。
final _dotSegment = RegExp(
  r'(?:^|/)(?:\.|%2e){1,2}(?:/|$)',
  caseSensitive: false,
);

/// 检查精确匹配的必要字段，仅将缺省端口补为协议的有效端口。
_Target _validateTarget(_Fields fields) {
  fields.only(_matchFields);
  final path = fields.path;
  final client = fields.data.containsKey('client')
      ? fields.label('client', 128)
      : null;
  final method = fields.require<String>('method');
  if (!_methodPattern.hasMatch(method)) {
    _fail('invalid_method', '$path/method', '请填写有效的 HTTP 方法');
  }
  final scheme = fields.require<String>('scheme').toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    _fail('invalid_scheme', '$path/scheme', '协议只支持 HTTP 和 HTTPS');
  }
  final host = _validateHost(fields.require<String>('host'), '$path/host');
  final port = fields.data.containsKey('port')
      ? fields.integer('port', 1, 65535)
      : scheme == 'https'
      ? 443
      : 80;
  final uri = _targetUri(
    scheme,
    host,
    port,
    fields.require<String>('path'),
    path,
  );
  final query = fields.data.containsKey('query')
      ? _validateQuery(fields.data['query'], '$path/query')
      : null;
  return (client: client, method: method.toUpperCase(), uri: uri, query: query);
}

/// 接受单独的域名、IPv4 或 IPv6。IPv6 的方括号只属于地址语法。
String _validateHost(String host, String path) {
  if (host.isEmpty || host.length > 253) {
    _fail('invalid_host', path, '请单独填写域名或 IP 地址');
  }
  var value = host.toLowerCase();
  try {
    if (value.contains(':')) {
      if (value.startsWith('[') && value.endsWith(']')) {
        value = value.substring(1, value.length - 1);
      }
      Uri.parseIPv6Address(value);
    } else if (_ipv4Pattern.hasMatch(value)) {
      Uri.parseIPv4Address(value);
    } else if (!value.split('.').every(_hostLabel.hasMatch)) {
      _fail('invalid_host', path, '请单独填写域名，不要加入凭据、协议、端口或通配符');
    }
  } on FormatException {
    _fail('invalid_host', path, '请单独填写有效的 IP 地址，不要加入端口');
  }
  return value;
}

/// 保留已编码的路径，在构造地址后核对实际用于匹配的每个分量。
Uri _targetUri(
  String scheme,
  String host,
  int port,
  String path,
  String location,
) {
  if (!path.startsWith('/') ||
      path.length > 4096 ||
      _invalidPath.hasMatch(path) ||
      _dotSegment.hasMatch(path)) {
    _fail('invalid_path', '$location/path', '请填写以 / 开头且已展开的编码路径，移除点段、查询串和片段');
  }
  final Uri uri;
  try {
    uri = Uri(scheme: scheme, host: host, port: port, path: path);
  } on FormatException {
    _fail('invalid_target', location, '无法构造目标地址，请检查主机和编码路径');
  }
  if (uri.host != host || uri.port != port || uri.scheme != scheme) {
    _fail('invalid_target', location, '请使用实际请求的主机、协议和有效端口');
  }
  if (uri.path != path) {
    _fail('invalid_path', '$location/path', '请使用请求 URI 中已规范化的编码路径');
  }
  return uri;
}

/// 参数名和值均为已解码的文本，空字符串值也参与顺序比较。
Map<String, List<String>> _validateQuery(Object? raw, String path) {
  if (raw is! Map<String, Object?> || raw.isEmpty) {
    _fail('invalid_query', path, '查询条件必须是非空对象，不限查询时请省略');
  }
  final query = <String, List<String>>{};
  for (final entry in raw.entries) {
    final values = entry.value;
    if (values is! List<Object?> ||
        values.isEmpty ||
        values.any((v) => v is! String)) {
      _fail('invalid_query', path, '每个查询参数都要使用非空字符串数组');
    }
    query[entry.key] = values.cast<String>();
  }
  return query;
}
