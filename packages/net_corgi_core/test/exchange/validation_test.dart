import 'dart:convert';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// 验证协议、规则身份、两类动作及稳定编码，不借助包内私有实现。
void main() {
  test('商品样本按原顺序交付未注册的三条草稿，仅正常项开启', () {
    final document = exchange.decode(fixture('products.netcorgi'));
    expect(document.name, '商品列表联调');
    expect(document.source, 'manual');
    final drafts = document.rules;
    expect(drafts.map((d) => d.scenario), ['success', 'empty', 'timeout']);
    expect(drafts.map((d) => d.enabled), [true, false, false]);
    expect(drafts.map((d) => d.definition.enabled), [true, false, false]);
    expect(drafts.map((d) => d.definition.id), everyElement(isEmpty));
    expect(drafts.map((d) => d.definition.port), everyElement(443));
    expect(drafts.map((d) => d.definition.client), everyElement('API'));
    expect(drafts.first.key, 'demo.products.list.success');
    expect(drafts.first.definition.delay.inMilliseconds, 120);
    expect(drafts[1].definition.priority, 10);
    expect(drafts[1].definition.times, 1);
    expect(drafts.last.definition.kind, RuleKind.mockError);
    expect(drafts.last.definition.error, NetError.timeout);
    expect(drafts.last.definition.delay.inMilliseconds, 300);
    expect(() => drafts.clear(), throwsUnsupportedError);
    final body = drafts.first.definition.body as JsonObject;
    expect(() => body.clear(), throwsUnsupportedError);
    final items = (body['data'] as JsonObject)['items'] as List;
    expect(() => items.clear(), throwsUnsupportedError);
    final encoded = exchange.encode(document);
    expect(exchange.encode(exchange.decode(encoded)), orderedEquals(encoded));
  });

  test('缺省不启用、不限次数与客户端，固定有效端口，输出不包含运行时数据', () {
    final document = exchange.decode(fixture('minimal.netcorgi'));
    expect(document.source, isNull);
    final draft = document.rules.single;
    expect(draft.scenario, isNull);
    expect(draft.enabled, isFalse);
    final rule = draft.definition;
    final book = RuleBook()..add(rule);
    expect(book.rules.single.enabled, isFalse);
    expect(
      book.select('API', 'GET', Uri.https('api.example.test', '/products')),
      isNull,
    );
    expect(rule.times, isNull);
    expect(rule.priority, 0);
    expect(rule.query, isNull);
    expect(rule.client, isNull);
    expect(rule.contentType, 'application/json');
    expect(rule.delay, Duration.zero);
    expect(
      utf8.decode(exchange.encode(document)),
      '{"format":"netcorgi.mock","version":1,"name":"最小样本","rules":['
      '{"key":"demo.list","name":"列表","enabled":false,'
      '"match":{"method":"GET","scheme":"https","host":"api.example.test",'
      '"port":443,"path":"/products"},'
      '"action":{"type":"mock","statusCode":200,"body":[]}}]}',
    );
  });

  test('顶层按严格格式、版本、来源、必填字段及规则数量校验', () {
    rejected(utf8.encode('[]'), 'invalid_type', path: '');
    invalid(sample()..remove('name'), 'missing_field', path: '/name');
    invalid(
      sample(document: {'format': 'netcorgi.archive'}),
      'invalid_format',
      path: '/format',
    );
    invalid(
      sample(document: {'version': 1.0}),
      'invalid_type',
      path: '/version',
    );
    rejected(
      fixture('invalid/unknown-version'),
      'unsupported_version',
      path: '/version',
    );
    invalid(
      sample(document: {'source': 'other'}),
      'invalid_source',
      path: '/source',
    );
    invalid(
      sample(document: {'source': null}),
      'invalid_type',
      path: '/source',
    );
    invalid(sample(document: {'rules': {}}), 'invalid_type', path: '/rules');
    invalid(
      sample(document: {'rules': []}),
      'invalid_rule_count',
      path: '/rules',
    );
    expect(
      readSample(sample(document: {'rules': rules(100)})).rules,
      hasLength(100),
    );
    invalid(
      sample(document: {'rules': rules(101)}),
      'invalid_rule_count',
      path: '/rules',
    );
  });

  test('所有协议层都拒绝未知字段，不能注入 ID、命中、总开关或存储状态', () {
    for (final field in ['enabled', 'strictMock', 'namespace', 'revision']) {
      invalid(sample(document: {field: 1}), 'unknown_field', path: '');
    }
    for (final field in [
      'id',
      'hits',
      'remaining',
      'version',
      'private-diagnostic',
    ]) {
      final report = invalid(
        sample(rule: {field: 1}),
        'unknown_field',
        path: '/rules/0',
      );
      expect(report.toString(), isNot(contains(field)));
    }
    invalid(
      sample(match: {'clinet': 'API'}),
      'unknown_field',
      path: '/rules/0/match',
    );
    invalid(
      sample(action: {'extra': null}),
      'unknown_field',
      path: '/rules/0/action',
    );
    invalid(
      sample(rule: {'enabled': 'false'}),
      'invalid_type',
      path: '/rules/0/enabled',
    );
    invalid(
      sample(rule: {'scenario': null}),
      'invalid_type',
      path: '/rules/0/scenario',
    );
    invalid(
      sample(rule: {'action': []}),
      'invalid_type',
      path: '/rules/0/action',
    );
  });

  test('展示名按码点计数，键和标签只允许指定字符集', () {
    readSample(
      sample(
        document: {'name': '🐶' * 80},
        rule: {
          'key': '0${'.' * 127}',
          'scenario': '_' * 32,
          'name': '🐶' * 128,
        },
      ),
    );
    for (final name in ['', ' \u3000', 'a\nb', 'a\u0085b', '🐶' * 81]) {
      invalid(sample(document: {'name': name}), 'invalid_label', path: '/name');
    }
    invalid(
      sample(rule: {'name': '🐶' * 129}),
      'invalid_label',
      path: '/rules/0/name',
    );
    for (final key in ['', 'X', '.a', 'a/b', 'a' * 129]) {
      invalid(sample(rule: {'key': key}), 'invalid_key', path: '/rules/0/key');
    }
    for (final scenario in ['', 'A', 'a.b', 'a' * 33]) {
      invalid(
        sample(rule: {'scenario': scenario}),
        'invalid_scenario',
        path: '/rules/0/scenario',
      );
    }
  });

  test('最后一项失败也不交付部分文档，诊断按下标排序且最多 50 项', () {
    final items = rules(100);
    items.last['key'] = items.first['key'];
    final error = invalid(
      sample(document: {'rules': items}),
      'duplicate_key',
      path: '/rules/99/key',
    );
    expect(error.issues.single.ruleIndex, 99);
    expect(error.toString(), isNot(contains('item.0')));
    for (final item in items) {
      item.remove('match');
    }
    final report = invalid(sample(document: {'rules': items}), 'missing_field');
    expect(report.issues, hasLength(50));
    expect(report.issues.first.ruleIndex, 0);
    expect(report.issues.last.path, '/rules/49/match');
    expect(() => report.issues.clear(), throwsUnsupportedError);
  });

  test('整数型次数、优先级和延迟的上下界均生效，显式空值和浮点数不可替代', () {
    for (final priority in [-2147483648, 2147483647]) {
      final rule = readSample(
        sample(
          rule: {'priority': priority, 'times': 2147483647},
          action: {'delayMs': 60000},
        ),
      ).rules.single.definition;
      expect(rule.priority, priority);
      expect(rule.times, 2147483647);
      expect(rule.delay.inMilliseconds, 60000);
    }
    for (final field in ['times', 'priority']) {
      for (final value in [null, '1', 1.0]) {
        invalid(
          sample(rule: {field: value}),
          'invalid_type',
          path: '/rules/0/$field',
        );
      }
      invalid(sample(rule: {field: 2147483648}), 'out_of_range');
    }
    invalid(sample(rule: {'times': 0}), 'out_of_range');
    invalid(sample(rule: {'priority': -2147483649}), 'out_of_range');
    for (final value in [-1, 60001]) {
      invalid(
        sample(action: {'delayMs': value}),
        'out_of_range',
        path: '/rules/0/action/delayMs',
      );
    }
    invalid(sample(action: {'delayMs': 0.0}), 'invalid_type');
  });

  test('HEAD 与 204、205、304 只接受显式空正文，其它 HTTP 状态保持响应', () {
    for (final status in [200, 204, 205, 304]) {
      final match = {'method': status == 200 ? 'head' : 'GET'};
      invalid(
        sample(match: match, action: {'statusCode': status}),
        'body_forbidden',
        path: '/rules/0/action/body',
      );
      readSample(
        sample(match: match, action: {'statusCode': status, 'body': null}),
      );
    }
    invalid(
      sample(
        rule: {
          'action': {'type': 'mock', 'statusCode': 200},
        },
      ),
      'missing_field',
      path: '/rules/0/action/body',
    );
    for (final status in [100, 503, 599]) {
      final rule = readSample(sample(action: {'statusCode': status}))
          .rules
          .single
          .definition;
      expect(rule.kind, RuleKind.mock);
      expect(rule.statusCode, status);
    }
    for (final status in [99, 600]) {
      invalid(sample(action: {'statusCode': status}), 'out_of_range');
    }
    invalid(sample(action: {'statusCode': 200.0}), 'invalid_type');
  });

  test('媒体类型只接收具体 JSON 应用类型及可选的 UTF-8 字符集', () {
    for (final type in [
      'application/json',
      'application/problem+json; charset=utf-8',
      'Application/vnd.test+JSON;Charset=UTF-8',
    ]) {
      final rule = readSample(sample(action: {'contentType': type}))
          .rules
          .single
          .definition;
      expect(rule.contentType, type);
    }
    for (final type in [
      'text/json',
      'application/*+json',
      'application/+json',
      'application/json\n',
      'application/json; charset=gbk',
      'application/json; foo=1',
      'application/json\t',
    ]) {
      invalid(
        sample(action: {'contentType': type}),
        'invalid_content_type',
        path: '/rules/0/action/contentType',
      );
    }
  });

  test('模拟异常仅允许超时和连接失败，两种动作字段不能混用', () {
    const action = {'type': 'mockError', 'error': 'connection', 'delayMs': 20};
    final rule = readSample(sample(rule: {'action': action}))
        .rules
        .single
        .definition;
    expect(rule.kind, RuleKind.mockError);
    expect(rule.error, NetError.connection);
    expect(rule.delay.inMilliseconds, 20);
    for (final field in ['body', 'statusCode', 'contentType']) {
      invalid(
        sample(
          rule: {
            'action': {...action, field: null},
          },
        ),
        'unknown_field',
        path: '/rules/0/action/$field',
      );
    }
    invalid(
      sample(
        rule: {
          'action': {...action, 'error': 'http'},
        },
      ),
      'invalid_error',
    );
    invalid(
      sample(
        rule: {
          'action': {'type': 'mockError'},
        },
      ),
      'missing_field',
    );
    invalid(
      sample(
        rule: {
          'action': {...action, 'delayMs': 60001},
        },
      ),
      'out_of_range',
    );
    rejected(
      fixture('invalid/invalid-action'),
      'unknown_field',
      path: '/rules/0/action/error',
    );
    invalid(
      sample(action: {'type': 'rewrite'}),
      'invalid_action',
      path: '/rules/0/action/type',
    );
  });

  test('改变业务对象与查询条件的键顺序不会改变输出，数组顺序仍保留', () {
    final first = readSample(
      sample(
        match: {
          'query': {
            'z': ['2', '1'],
            'a': ['3'],
          },
        },
        action: {
          'body': [
            {'z': 1, 'a': 2},
          ],
        },
      ),
    );
    final second = readSample(
      sample(
        match: {
          'query': {
            'a': ['3'],
            'z': ['2', '1'],
          },
        },
        action: {
          'body': [
            {'a': 2, 'z': 1},
          ],
        },
      ),
    );
    expect(exchange.encode(first), orderedEquals(exchange.encode(second)));
    expect(first.rules.single.definition.query!['z'], ['2', '1']);
  });

  test('反复编码字节稳定，数组顺序、大整数、双精度、字符串、空数组和 null 均保留', () {
    final document = exchange.decode(
      withBody(r'[1,1.0,"1",[],null,true,{"id":9223372036854775807},"\\\"\n"]'),
    );
    final first = exchange.encode(document);
    expect(first, orderedEquals(exchange.encode(document)));
    final decoded = exchange.decode(first);
    expect(exchange.encode(decoded), orderedEquals(first));
    final values = decoded.rules.single.definition.body as List;
    expect(values[0], isA<int>());
    expect(values[1], isA<double>());
    expect(values[2], '1');
    expect(values[3], isEmpty);
    expect(values[4], isNull);
    expect(values[5], isTrue);
    expect(values[6], {'id': 9223372036854775807});
    expect(values[7], '\\"\n');
  });
}
