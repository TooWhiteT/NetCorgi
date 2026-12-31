part of '../rules/rules.dart';

/// 文件级协议字段。
const _documentFields = {'format', 'version', 'name', 'source', 'rules'};

/// 交换规则不携带本地身份和运行时状态。
const _ruleFields = {
  'key',
  'name',
  'scenario',
  'enabled',
  'priority',
  'times',
  'match',
  'action',
};

/// 本地 HTTP 响应可用字段。
const _mockFields = {'type', 'statusCode', 'contentType', 'delayMs', 'body'};

/// 模拟异常可用字段。
const _errorFields = {'type', 'error', 'delayMs'};

/// 文件允许的来源标签。
const _sources = {'apikit', 'openapi', 'markdown', 'manual', 'netcorgi'};

/// 跨文件更新使用的规则标识。
final _keyPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,127}$');

/// 仅用于展示的场景标签。
final _scenarioPattern = RegExp(r'^[a-z0-9_-]{1,32}$');

/// 名称和客户端中禁止的控制字符。
final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');

/// 只允许具体的 JSON 应用媒体类型，可附 UTF-8 字符集。
final _mediaType = RegExp(
  r"^application/(?:[a-zA-Z0-9!#$%&'^_+.|~-]+\+)?json(?: *; *charset *= *utf-8)?$",
  caseSensitive: false,
);

/// 从协议对象读取有类型的字段，将缺失、显式空值和类型错误区分开。
final class _Fields {
  /// 在访问字段之前检查 [raw] 是对象。
  _Fields(Object? raw, this.path)
    : data = raw is Map<String, Object?>
          ? raw
          : _fail('invalid_type', path, '此处需要 JSON 对象');

  /// 输入只由有界读取器创建，校验期间不做隐式类型转换。
  final Map<String, Object?> data;

  /// 当前对象在协议中的安全路径。
  final String path;

  /// 拒绝未知字段。混用动作时仅回显协议中已知的字段位置。
  void only(Set<String> allowed) {
    for (final key in data.keys) {
      if (!allowed.contains(key)) {
        final known =
            path.endsWith('/action') &&
            (_mockFields.contains(key) || _errorFields.contains(key));
        _fail('unknown_field', known ? '$path/$key' : path, '请移除当前对象不支持的字段');
      }
    }
  }

  /// 读取必填项，只有正文允许使用可空的 [T]。
  T require<T>(String key) {
    if (!data.containsKey(key)) {
      _fail('missing_field', '$path/$key', '请补齐必填字段');
    }
    final value = data[key];
    if (value is! T) {
      _fail('invalid_type', '$path/$key', '请按协议填写正确类型，选填项可省略');
    }
    return value;
  }

  /// 选填项省略时返回空，显式填入空值仍需通过类型检查。
  T? optional<T extends Object>(String key) =>
      data.containsKey(key) ? require<T>(key) : null;

  /// 按 Unicode 码点检查展示名称或客户端，不裁剪输入。
  String label(String key, int max) {
    final value = require<String>(key);
    if (value.trim().isEmpty ||
        value.runes.length > max ||
        _controls.hasMatch(value)) {
      _fail('invalid_label', '$path/$key', '请填写 1 至 $max 个字符，避免纯空白与控制字符');
    }
    if (value.contains(privacyPlaceholder)) {
      _fail('privacy_placeholder', '$path/$key', '请移除遮蔽标记，改用合成数据');
    }
    return value;
  }

  /// 校验闭区间内的整数，不接受小数和指数写法。
  int integer(String key, int min, int max) {
    final value = require<int>(key);
    if (value < min || value > max) {
      _fail('out_of_range', '$path/$key', '请使用 $min 至 $max 的整数');
    }
    return value;
  }
}

/// 仅在所有规则通过时返回文档，每条错误规则最多记录首个问题。
MockDocument _validateDocument(Object? raw, PrivacyConfig privacy) {
  final root = _Fields(raw, '');
  if (root.require<String>('format') != MockExchange.format) {
    _fail('invalid_format', '/format', '请使用 netcorgi.mock 交换文件');
  }
  if (root.require<int>('version') != MockExchange.version) {
    _fail('unsupported_version', '/version', '当前仅支持交换格式 v1');
  }
  root.only(_documentFields);
  final name = root.label('name', 80);
  final source = root.optional<String>('source');
  if (source != null && !_sources.contains(source)) {
    _fail('invalid_source', '/source', '请使用已知来源或省略来源');
  }
  final items = root.require<List<Object?>>('rules');
  if (items.isEmpty || items.length > MockExchange.maxRules) {
    _fail('invalid_rule_count', '/rules', '每份文件需要 1 至 100 条规则');
  }

  final keys = <String>{};
  final drafts = <MockRuleDraft>[];
  final issues = <MockExchangeIssue>[];
  for (var index = 0; index < items.length; index++) {
    final path = '/rules/$index';
    try {
      final fields = _Fields(items[index], path);
      drafts.add(_validateRule(fields, keys, privacy));
    } on MockExchangeIssue catch (issue) {
      issues.add(issue);
      if (issues.length == MockExchange.maxIssues) break;
    }
  }
  if (issues.isNotEmpty) throw MockExchangeException._(issues);
  return MockDocument._(name, source, drafts);
}

/// 检查草稿身份和初始配置。仅在从本机规则导出时提供字段来源 [exportSource]。
MockRuleDraft _validateRule(
  _Fields fields,
  Set<String> keys,
  PrivacyConfig privacy, {
  Rule? exportSource,
}) {
  fields.only(_ruleFields);
  final path = fields.path;
  final key = fields.require<String>('key');
  if (!_keyPattern.hasMatch(key)) {
    _fail('invalid_key', '$path/key', '请用小写字母或数字开头，按协议填写稳定键');
  }
  if (!keys.add(key)) {
    _fail('duplicate_key', '$path/key', '同一文件中的规则键必须唯一');
  }
  final name = fields.label('name', 128);
  final scenario = fields.optional<String>('scenario');
  if (scenario != null && !_scenarioPattern.hasMatch(scenario)) {
    _fail('invalid_scenario', '$path/scenario', '场景限 1 至 32 个小写字母、数字、下划线或连字符');
  }
  final enabled = fields.optional<bool>('enabled') ?? false;
  final priority = fields.data.containsKey('priority')
      ? fields.integer('priority', -2147483648, 2147483647)
      : 0;
  final times = fields.data.containsKey('times')
      ? fields.integer('times', 1, 2147483647)
      : null;
  final match = _validateTarget(
    _Fields(fields.require<Object>('match'), '$path/match'),
  );
  if (exportSource?.host != null && exportSource!.host != match.uri.host) {
    _fail('invalid_host', '$path/match/host', '主机规范化会改变原匹配条件');
  }
  final reusable = exportSource == null
      ? null
      : Rule._snapshot(
          exportSource,
          id: '',
          version: 0,
          enabled: enabled,
          hits: 0,
          fill: match,
        );
  final action = _Fields(fields.require<Object>('action'), '$path/action');
  final type = action.require<String>('type');
  switch (type) {
    case 'mock':
      action.only(_mockFields);
    case 'mockError':
      action.only(_errorFields);
    default:
      _fail('invalid_action', '$path/action/type', '动作仅支持 mock 和 mockError');
  }
  final delay = Duration(
    milliseconds: action.data.containsKey('delayMs')
        ? action.integer('delayMs', 0, 60000)
        : 0,
  );
  final Rule definition;
  if (type == 'mock') {
    final status = action.integer('statusCode', 100, 599);
    final contentType =
        action.optional<String>('contentType') ?? 'application/json';
    if (!_mediaType.hasMatch(contentType)) {
      _fail(
        'invalid_content_type',
        '$path/action/contentType',
        '请使用具体的 JSON 应用媒体类型和 UTF-8 字符集',
      );
    }
    final body = action.require<Object?>('body');
    if (body != null &&
        (match.method == 'HEAD' || const {204, 205, 304}.contains(status))) {
      _fail(
        'body_forbidden',
        '$path/action/body',
        'HEAD、204、205 和 304 的正文必须为 null',
      );
    }
    definition =
        reusable ??
        Rule.mock(
          enabled: enabled,
          name: name,
          priority: priority,
          times: times,
          client: match.client,
          method: match.method,
          scheme: match.uri.scheme,
          host: match.uri.host,
          port: match.uri.port,
          path: match.uri.path,
          query: match.query,
          statusCode: status,
          contentType: contentType,
          body: body,
          delay: delay,
        );
  } else {
    final error = switch (action.require<String>('error')) {
      'timeout' => NetError.timeout,
      'connection' => NetError.connection,
      _ => _fail(
        'invalid_error',
        '$path/action/error',
        '请选择 timeout 或 connection',
      ),
    };
    definition =
        reusable ??
        Rule.mockError(
          enabled: enabled,
          name: name,
          priority: priority,
          times: times,
          client: match.client,
          method: match.method,
          scheme: match.uri.scheme,
          host: match.uri.host,
          port: match.uri.port,
          path: match.uri.path,
          query: match.query,
          error: error,
          delay: delay,
        );
  }
  final issue = _privacyIssue(definition, privacy, path, target: match.uri);
  if (issue != null) throw issue;
  return MockRuleDraft._(key, scenario, definition);
}
