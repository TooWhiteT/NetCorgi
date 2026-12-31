import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// 通过真实规则匹配核对默认端口、编码路径、重复值顺序和客户端范围。
void main() {
  test('显式端口与协议默认端口一致，域名和方法大小写规范化', () {
    final implicit = readSample(
      sample(
        rule: {'enabled': true},
        match: {'scheme': 'HTTPS', 'host': 'API.EXAMPLE.TEST', 'method': 'get'},
      ),
    );
    final explicit = readSample(
      sample(rule: {'enabled': true}, match: {'port': 443}),
    );
    expect(exchange.encode(implicit), orderedEquals(exchange.encode(explicit)));
    final rule = implicit.rules.single.definition;
    expect(rule.method, 'GET');
    expect(rule.scheme, 'https');
    expect(rule.host, 'api.example.test');
    expect(rule.port, 443);
    expect(rule.client, isNull);
    final book = RuleBook()..add(rule);
    expect(
      book.select(
        'Other',
        'GET',
        Uri.parse('https://api.example.test/products'),
      ),
      isNotNull,
    );
    expect(
      book.select(
        'API',
        'GET',
        Uri.parse('https://api.example.test:8443/products'),
      ),
      isNull,
    );
    expect(
      readSample(sample(match: {'scheme': 'http'}))
          .rules
          .single
          .definition
          .port,
      80,
    );
    for (final port in [1, 65535]) {
      expect(
        readSample(sample(match: {'port': port})).rules.single.definition.port,
        port,
      );
    }
  });

  test('编码斜杠、尾斜杠、客户端大小写及已解码 Query 的重复值均影响实际命中', () {
    const query = {
      'tag': ['a', 'a', 'b'],
      'value': ['%2F', '', 'x+y'],
    };
    final document = readSample(
      sample(
        rule: {'enabled': true},
        match: {'client': 'Api', 'path': '/Orders/a%2Fb/', 'query': query},
      ),
    );
    final rule = exchange
        .decode(exchange.encode(document))
        .rules
        .single
        .definition;
    expect(rule.path, '/Orders/a%2Fb/');
    expect(rule.query, query);
    expect(() => rule.query!['tag']!.clear(), throwsUnsupportedError);
    final book = RuleBook()..add(rule);
    const url =
        'https://api.example.test/Orders/a%2Fb/?tag=a&tag=a&tag=b&value=%252F&value=&value=x%2By&extra=1';
    expect(book.select('API', 'GET', Uri.parse(url)), isNull);
    for (final changed in [
      url.replaceFirst('Orders', 'orders'),
      url.replaceFirst('%2F', '/'),
      url.replaceFirst('/?', '?'),
      url.replaceFirst('tag=a&tag=a&tag=b', 'tag=b&tag=a&tag=a'),
      url.replaceFirst('tag=a&', ''),
      url.replaceFirst('%252F', '%2F'),
    ]) {
      expect(book.select('Api', 'GET', Uri.parse(changed)), isNull);
    }
    expect(book.select('Api', 'GET', Uri.parse(url)), isNotNull);
  });

  test('允许独立 IP、单段主机和合法自定义方法，拒绝内嵌端口等无效地址', () {
    for (final host in ['localhost', '127.0.0.1', '[::1]', '2001:db8::1']) {
      final rule = readSample(sample(match: {'host': host, 'method': 'x-t_1'}))
          .rules
          .single
          .definition;
      expect(rule.host, host == '[::1]' ? '::1' : host);
      expect(rule.method, 'X-T_1');
    }
    for (final host in [
      '',
      '*.example.test',
      'user@api.test',
      'api.test:8443',
      '[::1]:80',
      'https://api.test',
      'api.test/path',
      'a b',
      'a..b',
      '-a.test',
      'api.test?x=1',
      'api.test#x',
      '999.0.0.1',
      '::x',
      'a' * 64,
    ]) {
      invalid(
        sample(match: {'host': host}),
        'invalid_host',
        path: '/rules/0/match/host',
      );
    }
    invalid(sample(match: {'scheme': 'ftp'}), 'invalid_scheme');
    for (final method in ['1', 'G ET', 'G/T', 'ß']) {
      invalid(sample(match: {'method': method}), 'invalid_method');
    }
    for (final port in [0, 65536]) {
      invalid(
        sample(match: {'port': port}),
        'out_of_range',
        path: '/rules/0/match/port',
      );
    }
    invalid(sample(match: {'port': 443.0}), 'invalid_type');
    invalid(sample(match: {'client': null}), 'invalid_type');
    for (final client in [' ', 'A\rB', 'a' * 129]) {
      invalid(sample(match: {'client': client}), 'invalid_label');
    }
  });

  test('路径必须与实际 URI 一致，拒绝点段、非法转义、分量混用和模板', () {
    for (final path in [
      '/',
      '/a//b/',
      '/%E5%95%86%E5%93%81',
      '/${'x' * 4095}',
    ]) {
      expect(
        readSample(sample(match: {'path': path})).rules.single.definition.path,
        path,
      );
    }
    for (final path in [
      '',
      'a',
      '/a/../b',
      '/a/.',
      '/%2e',
      '/%2E./b',
      '/a%2',
      '/%gg',
      '/a b',
      '/a?b=c',
      '/a#x',
      r'/a\b',
      '/%5C',
      '/items/{id}',
      '/:id',
      '/items/%7Bid%7D',
      '/商品',
      '/${'x' * 4096}',
    ]) {
      invalid(
        sample(match: {'path': path}),
        'invalid_path',
        path: '/rules/0/match/path',
      );
    }
  });

  test('Query 不能省略数组层或给出空条件，错误中不附加参数名', () {
    for (final query in [
      null,
      [],
      {},
      {'private': 'a'},
      {'private': []},
      {
        'private': [null],
      },
      {
        'private': ['a', 1],
      },
    ]) {
      final report = invalid(
        sample(match: {'query': query}),
        'invalid_query',
        path: '/rules/0/match/query',
      );
      expect(report.toString(), isNot(contains('private')));
    }
  });
}
