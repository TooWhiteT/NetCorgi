import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// 创建带完整目标的本机规则，重用已有规则的不可变快照。
Rule _local({
  Object? body,
  Map<String, List<String>>? query,
  String path = '/products',
}) => Rule.mock(
  client: 'API',
  scheme: 'https',
  host: 'api.example.test',
  port: 443,
  method: 'GET',
  path: path,
  query: query,
  body: body,
);

/// 核对交换过程的输入拒绝、本机隐藏和输出排除，不改变现有规则。
void main() {
  test('多条输入中有一条敏感即整份拒绝，错误不含展示名、键名或值', () {
    final items = rules(3);
    items[1]['key'] = 'private.rule';
    items[1]['name'] = 'private-name';
    (items[1]['action'] as JsonObject)['body'] = [
      {
        'data': [
          {'API-Key': 'private-value'},
        ],
      },
    ];
    final error = invalid(
      sample(document: {'name': 'private-file', 'rules': items}),
      'sensitive_body',
      path: '/rules/1/action/body',
    );
    expect(error.issues.single.ruleIndex, 1);
    expect(error.toString(), isNot(contains('private')));
    expect(error.toString(), isNot(contains('API-Key')));
    rejected(
      fixture('invalid/sensitive-body'),
      'sensitive_body',
      path: '/rules/0/action/body',
    );
  });

  test('请求专用敏感键只限制 Query，同名响应允许读写且不删条件', () {
    const codec = MockExchange(
      privacy: PrivacyConfig(
        requestSensitiveKeys: {'envelope'},
        sensitiveKeys: {'personalId'},
      ),
    );
    const body = {'Envelope': 'synthetic'};
    final document = readSample(sample(action: {'body': body}), codec);
    expect(
      codec.decode(codec.encode(document)).rules.single.definition.body,
      body,
    );
    expect(codec.visibilityOf(_local(body: body)), MockRuleVisibility.allowed);
    for (final key in ['ENVELOPE', 'personal_id', 'Access-Token']) {
      final query = {
        key: ['synthetic'],
      };
      final error = invalid(
        sample(match: {'query': query}),
        'sensitive_query',
        path: '/rules/0/match/query',
        codec: codec,
      );
      expect(error.toString(), isNot(contains(key)));
      final local = _local(query: query);
      expect(codec.visibilityOf(local), MockRuleVisibility.hidden);
      expect(local.query, query);
    }
    invalid(
      sample(
        action: {
          'body': {'personal-id': 1},
        },
      ),
      'sensitive_body',
      codec: codec,
    );
  });

  test('各层的遮蔽标记均不得重新用于交换', () {
    invalid(
      sample(document: {'name': '文件$privacyPlaceholder'}),
      'privacy_placeholder',
      path: '/name',
    );
    invalid(
      sample(rule: {'name': privacyPlaceholder}),
      'privacy_placeholder',
      path: '/rules/0/name',
    );
    invalid(
      sample(match: {'client': privacyPlaceholder}),
      'privacy_placeholder',
    );
    invalid(sample(match: {'path': '/%5BREDACTED%5D'}), 'privacy_placeholder');
    for (final body in [
      privacyPlaceholder,
      {privacyPlaceholder: 'x'},
      [
        {
          'ok': ['x$privacyPlaceholder'],
        },
      ],
    ]) {
      invalid(sample(action: {'body': body}), 'sensitive_body');
      expect(
        exchange.visibilityOf(_local(body: body)),
        MockRuleVisibility.hidden,
      );
    }
    for (final query in [
      {
        privacyPlaceholder: ['x'],
      },
      {
        'q': [privacyPlaceholder],
      },
    ]) {
      invalid(sample(match: {'query': query}), 'sensitive_query');
    }
  });

  test('客户端受限要求显式指定，域名忽略大小写，禁止的目标不能预览或导出', () {
    const codec = MockExchange(
      privacy: PrivacyConfig(hosts: {'API.example.TEST'}, clients: {'API'}),
    );
    invalid(
      sample(),
      'incomplete_target',
      path: '/rules/0/match/client',
      codec: codec,
    );
    invalid(sample(match: {'client': 'api'}), 'target_denied', codec: codec);
    invalid(
      sample(match: {'client': 'API', 'host': 'other.example.test'}),
      'target_denied',
      codec: codec,
    );
    readSample(sample(match: {'client': 'API'}), codec);
    expect(codec.visibilityOf(_local()), MockRuleVisibility.allowed);
    expect(codec.visibilityOf(Rule.mock()), MockRuleVisibility.needsScope);
    expect(
      codec.visibilityOf(Rule.mock(body: {'token': 'synthetic'})),
      MockRuleVisibility.hidden,
    );
    expect(
      codec.visibilityOf(Rule.rewrite(fields: {'value': 1})),
      MockRuleVisibility.hidden,
    );
  });

  test('路径白名单检查实际编码路径和查询，拒绝或抛错均不回显原文', () {
    const query = {
      'q': ['first', 'second'],
    };
    Uri? received;
    final denied = MockExchange(
      privacy: PrivacyConfig(
        allowPath: (uri) {
          received = uri;
          return false;
        },
      ),
    );
    final throwing = MockExchange(
      privacy: PrivacyConfig(
        allowPath: (uri) {
          throw StateError('private-exception $uri');
        },
      ),
    );
    for (final codec in [denied, throwing]) {
      final error = invalid(
        sample(match: {'path': '/private%2Fdata/', 'query': query}),
        'path_denied',
        path: '/rules/0/match/path',
        codec: codec,
      );
      expect(error.toString(), isNot(contains('private')));
      expect(error.toString(), isNot(contains('first')));
      expect(
        codec.visibilityOf(_local(path: '/private%2Fdata/', query: query)),
        MockRuleVisibility.hidden,
      );
    }
    expect(received!.path, '/private%2Fdata/');
    expect(received!.port, 443);
    expect(received!.queryParametersAll, query);
  });

  test('正文开关与协议限制在读写两端均生效，显式空正文与模拟异常仍可用', () {
    final document = readSample(sample());
    for (final codec in [
      const MockExchange(privacy: PrivacyConfig(captureBodies: false)),
      const MockExchange(privacy: PrivacyConfig(bodySchemes: {'http'})),
    ]) {
      invalid(
        sample(),
        'body_denied',
        path: '/rules/0/action/body',
        codec: codec,
      );
      readSample(sample(action: {'body': null}), codec);
      readSample(
        sample(
          rule: {
            'action': {'type': 'mockError', 'error': 'timeout'},
          },
        ),
        codec,
      );
      expect(
        codec.visibilityOf(_local(body: false)),
        MockRuleVisibility.hidden,
      );
      expect(
        () => codec.encode(document),
        throwsA(
          isA<MockExchangeException>().having(
            (e) => e.issues.single.code,
            '回验隐私策略',
            'body_denied',
          ),
        ),
      );
    }
  });
}
