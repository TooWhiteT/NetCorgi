/// 网络规则、同步匹配与文件交换。只有库内的提交路径可以赋予规则外部身份。
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import '../capture/privacy.dart';

part 'json_edit.dart';
part 'json_value.dart';
part 'rule.dart';
part 'rule_facts.dart';
part 'rule_archive.dart';
part 'rule_book.dart';
part 'decision.dart';
part '../exchange/exchange.dart';
part '../exchange/diagnostics.dart';
part '../exchange/reader.dart';
part '../exchange/validation.dart';
part '../exchange/target.dart';
part '../exchange/privacy.dart';
part '../exchange/writer.dart';
part '../exchange/import_plan.dart';
part '../exchange/import_builder.dart';
part '../exchange/import_commit.dart';
part '../exchange/export_plan.dart';
part '../exchange/export_builder.dart';

/// 记录允许保留的错误类别，不携带宿主的异常对象。
enum NetError {
  /// 请求超时。
  timeout,

  /// 无法连接到服务端。
  connection,

  /// 宿主拒绝了本次 HTTP 状态码。
  http,

  /// 证书校验失败。
  certificate,

  /// 请求被取消。
  cancelled,

  /// 响应解析失败。
  parse,

  /// 本地规则执行失败或严格模式未能返回本地结果。
  local,

  /// 无法归类的错误。
  unknown,
}

/// 同一次请求尝试至多执行一种动作。
enum RuleKind {
  /// 返回本地的模拟响应。
  mock,

  /// 返回本地的模拟异常。
  mockError,

  /// 在真实响应的副本上修改正文。
  rewrite,
}

/// 完成一次规则执行后可供历史记录使用的摘要。
final class RuleResult {
  /// 记录执行时锁定的 [id] 和 [version]，与规则当前值无关。
  const RuleResult({
    required this.id,
    required this.version,
    required this.success,
    required this.local,
    this.reason,
  });

  /// 命中规则的标识。
  final String id;

  /// 本次执行所用的规则版本。
  final int version;

  /// 规则是否执行成功，独立于 HTTP 状态。
  final bool success;

  /// 是否在本地结束请求。
  final bool local;

  /// 已脱敏的失败原因。
  final String? reason;
}

/// 在独立 JSON 副本上同步修改正文并返回新的正文。
typedef RewriteCallback = Object? Function(Object? body);
