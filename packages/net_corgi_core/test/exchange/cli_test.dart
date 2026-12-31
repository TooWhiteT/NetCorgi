import 'dart:convert';
import 'dart:io';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// 在独立的 Dart 进程中运行文档所列命令，检查退出状态及唯一一行标准输出。
Future<JsonObject> _run(List<String> arguments, int status) async {
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['bin/netcorgi_validate.dart', ...arguments],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  expect(result.exitCode, status, reason: result.stderr as String);
  expect(result.stderr, isEmpty);
  final line = const LineSplitter().convert(result.stdout as String).single;
  final output = jsonDecode(line) as JsonObject;
  expect(output['format'], MockExchange.format);
  expect(output['version'], MockExchange.version);
  return output;
}

/// 验证开发机离线调用结果能区分文件无效、无法读取和用法错误。
void main() {
  test('Skill 和 M1 分发同一份 v1 Schema', () {
    const name = 'netcorgi.mock.v1.schema.json';
    expect(
      File('../../skills/netcorgi-mock/references/$name').readAsBytesSync(),
      File('schema/$name').readAsBytesSync(),
    );
  });

  test('批次逐文件拒绝重键、无效输入和缺失文件，诊断没有本机路径', () async {
    const a = '$samples/products.netcorgi.json';
    final result = await _run(['--batch', a], 0);
    expect(result['fileRuleCounts'], [3]);
    expect(result['enabledCount'], 1);
    final duplicate = await _run(['--batch', a, a], 1);
    expect(duplicate['fileIndex'], 1);
    expect((duplicate['issues'] as List).single['code'], 'duplicate_key');
    expect(duplicate.toString(), isNot(contains('products')));
    final invalid = await _run([
      '--batch',
      a,
      '$samples/invalid/sensitive-body.json',
    ], 1);
    expect(invalid['fileIndex'], 1);
    expect(invalid.toString(), isNot(contains('synthetic-only')));
    expect((await _run(['--batch', a, 'missing.json'], 2))['fileIndex'], 1);
    await _run(['--batch'], 64);
  });

  test('批次按实际开关、分页交集和优先级核对文件内与跨文件重叠', () async {
    final dir = await Directory.systemTemp.createTemp('netcorgi_batch');
    addTearDown(() => dir.delete(recursive: true));

    /// 写入两个相同路径、可用查询参数区分的合成规则。
    String input(String id, String? page, {bool enabled = true}) {
      final file = File('${dir.path}/$id.json');
      file.writeAsStringSync(
        jsonEncode(
          sample(
            rule: {
              'key': id,
              'enabled': enabled,
              'priority': id == 'b' ? 5 : 0,
            },
            match: {
              if (page != null)
                'query': {
                  'page': [page],
                },
            },
          ),
        ),
      );
      return file.path;
    }

    final a = input('a', '1');
    final b = input('b', null);
    final cross = await _run(['--batch', a, b], 1);
    final pair = (cross['issues'] as List).single;
    expect(pair['code'], 'enabled_overlap');
    expect(pair['pairs'].single['preferred'], {'fileIndex': 1, 'ruleIndex': 0});
    final first = jsonDecode(File(a).readAsStringSync());
    final second = jsonDecode(File(b).readAsStringSync());
    first['rules'].add(second['rules'].first);
    final together = File('${dir.path}/together.json')
      ..writeAsStringSync(jsonEncode(first));
    expect(
      ((await _run(['--batch', together.path], 1))['issues'] as List)
          .single['code'],
      'enabled_overlap',
    );
    expect((await _run(['--batch', a, input('b', '2')], 0))['enabledCount'], 2);
    expect(
      (await _run([
        '--batch',
        a,
        input('b', null, enabled: false),
      ], 0))['enabledCount'],
      1,
    );
  });

  test('每份文件合法时仍检查合并后的条数和规则定义总预算', () async {
    final dir = await Directory.systemTemp.createTemp('netcorgi_limits');
    addTearDown(() => dir.delete(recursive: true));
    final all = File('${dir.path}/all.json')
      ..writeAsStringSync(jsonEncode(sample(document: {'rules': rules(100)})));
    final overflow = await _run([
      '--batch',
      all.path,
      '$samples/minimal.netcorgi.json',
    ], 1);
    expect((overflow['issues'] as List).single['ruleCount'], 101);
    final files = <String>[];
    for (final key in ['a', 'b']) {
      final file = File('${dir.path}/$key.json');
      file.writeAsStringSync(
        jsonEncode(
          sample(rule: {'key': key}, action: {'body': 'x' * (2 * 1024 * 1024)}),
        ),
      );
      files.add(file.path);
    }
    final result = await _run(['--batch', ...files], 1);
    final issue = (result['issues'] as List).single;
    expect(issue['code'], 'batch_capacity');
    expect(issue['definitionBytes'], greaterThan(4 * 1024 * 1024));
  });

  test('Schema 与公开格式标记、版本和规则上限一致', () {
    final schema = jsonDecode(
      File('schema/netcorgi.mock.v1.schema.json').readAsStringSync(),
    );
    final properties = schema['properties'];
    expect(properties['format']['const'], MockExchange.format);
    expect(properties['version']['const'], MockExchange.version);
    expect(properties['rules']['maxItems'], MockExchange.maxRules);
  });

  test('商品样本独立运行成功，输出只含版本、状态和数量', () async {
    final report = await _run(['$samples/products.netcorgi.json'], 0);
    expect(report, {
      'format': 'netcorgi.mock',
      'version': 1,
      'valid': true,
      'ruleCount': 3,
    });
  });

  test('全部反例以 1 退出，错误码与核心一致，无原文件内容或本机路径', () async {
    const expected = {
      'duplicate-field': ('duplicate_field', '/rules/0/action/statusCode'),
      'invalid-action': ('unknown_field', '/rules/0/action/error'),
      'invalid-query': ('invalid_query', '/rules/0/match/query'),
      'sensitive-body': ('sensitive_body', '/rules/0/action/body'),
      'unknown-version': ('unsupported_version', '/version'),
    };
    for (final entry in expected.entries) {
      final file = '$samples/invalid/${entry.key}.json';
      final report = await _run([file], 1);
      expect(report['valid'], isFalse);
      expect(report.containsKey('ruleCount'), isFalse);
      final issue = (report['issues'] as List).single as JsonObject;
      expect(issue['code'], entry.value.$1);
      expect(issue['path'], entry.value.$2);
      expect(issue['ruleIndex'], entry.key == 'unknown-version' ? null : 0);
      for (final private in [
        file,
        'synthetic-only',
        'token',
        'demo.list',
        '最小样本',
      ]) {
        expect(report.toString(), isNot(contains(private)));
      }
    }
  });

  test('无法读文件、用法错误和查询版本可单独识别', () async {
    final report = await _run(['$samples/private-missing.json'], 2);
    expect(report['code'], 'file_unavailable');
    expect(report.toString(), isNot(contains('private')));
    expect(report.containsKey('valid'), isFalse);
    expect((await _run([], 64))['usage'], isNotEmpty);
    expect((await _run(['--help'], 0))['usage'], isNotEmpty);
    expect(await _run(['--version'], 0), {
      'format': 'netcorgi.mock',
      'version': 1,
    });
  });
}
