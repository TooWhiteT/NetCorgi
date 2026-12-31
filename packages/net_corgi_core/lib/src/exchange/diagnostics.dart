part of '../rules/rules.dart';

/// 可安全显示的单项问题。只保留协议字段，不包含用户提供的字段名和值。
final class MockExchangeIssue implements Exception {
  /// 使用固定的 [code] 和修正建议，读取阶段可附上 [offset]。
  const MockExchangeIssue._(this.code, this.path, this.message, {this.offset});

  /// 与界面语言无关的错误码。
  final String code;

  /// 协议字段指针，空串代表文档根，动态键只定位到正文或查询条件。
  final String path;

  /// 不回显原文的简体中文说明。
  final String message;

  /// 解码后的 UTF-16 偏移，无法定位时为空。
  final int? offset;

  /// 从零开始的规则下标，文件级错误为空。
  int? get ruleIndex {
    if (!path.startsWith('/rules/')) return null;
    return int.tryParse(path.split('/')[2]);
  }

  /// 输出有界诊断，不附带原文件或底层异常。
  @override
  String toString() {
    final location = path.isEmpty ? '/' : path;
    final position = offset == null ? '' : '（偏移 $offset）';
    return '$code · $location$position · $message';
  }
}

/// 整份文档读取或编码失败，仅包含可公开的问题列表。
final class MockExchangeException implements Exception {
  /// 冻结诊断，避免调用方修改检查结果。
  MockExchangeException._(List<MockExchangeIssue> issues)
    : issues = List.unmodifiable(issues);

  /// 最多 [MockExchange.maxIssues] 项，语法错误在第一处停止。
  final List<MockExchangeIssue> issues;

  /// 以每项一行的形式输出诊断。
  @override
  String toString() => issues.join('\n');
}

/// 文件和流使用相同的字节上限错误。
const _tooLarge = MockExchangeIssue._('file_too_large', '', '交换文件不能超过 4 MiB');

/// 用受控的协议位置 [path] 替代输入内容或异常详情。
Never _fail(String code, String path, String message) =>
    throw MockExchangeIssue._(code, path, message);
