import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 核验作用域边界、跨动作优先级和并发占用次数。
void main() {
  final uri = Uri.parse('https://api.example.test/products');

  test('C02 二十个请求争用一次性 Mock 只有一个在等待前取得规则', () async {
    final book = RuleBook()..add(Rule.mock(times: 1));
    final attempts = List.generate(20, (_) async {
      final decision = book.select('API', 'GET', uri);
      await Future<void>.delayed(Duration.zero);
      return decision;
    });
    expect(book.rules.single.remaining, 0);
    final all = await Future.wait(attempts);
    expect(all.whereType<Rule>().single.kind, RuleKind.mock);
    expect(all.where((rule) => rule == null), hasLength(19));
    expect(book.rules.single.hits, 1);
  });

  test('C02 监听器同步重入也无法重复占用同一次机会', () {
    late RuleBook book;
    var reenter = false;
    Rule? nested;
    book = RuleBook(
      onChanged: () {
        if (!reenter) return;
        reenter = false;
        nested = book.select('API', 'GET', uri);
      },
    );
    book.add(Rule.mock(times: 1));
    reenter = true;
    expect(book.select('API', 'GET', uri)?.remaining, 0);
    expect(nested, isNull);
  });

  test('C02 三类动作先看优先级，再按列表顺序匹配第一条', () {
    final book = RuleBook()
      ..add(Rule.mock(priority: -3))
      ..add(Rule.mockError(error: NetError.timeout, priority: 4, times: 2))
      ..add(Rule.rewrite(fields: {'price': 7}, priority: 4, times: 1));
    expect(book.select('API', 'GET', uri)?.kind, RuleKind.mockError);
    book.move(2, 0);
    expect(book.select('API', 'GET', uri)?.kind, RuleKind.rewrite);
    expect(book.select('API', 'GET', uri)?.kind, RuleKind.mockError);
    expect(book.select('API', 'GET', uri)?.kind, RuleKind.mock);
    expect(book.rules.map((r) => r.hits), [1, 1, 2]);
    expect(book.rules[1].remaining, isNull);
  });

  test('作用域要求所有条件满足，保留路径大小写、编码斜杠和尾斜杠', () {
    final book = RuleBook()
      ..add(
        Rule.mock(
          client: 'API',
          host: 'API.Example.Test',
          scheme: 'HTTPS',
          port: 443,
          method: 'get',
          path: '/Ab%2Fc',
        ),
      );
    final target = Uri.parse('https://api.example.test/Ab%2Fc');
    expect(book.select('API', 'gEt', target), isNotNull);
    expect(book.select('Files', 'GET', target), isNull);
    expect(book.select('API', 'POST', target), isNull);
    for (final address in [
      'http://api.example.test:443/Ab%2Fc',
      'https://api.example.test:444/Ab%2Fc',
      'https://staging.example.test/Ab%2Fc',
      'https://api.example.test/ab%2Fc',
      'https://api.example.test/Ab/c',
      'https://api.example.test/Ab%2Fc/',
    ]) {
      expect(book.select('API', 'GET', Uri.parse(address)), isNull);
    }
    expect(book.rules.single.hits, 1);
  });

  test('只比较指定 Query，保留重复值出现顺序及空串', () {
    final book = RuleBook()
      ..add(
        Rule.mock(
          query: {
            'q': ['杯 子', 'b'],
            'x': [''],
          },
        ),
      );
    for (final query in [
      'q=杯+子&q=b',
      'x&q=b&q=杯+子',
      'x&q=杯+子',
      'x&q=杯+子&q=b&q=b',
      'x&q=%FF&q=b',
    ]) {
      expect(book.select('API', 'GET', Uri.parse('$uri?$query')), isNull);
    }
    final match = Uri.parse('$uri?q=杯+子&x&extra=ignored&q=b');
    expect(book.select('API', 'GET', match)?.hits, 1);
  });
}
