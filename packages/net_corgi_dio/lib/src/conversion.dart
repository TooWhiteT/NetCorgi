import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:net_corgi/net_corgi.dart';

/// 在读取正文前排除文件、二进制与流，不触发订阅或文件读取。
bool _metadataOnly(Object? data, String? contentType) {
  if (data is Stream ||
      data is ResponseBody ||
      data is TypedData ||
      data is FormData ||
      data is MultipartFile) {
    return true;
  }
  final mime = contentType?.split(';').first.trim().toLowerCase();
  return mime == 'text/event-stream' ||
      mime == 'application/octet-stream' ||
      mime == Headers.multipartFormDataContentType;
}

/// 将请求映射为一次性输入，不修改 [options] 及其 extra。
NetRequest toNetRequest(RequestOptions options, String client) {
  final header = options.headers[Headers.contentTypeHeader];
  final contentType = header is String ? header : null;
  final skip = _metadataOnly(options.data, contentType);
  return NetRequest(
    client: client,
    method: options.method,
    uri: options.uri,
    headers: options.headers,
    body: skip ? null : options.data,
    contentType: contentType,
    metadataOnly: skip,
  );
}

/// 文件下载及事件流只传递头和状态，其余响应由核心判断能否安全展示。
NetResponse toNetResponse(Response<dynamic> response) {
  final headers = response.headers;
  final type = headers[Headers.contentTypeHeader]?.firstOrNull;
  final options = response.requestOptions;
  final disposition = headers['content-disposition']?.firstOrNull;
  final skip =
      options.responseType == ResponseType.stream ||
      options.responseType == ResponseType.bytes ||
      disposition?.toLowerCase().startsWith('attachment') == true ||
      _metadataOnly(options.data, null) ||
      _metadataOnly(response.data, type);
  return NetResponse(
    statusCode: response.statusCode,
    headers: headers.map,
    body: skip ? null : response.data,
    contentType: type,
    metadataOnly: skip,
    plainText: options.responseType == ResponseType.plain,
  );
}

/// 为本地响应和成功改写的正文构造独立头集合，保留宿主的大小写策略。
Headers _headers(RequestOptions options, NetResponse data) {
  final result = Headers(preserveHeaderCase: options.preserveHeaderCase);
  data.headers.forEach(result.set);
  if (data.contentType != null && result[Headers.contentTypeHeader] == null) {
    result.set(Headers.contentTypeHeader, data.contentType);
  }
  return result;
}

/// 对成功改写的响应生成新对象，保留宿主额外信息和重定向链。
Response<dynamic> rewrittenResponse(
  Response<dynamic> original,
  NetResponse data,
) => Response<dynamic>(
  requestOptions: original.requestOptions,
  data: data.body,
  headers: _headers(original.requestOptions, data),
  statusCode: original.statusCode,
  statusMessage: original.statusMessage,
  redirects: original.redirects,
  isRedirect: original.isRedirect,
  extra: original.extra,
);

/// 将模拟 HTTP 结果按宿主的接收类型转换，拒绝把字节或流伪装成 JSON。
Response<dynamic> mockResponse(RequestOptions options, NetResponse data) {
  final body = data.body;
  return Response<dynamic>(
    requestOptions: options,
    headers: _headers(options, data),
    statusCode: data.statusCode,
    data: switch (options.responseType) {
      ResponseType.json => body,
      ResponseType.plain =>
        body == null || body is String ? body : jsonEncode(body),
      ResponseType.bytes ||
      ResponseType.stream => throw UnsupportedError('仅支持模拟 JSON 和文本'),
    },
  );
}

/// 将宿主异常归类，避免向历史记录传递异常对象、消息或堆栈。
NetError classifyError(DioException error) => switch (error.type) {
  DioExceptionType.connectionTimeout ||
  DioExceptionType.sendTimeout ||
  DioExceptionType.receiveTimeout ||
  DioExceptionType.transformTimeout => NetError.timeout,
  DioExceptionType.connectionError => NetError.connection,
  DioExceptionType.badCertificate => NetError.certificate,
  DioExceptionType.cancel => NetError.cancelled,
  DioExceptionType.badResponse => NetError.http,
  DioExceptionType.unknown =>
    error.error is FormatException ? NetError.parse : NetError.unknown,
};

/// 模拟异常携带原请求参数，严格模式的本地失败由 [reason] 区分。
DioException localError(
  RequestOptions options,
  NetError error,
  String? reason,
) => DioException(
  requestOptions: options,
  type: switch (error) {
    NetError.timeout => DioExceptionType.receiveTimeout,
    NetError.connection => DioExceptionType.connectionError,
    NetError.cancelled => DioExceptionType.cancel,
    _ => DioExceptionType.unknown,
  },
  error: reason ?? error.name,
  message: 'NetCorgi: ${reason ?? error.name}',
);
