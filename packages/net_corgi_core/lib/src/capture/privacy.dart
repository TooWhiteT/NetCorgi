/// 历史和预览中的遮蔽标记，不可原样回填到规则中。
const privacyPlaceholder = '[REDACTED]';

/// 限制采集范围、敏感字段和可供展示的正文类型。
final class PrivacyConfig {
  /// 省略 [clients] 或 [hosts] 表示该维度不限，空集合表示全不采集。
  const PrivacyConfig({
    this.clients,
    this.hosts,
    this.sensitiveKeys = const {},
    this.requestSensitiveKeys = const {},
    this.captureBodies = true,
    this.bodySchemes = const {'', 'http', 'https'},
    this.allowPath,
    this.allowText,
  });

  /// 允许采集的客户端名称，区分大小写。
  final Set<String>? clients;

  /// 允许采集的域名，忽略大小写。
  final Set<String>? hosts;

  /// 在默认敏感字段之外还要隐藏的键名。
  final Set<String> sensitiveKeys;

  /// 仅在请求头、查询和请求正文中遮蔽的额外字段，如签名信封中的编码副本。
  final Set<String> requestSensitiveKeys;

  /// 合并请求专用字段，避免响应中的同名业务字段也被隐藏。
  PrivacyConfig get forRequest => requestSensitiveKeys.isEmpty
      ? this
      : PrivacyConfig(
          clients: clients,
          hosts: hosts,
          sensitiveKeys: Set.unmodifiable({
            ...sensitiveKeys,
            ...requestSensitiveKeys,
          }),
          captureBodies: captureBodies,
          bodySchemes: bodySchemes,
          allowPath: allowPath,
          allowText: allowText,
        );

  /// 是否允许保存正文。
  final bool captureBodies;

  /// 允许采集正文的协议。相对地址的协议为空串。
  final Set<String> bodySchemes;

  /// 路径展示白名单。默认展示路径；回调拒绝时不保存路径及查询参数。
  final bool Function(Uri uri)? allowPath;

  /// 仅允许展示白名单地址的普通文本。输入为脱敏后的目标地址。
  final bool Function(Uri uri)? allowText;

  /// 在生成快照前判断请求来源是否在采集范围内。
  bool accepts(String client, Uri uri) =>
      (clients?.contains(client) ?? true) &&
      (hosts?.any((host) => host.toLowerCase() == uri.host.toLowerCase()) ??
          true);

  /// 隐藏常见凭据字段，兼容大小写、连字符和下划线拼写。
  bool sensitive(String key) {
    final normalized = _normalize(key);
    return _credentials.hasMatch(normalized) ||
        sensitiveKeys.any((item) => _normalize(item) == normalized);
  }

  /// 默认隐藏已知的授权信息和可能包含凭据的地址头。
  static final _credentials = RegExp(
    'authorization|cookie|password|passwd|passcode|pwd|token|secret|'
    r'apikey|credential|sessionid|signature|^auth$|^session$|^bearer$|'
    r'^referer$|^location$',
  );

  /// 去掉常见字段分隔符。
  static String _normalize(String key) =>
      key.toLowerCase().replaceAll(RegExp(r'[-_ .]'), '');
}

/// 移除身份信息、片段和敏感查询值，并限制单条记录中的地址长度。
({Uri uri, bool pathHidden}) displayTarget(Uri source, PrivacyConfig privacy) {
  final hide =
      source.path.length > 4096 || !(privacy.allowPath?.call(source) ?? true);
  // 从允许的分量重建，避免把空查询串的问号、凭据或片段带入目标地址。
  final sanitized = Uri(
    scheme: source.scheme,
    host: source.hasAuthority ? source.host : null,
    port: source.hasPort ? source.port : null,
    path: hide ? '/$privacyPlaceholder' : source.path,
  );
  if (hide || source.query.isEmpty || source.query.length > 4096) {
    return (uri: sanitized, pathHidden: hide);
  }
  try {
    final values = source.queryParametersAll.map(
      (name, items) => MapEntry(
        name,
        privacy.sensitive(name) ? [privacyPlaceholder] : items,
      ),
    );
    return (uri: sanitized.replace(queryParameters: values), pathHidden: false);
  } on FormatException {
    // 非法百分号编码可能掩盖敏感键名，不能保留原始查询串。
    return (uri: sanitized, pathHidden: false);
  }
}

/// 只遍历已校验深度的冻结 JSON，避免再次复制大正文。
bool isSafeJsonValue(Object? value, PrivacyConfig privacy) => switch (value) {
  String text => !text.contains(privacyPlaceholder),
  Map<String, Object?> map => map.entries.every(
    (entry) =>
        !privacy.sensitive(entry.key) &&
        !entry.key.contains(privacyPlaceholder) &&
        isSafeJsonValue(entry.value, privacy),
  ),
  List values => values.every((item) => isSafeJsonValue(item, privacy)),
  _ => true,
};
