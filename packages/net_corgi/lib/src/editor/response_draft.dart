import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../controller/controller.dart';

part 'json_changes.dart';

/// 编辑器可显示的有限错误类型，避免将异常里的输入原文带入提示。
enum DraftIssue implements Exception {
  /// 需要输入完整的合成数据。
  missing,

  /// 当前内容不是有效的 JSON。
  invalid,

  /// 草稿、规则数据或编辑项超出允许的规模。
  limit,

  /// 路径受隐私设置保护。
  hiddenPath,

  /// 不能将脱敏标记写回服务端返回的字段。
  placeholder,

  /// 没有需要保存的变更。
  unchanged,

  /// 当前修改无法用字段操作表示。
  wholeRequired,

  /// 模拟状态码、延迟或内容类型不合法。
  options,

  /// 实例或所选能力已关闭。
  disabled,

  /// 操作与目标值或路径不兼容。
  incompatible,
}

/// 管理一次编辑，所有视图共用同一文本和解析结果，不保留宿主原始正文。
final class ResponseDraft extends ChangeNotifier {
  /// 隐藏和截断的正文只能从空白合成数据开始。
  ResponseDraft(this.controller, this.record, this.snapshot)
    : _generation = controller.generation {
    if (!controller.active) {
      _issue = DraftIssue.disabled;
    } else if (needsInput) {
      _issue = DraftIssue.missing;
    } else {
      try {
        _setValue(snapshot.body);
      } catch (_) {
        _issue = DraftIssue.limit;
      }
    }
    controller.addListener(_onLifecycle);
  }

  /// 所有保存动作都交给实例同步注册。
  final NetCorgiController controller;

  /// 仅从记录读取默认匹配条件。
  final RequestRecord record;

  /// 原有展示快照，字段改写以其为基准。
  final PayloadSnapshot snapshot;

  /// 打开时的代数，确保停用后即使重新启用也无法保存旧草稿。
  final int _generation;

  /// 独立限制草稿容量，防止粘贴或格式化引起无界增长。
  static const maxChars = 1024 * 1024;

  /// 隐藏或截断时不能生成相对于旧快照的变更。
  bool get needsInput => snapshot.hidden || snapshot.truncated;

  /// 实例更新后废弃旧草稿。
  bool get active => controller.active && controller.generation == _generation;

  /// 只在连续树编辑期间记录操作，保留值相同的数组元素的删除位置。
  List<JsonEdit>? _treeEdits = [];

  /// 限制连续编辑的附加内存，超限后只从最终草稿提取差异。
  int _editChars = 0;

  /// 所有视图的文本源，无效输入原样保留。
  String _text = '';

  /// 当前 JSON 文本。
  String get text => _text;

  /// 最近解析的 JSON 值。无效时立即舍弃旧值。
  Object? _value;

  /// 可供树和只读视图使用的值。
  Object? get value => _value;

  /// 当前不可编辑或不可保存的原因。
  DraftIssue? _issue;

  /// 语法错误优先于保存前的独立校验。
  DraftIssue? get issue => _issue;

  /// 解析器报告的错误位置。
  int? _offset;

  /// 语法错误在文本中的 UTF-16 偏移，与 Flutter 文本选区一致。
  int? get offset => _offset;

  /// 更新文本和解析结果。语法错误只影响当前草稿，不创建任何规则。
  void input(String text) {
    if (!active) return;
    _value = null;
    _offset = null;
    _issue = null;
    _treeEdits = null;
    _text = text.length > maxChars ? '' : text;
    try {
      _value = decode(text);
    } on FormatException catch (error) {
      _offset = error.offset?.clamp(0, text.length);
      _issue = DraftIssue.invalid;
    } on DraftIssue catch (error) {
      _issue = error;
    }
    notifyListeners();
  }

  /// 校验长度、深度和浮点数。避免深嵌套草稿使格式化或比较溢栈。
  static Object? decode(String text) {
    if (text.length > maxChars) throw DraftIssue.limit;
    if (text.trim().isEmpty) throw DraftIssue.missing;
    var nodes = 0;
    final result = jsonDecode(
      text,
      reviver: (key, value) {
        if (++nodes > 100000) throw DraftIssue.limit;
        if (value is double && !value.isFinite) throw DraftIssue.invalid;
        return value;
      },
    );
    _checkDepth(result, 0);
    return result;
  }

  /// 只遍历解码器产生的 JSON 集合。
  static void _checkDepth(Object? value, int depth) {
    if (depth > 64) throw DraftIssue.limit;
    if (value is Map<String, Object?>) {
      for (final item in value.values) {
        _checkDepth(item, depth + 1);
      }
    } else if (value is List<Object?>) {
      for (final item in value) {
        _checkDepth(item, depth + 1);
      }
    }
  }

  /// 对有效草稿执行树操作，操作失败不会覆盖已有内容。
  void apply(JsonEdit edit) {
    if (!active || issue != null) throw DraftIssue.disabled;
    try {
      _setValue(JsonEdit.apply(value, [edit]));
      final changes = _treeEdits;
      if (changes != null) {
        _editChars +=
            jsonEncode(edit.path).length + jsonEncode(edit.value).length;
        if (edit.path.isEmpty ||
            changes.length >= _Changes._maxChanges ||
            _editChars > maxChars) {
          _treeEdits = null;
        } else {
          changes.add(edit);
        }
      }
    } on ArgumentError {
      throw DraftIssue.limit;
    } on StateError {
      throw DraftIssue.incompatible;
    }
    notifyListeners();
  }

  /// 格式化有效草稿，过长时保留原文本。
  void format() {
    if (!active || issue != null) return;
    _text = _pretty(value);
    notifyListeners();
  }

  /// 小响应直接展示缩进，大响应首次打开时保留紧凑文本。
  void _setValue(Object? next) {
    _checkDepth(next, 0);
    final compact = jsonEncode(next);
    if (compact.length > maxChars) throw DraftIssue.limit;
    _text = compact.length <= 8192 ? _pretty(next) : compact;
    _value = next;
    _offset = null;
    _issue = null;
  }

  /// 限制格式化结果，避免大量空白膨胀草稿。
  String _pretty(Object? value) {
    final encoded = const JsonEncoder.withIndent('  ').convert(value);
    if (encoded.length > maxChars) throw DraftIssue.limit;
    return encoded;
  }

  /// 以已脱敏的范围保存一条规则。仅影响后续请求，不发起请求。
  Rule save({
    required bool rewrite,
    required bool once,
    bool whole = false,
    int statusCode = 200,
    String contentType = 'application/json',
    int delayMs = 0,
  }) {
    if (!active) throw DraftIssue.disabled;
    if (issue case final issue?) throw issue;
    if (record.pathHidden) throw DraftIssue.hiddenPath;
    final config = controller.config;
    if (rewrite
        ? !config.enableRewrite || config.strictMock
        : !config.enableMock) {
      throw DraftIssue.disabled;
    }
    final uri = record.uri;
    final times = once ? 1 : null;
    final Rule rule;
    try {
      if (rewrite) {
        final edits = _edits(whole);
        if (edits.any(
          (edit) =>
              containsPrivacyPlaceholder(edit.value) ||
              containsPrivacyPlaceholder(edit.path),
        )) {
          throw DraftIssue.placeholder;
        }
        rule = Rule.rewrite(
          client: record.client,
          scheme: uri.scheme,
          method: record.method,
          host: uri.host,
          port: uri.port,
          path: uri.path,
          times: times,
          edits: edits,
        );
      } else {
        if (containsPrivacyPlaceholder(value)) throw DraftIssue.placeholder;
        if (statusCode < 100 ||
            statusCode > 599 ||
            delayMs < 0 ||
            delayMs > 2147483647 ||
            !RegExp(r'^[\w.+-]+/[\w.+-]+$').hasMatch(contentType)) {
          throw DraftIssue.options;
        }
        rule = Rule.mock(
          client: record.client,
          scheme: uri.scheme,
          method: record.method,
          host: uri.host,
          port: uri.port,
          path: uri.path,
          times: times,
          statusCode: statusCode,
          contentType: contentType,
          delay: Duration(milliseconds: delayMs),
          body: value,
        );
      }
      return controller.add(rule) ?? (throw DraftIssue.disabled);
    } on ArgumentError {
      throw DraftIssue.limit;
    } on StateError {
      throw DraftIssue.limit;
    }
  }

  /// 只有显式切换整段替换时才允许覆盖所有字段。
  List<JsonEdit> _edits(bool whole) {
    if (whole) return [JsonEdit.replace([], value)];
    if (needsInput) throw DraftIssue.wholeRequired;
    final changes = _treeEdits;
    // 仅凭最终数组无法判断多个相等元素中用户删除了哪一个。
    if (changes != null &&
        changes.any(
          (edit) =>
              edit.path.last is int && edit.operation != JsonOperation.replace,
        )) {
      return changes;
    }
    return _Changes().collect(snapshot.body, value);
  }

  /// 停用或重建检查器时立即废弃草稿，不把旧值带到下一次会话。
  void _onLifecycle() {
    if (active) return;
    _clear();
    notifyListeners();
  }

  /// 释放正文引用并废弃文本选区。
  void _clear() {
    _value = null;
    _text = '';
    _issue = DraftIssue.disabled;
    _treeEdits = null;
    _offset = null;
  }

  /// 取消监听并丢弃尚未保存的编辑。
  @override
  void dispose() {
    controller.removeListener(_onLifecycle);
    _clear();
    super.dispose();
  }
}
