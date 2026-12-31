import 'dart:convert';
import 'dart:io';

import 'package:net_corgi_core/net_corgi_core.dart';

/// 离线验证单文件或待合并的一批文件，退出码 1 为无效，2 为无法读取，64 为用法错误。
Future<void> main(List<String> arguments) async {
  if (arguments.length == 1 && arguments.single == '--version') {
    _report({});
    return;
  }
  final batch = arguments.firstOrNull == '--batch';
  final paths = batch ? arguments.skip(1).toList() : arguments;
  if (paths.isEmpty ||
      !batch && paths.length != 1 ||
      paths.any((path) => path.startsWith('-'))) {
    final help = arguments.length == 1 && arguments.single == '--help';
    exitCode = help ? 0 : 64;
    _report({
      'usage': 'dart bin/netcorgi_validate.dart <file> | --batch <file>... | --version | --help',
    });
    return;
  }
  var index = 0;
  try {
    final check = _Batch();
    for (final path in paths) {
      final document = await const MockExchange().decodeStream(
        File(path).openRead(),
      );
      if (!batch) {
        _report({'valid': true, 'ruleCount': document.rules.length});
        return;
      }
      final issue = check.add(index, document);
      if (issue != null) {
        exitCode = 1;
        _report({
          'valid': false,
          'fileIndex': index,
          'issues': [issue],
        });
        return;
      }
      index++;
    }
    _report(check.summary);
  } on MockExchangeException catch (error) {
    exitCode = 1;
    _report({
      'valid': false,
      if (batch) 'fileIndex': index,
      'issues': [
        for (final issue in error.issues)
          {
            'code': issue.code,
            'path': issue.path,
            'ruleIndex': ?issue.ruleIndex,
            'offset': ?issue.offset,
            'message': issue.message,
          },
      ],
    });
  } on FileSystemException {
    // 读取异常可能包含本机路径，不输出底层消息。
    exitCode = 2;
    _report({
      'code': 'file_unavailable',
      if (batch) 'fileIndex': index,
      'message': '无法读取文件，请检查路径和权限',
    });
  }
}

/// 批量校验仅使用隔离的空表，诊断通过文件序号和规则序号定位，不输出名称或路径。
final class _Batch {
  /// 使用默认实例的容量和相同的规则竞争算法。
  final _book = RuleBook();

  /// 已占用的外部键与首次出现的位置。
  final _keys = <String, Map<String, int>>{};

  /// 将预览中的本地标识映射回本批输入位置。
  final _positions = <String, Map<String, int>>{};

  /// 每一份原始文件中通过校验的条数。
  final _counts = <int>[];

  /// 已合并的规则定义占用，独立于输入 JSON 文件字节数。
  int _bytes = 0;

  /// 校验 [document] 后才加入临时表。传入明确开关，避免自动关闭掩盖跨文件重叠。
  Map<String, Object?>? add(int file, MockDocument document) {
    for (final (index, draft) in document.rules.indexed) {
      final earlier = _keys[draft.key];
      if (earlier != null) {
        return {
          'code': 'duplicate_key',
          'path': '/rules/$index/key',
          'ruleIndex': index,
          'first': earlier,
          'message': '不同文件不能重复使用同一外部键',
        };
      }
      _keys[draft.key] = {'fileIndex': file, 'ruleIndex': index};
    }
    final plan = _book.previewMockImport(
      document,
      choices: {
        for (final draft in document.rules)
          draft.key: MockImportChoice(selected: true, enabled: draft.enabled),
      },
    );
    try {
      if (plan.tooManyRules || plan.tooManyBytes) {
        return {
          'code': 'batch_capacity',
          'ruleCount': plan.ruleCount,
          'definitionBytes': plan.bytes,
          'maxRules': _book.maxRules,
          'maxBytes': _book.maxBytes,
          'message': '请按模块拆分，并减少同一实例中的规则总量',
        };
      }
      for (final item in plan.items) {
        _positions[item.proposed!.id] = _keys[item.draft.key]!;
      }
      if (plan.conflictCount > 0) {
        return {
          'code': 'enabled_overlap',
          'count': plan.conflictCount,
          'pairs': [
            for (final pair in plan.conflicts)
              {
                'preferred': _positions[pair.preferredId],
                'other': _positions[pair.otherId],
              },
          ],
          'message': '开启项存在条件交集，请缩小范围或关闭备选项',
        };
      }
      _book.applyMockImport(plan);
      _bytes = plan.bytes;
      _counts.add(document.rules.length);
      return null;
    } finally {
      plan.cancel();
    }
  }

  /// 成功时提供批次能力标记，供旧版单文件工具的调用者识别。
  Map<String, Object?> get summary => {
    'valid': true,
    'fileRuleCounts': _counts,
    'ruleCount': _keys.length,
    'definitionBytes': _bytes,
    'enabledCount': _book.rules.where((r) => r.enabled).length,
  };
}

/// 标准输出只写一行 JSON，版本指校验的交换格式。
void _report(Map<String, Object?> result) {
  stdout.writeln(
    jsonEncode({
      'format': MockExchange.format,
      'version': MockExchange.version,
      ...result,
    }),
  );
}
