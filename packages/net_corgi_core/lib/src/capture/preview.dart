import 'dart:convert';
import 'dart:typed_data';

import 'privacy.dart';

/// 已经去敏并按 UTF-8 字节数限制的正文预览。
final class BodyPreview {
  /// 只保留一个未公开宿主对象的独立副本。
  const BodyPreview({
    this.value,
    this.bytes = 0,
    this.redacted = false,
    this.hidden = false,
    this.truncated = false,
    this.reason,
  });

  /// 发生错误或策略限制时仅记录安全的分类说明。
  const BodyPreview.hidden(String reason, {bool truncated = false})
    : this(hidden: true, reason: reason, truncated: truncated);

  /// 只读的预览值。
  final Object? value;

  /// 预览实际保留的字节数。
  final int bytes;

  /// JSON 中是否存在被遮蔽的字段。
  final bool redacted;

  /// 是否完全不展示正文。
  final bool hidden;

  /// 是否超过预览上限。
  final bool truncated;

  /// 可安全展示的限制原因。
  final String? reason;
}

/// 逐项复制 JSON 并同步核算开销，避免先对完整的大响应重新编码。
final class PreviewBuilder {
  /// 将本次快照限制在 [limit] 字节之内。
  PreviewBuilder(this.privacy, this.limit);

  /// 控制键名和文本展示范围的策略。
  final PrivacyConfig privacy;

  /// 单份正文的字节上限。
  final int limit;

  /// 当前正文已经使用的预算。
  int _used = 0;

  /// 本次复制是否遇到敏感键。
  bool _redacted = false;

  /// 生成结构化预览。无效 JSON、非白名单文本或无法安全复制的对象均不尝试转字符串。
  BodyPreview build(
    Object? body,
    Uri uri, {
    required bool metadataOnly,
    required String? contentType,
  }) {
    if (metadataOnly ||
        !privacy.captureBodies ||
        limit == 0 ||
        !privacy.bodySchemes.contains(uri.scheme)) {
      return const BodyPreview.hidden('仅记录元数据');
    }
    if (body == null) return const BodyPreview();
    try {
      if (body is String) {
        final json =
            contentType == 'application/json' ||
            contentType == 'text/json' ||
            (contentType?.endsWith('+json') ?? false);
        if (!json) {
          if (privacy.allowText?.call(uri) != true) {
            return const BodyPreview.hidden('文本未列入展示范围');
          }
          return _text(body);
        }
        // 只在输入有界时解析原始 JSON。解析失败不得回退为明文。
        if (body.length > limit) throw const _OverBudget();
        body = jsonDecode(body);
      }
      final copy = _copy(body, 0);
      return BodyPreview(
        value: copy,
        bytes: _used,
        redacted: _redacted,
        reason: _redacted ? '敏感字段已隐藏' : null,
      );
    } on _OverBudget {
      return const BodyPreview.hidden('正文超过预览上限', truncated: true);
    } catch (_) {
      return const BodyPreview.hidden('无法安全解析正文');
    }
  }

  /// 按 Unicode 码点累加 UTF-8 字节数，不在多字节字符中间截断。
  BodyPreview _text(String text) {
    var end = 0;
    for (final rune in text.runes) {
      final bytes = _width(rune);
      if (_used + bytes > limit) break;
      _used += bytes;
      end += rune > 0xffff ? 2 : 1;
    }
    final truncated = end < text.length;
    return BodyPreview(
      value: truncated ? text.substring(0, end) : text,
      bytes: _used,
      truncated: truncated,
      reason: truncated ? '正文超过预览上限' : null,
    );
  }

  /// 将 [value] 深复制为只读的 JSON 值。限制深度也能阻断循环引用。
  Object? _copy(Object? value, int depth) {
    if (depth > 64 || value is TypedData) throw const FormatException();
    if (value is Map) {
      _charge(2);
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String) throw const FormatException();
        if (result.isNotEmpty) _charge(1);
        _chargeString(key);
        _charge(1);
        if (privacy.sensitive(key)) {
          _redacted = true;
          _chargeString(privacyPlaceholder);
          result[key] = privacyPlaceholder;
        } else {
          result[key] = _copy(entry.value, depth + 1);
        }
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    if (value is List) {
      _charge(2);
      final result = <Object?>[];
      for (final item in value) {
        if (result.isNotEmpty) _charge(1);
        result.add(_copy(item, depth + 1));
      }
      return List<Object?>.unmodifiable(result);
    }
    if (value is String) {
      _chargeString(value);
    } else if (value == null ||
        value is bool ||
        value is num && value.isFinite) {
      _charge(value.toString().length);
    } else {
      throw const FormatException();
    }
    return value;
  }

  /// JSON 字符串还要计算引号和控制符转义后的长度。
  void _chargeString(String value) {
    _charge(2);
    if (value.length > limit - _used) throw const _OverBudget();
    for (final rune in value.runes) {
      _charge(switch (rune) {
        8 || 9 || 10 || 12 || 13 || 34 || 92 => 2,
        < 32 || >= 0xd800 && <= 0xdfff => 6,
        _ => _width(rune),
      });
    }
  }

  /// 获取一个码点以 UTF-8 编码后的字节宽度。
  static int _width(int rune) => switch (rune) {
    <= 0x7f => 1,
    <= 0x7ff => 2,
    <= 0xffff => 3,
    _ => 4,
  };

  /// 未能容纳完整结构时停止遍历，不继续读取后续节点。
  void _charge(int bytes) {
    _used += bytes;
    if (_used > limit) throw const _OverBudget();
  }
}

/// 内部信号，用于区分容量限制与解析失败。
final class _OverBudget implements Exception {
  /// 中断当前快照的复制。
  const _OverBudget();
}
