import 'dart:convert';

import 'models.dart';
import 'preview.dart';
import 'privacy.dart';

/// 统一处理请求、原始响应和交付响应，防止不同入口出现脱敏差异。
PayloadSnapshot snapshot({
  required Uri uri,
  required PrivacyConfig privacy,
  required int maxBodySize,
  required Map<String, dynamic> headers,
  required String? contentType,
  required Object? body,
  required bool metadataOnly,
}) {
  try {
    final safeHeaders = <String, String>{};
    var headerBytes = 0;
    var headerRedacted = false;
    int? declared;
    for (final entry in headers.entries.take(128)) {
      final name = entry.key;
      if (name.length > 256) continue;
      final sensitive = privacy.sensitive(name);
      headerRedacted |= sensitive;
      var text = sensitive ? privacyPlaceholder : _headerText(entry.value);
      if (text == null) continue;
      if (name.toLowerCase() == 'content-length') {
        final length = int.tryParse(text);
        if (length != null && length >= 0) declared = length;
      }
      if (name.toLowerCase() == 'content-type') {
        contentType ??= text;
        text = _mediaType(text);
        if (text == null) continue;
      }
      final bytes = utf8.encode(name).length + utf8.encode(text).length;
      // 单份快照额外限制头信息，避免极大或大量重复的头挤占整段历史。
      if (headerBytes + bytes > 16384) break;
      safeHeaders[name] = text;
      headerBytes += bytes;
    }
    final mediaType = _mediaType(contentType);
    final preview = PreviewBuilder(
      privacy,
      maxBodySize,
    ).build(body, uri, metadataOnly: metadataOnly, contentType: mediaType);
    final estimated =
        body != null &&
        !preview.hidden &&
        !preview.truncated &&
        !preview.redacted;
    return PayloadSnapshot(
      headers: Map.unmodifiable(safeHeaders),
      headerBytes: headerBytes,
      contentType: mediaType,
      body: preview.value,
      bodyBytes: preview.bytes,
      sizeBytes: declared ?? (estimated ? preview.bytes : null),
      sizeSource: declared != null
          ? PayloadSizeSource.declared
          : estimated
          ? PayloadSizeSource.estimated
          : PayloadSizeSource.unknown,
      redacted: headerRedacted || preview.redacted,
      bodyRedacted: preview.redacted,
      hidden: preview.hidden,
      truncated: preview.truncated,
      reason: preview.reason ?? (headerRedacted ? '敏感头已隐藏' : null),
    );
  } catch (_) {
    // 不调用外部头对象的 toString，也不把解析时抛出的异常消息带进历史。
    return const PayloadSnapshot(hidden: true, reason: '无法安全读取元数据');
  }
}

/// 媒体类型只保留类型与子类型，去掉可能携带文件名、边界或凭据的参数。
String? _mediaType(String? value) {
  if (value == null || value.length > 4096) return null;
  final type = value.split(';').first.trim().toLowerCase();
  return type.length <= 128 &&
          RegExp(r'^[a-z0-9.+_-]+/[a-z0-9.+_-]+$').hasMatch(type)
      ? type
      : null;
}

/// 仅将有界的原生值或值列表转成可展示的头内容。
String? _headerText(Object? value) {
  if (value is String) return value.length <= 4096 ? value : null;
  if (value is num || value is bool) return value.toString();
  if (value is! List || value.length > 64) return null;
  final result = StringBuffer();
  for (final item in value) {
    if (item is! String || result.length + item.length > 4096) return null;
    if (result.isNotEmpty) result.write(', ');
    result.write(item);
  }
  return result.toString();
}
