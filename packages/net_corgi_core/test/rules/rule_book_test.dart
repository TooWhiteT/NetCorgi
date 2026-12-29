import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 验证规则注册、隔离、版本和容量限制。
void main() {
  final uri = Uri.parse('https://api.example.test/products');
  group('规则快照', () {
    test('命中后替换、删除或清空不改变在途版本，清空后标识不复用', () {
      final book = RuleBook();
      final registered = book.add(Rule.mock(body: '初始', times: 2));
      final selected = book.select('API', 'GET', uri)!;
      expect(registered.hits, 0);
      expect(selected.id, registered.id);
      expect(selected.hits, 1);
      expect(selected.version, registered.version);
      final replaced = book.replace(
        selected.id,
        Rule.mockError(error: NetError.connection, times: 3),
      );
      expect(replaced.id, registered.id);
      expect(replaced.version, selected.version + 1);
      expect(replaced.remaining, 3);
      expect(book.select('API', 'GET', uri)?.error, NetError.connection);
      book.clear();
      expect(book.rules, isEmpty);
      final again = book.add(registered);
      expect(again.id, isNot(selected.id));
      book.remove(again.id);
      expect(selected.mockBody(), '初始');
      expect(selected.remaining, 1);
      expect(() => book.remove(selected.id), throwsStateError);
    });

    test('Query、模拟体和读取到的列表均冻结，每次交付独立副本', () {
      final values = ['红'];
      final body = {'key': values};
      final query = {'色': values};
      final book = RuleBook();
      final stored = book.add(Rule.mock(body: body, query: query));
      values.add('蓝');
      query.clear();
      body.clear();
      expect(stored.query, {
        '色': ['红'],
      });
      expect(() => stored.query!.clear(), throwsUnsupportedError);
      expect(() => stored.query!['色']!.clear(), throwsUnsupportedError);
      expect(() => book.rules.clear(), throwsUnsupportedError);
      final frozen = stored.body as Map<String, Object?>;
      expect(() => frozen.clear(), throwsUnsupportedError);
      expect(
        () => (frozen['key'] as List<Object?>).clear(),
        throwsUnsupportedError,
      );
      final first = stored.mockBody() as Map<String, Object?>;
      (first['key'] as List<Object?>).add('绿');
      expect(stored.mockBody(), {
        'key': ['红'],
      });
    });

    test('复制有独立次数，开关和排序保留原规则余量', () {
      final book = RuleBook();
      final once = book.add(Rule.mock(times: 1));
      book.select('API', 'GET', uri);
      final copy = book.duplicate(once.id);
      expect(copy.remaining, 1);
      expect(copy.id, isNot(once.id));
      book.setEnabled(copy.id, false);
      expect(book.select('API', 'GET', uri), isNull);
      book.setEnabled(copy.id, true);
      book.move(1, 0);
      expect(book.rules.first.version, copy.version + 2);
      expect(book.rules.last.remaining, 0);
      expect(book.select('API', 'GET', uri)?.id, copy.id);
      expect(() => book.move(0, 2), throwsRangeError);
      expect(book.rules.map((e) => e.id), [copy.id, once.id]);
    });

    test('关闭总开关、模拟或改写能力时保留配置且不占次数', () {
      final onlyRewrite = RuleBook(enableMock: false)
        ..add(Rule.mock())
        ..add(Rule.mockError(error: NetError.timeout))
        ..add(Rule.rewrite(fields: {'price': 0}));
      expect(onlyRewrite.select('API', 'GET', uri)?.kind, RuleKind.rewrite);
      expect(onlyRewrite.rules.map((e) => e.hits), [0, 0, 1]);
      final onlyMock = RuleBook(enableRewrite: false)
        ..add(Rule.rewrite(fields: {'price': 0}))
        ..add(Rule.mock(times: 1))
        ..enabled = false;
      expect(onlyMock.select('API', 'GET', uri), isNull);
      expect(onlyMock.rules.last.remaining, 1);
      onlyMock.enabled = true;
      expect(onlyMock.select('API', 'GET', uri)?.kind, RuleKind.mock);
      expect(onlyMock.select('API', 'GET', uri), isNull);
      expect(onlyMock.rules.first.hits, 0);
    });

    test('订阅者通知异常不能将已命中的本地 Mock 改为放行', () {
      final book = RuleBook(onChanged: () => throw StateError('订阅者异常'));
      book.add(Rule.mock(body: '本地', times: 1));
      final selected = book.select('API', 'GET', uri);
      expect(selected?.mockBody(), '本地');
      expect(book.rules.single.remaining, 0);
      expect(book.select('API', 'GET', uri), isNull);
    });

    test('只在列表、总开关和命中数实际变化后通知', () {
      var changes = 0;
      final book = RuleBook(onChanged: () => changes++);
      final added = book.add(Rule.mock(times: 1));
      book.setEnabled(added.id, true);
      book.move(0, 0);
      book.enabled = true;
      book.select('API', 'GET', uri);
      book.select('API', 'GET', uri);
      book.enabled = false;
      book.clear();
      book.clear();
      expect(changes, 4);
    });
  });

  group('数据预算与参数校验', () {
    test('注册失败不覆盖已有规则，移除或清空可释放预算', () {
      final book = RuleBook(maxRules: 2, maxBytes: 100);
      final small = Rule.mock(body: '短文本');
      final large = Rule.mock(body: '测试' * 20);
      final first = book.add(small);
      expect(() => book.replace(first.id, large), throwsStateError);
      expect(book.rules.single.version, first.version);
      expect(() => book.add(large), throwsStateError);
      final copy = book.duplicate(first.id);
      expect(() => book.add(small), throwsStateError);
      book.remove(copy.id);
      book.add(small);
      book.clear();
      expect(book.add(small).id, isNot(first.id));
      expect(() => RuleBook(maxBytes: -1), throwsArgumentError);
      expect(() => RuleBook(maxRules: -1), throwsArgumentError);
      expect(() => RuleBook(maxRules: 0).add(small), throwsStateError);
    });

    test('字段值、Query 和匹配条件都计入数据量', () {
      final book = RuleBook(maxBytes: 120);
      final long = '😀' * 32;
      for (final rule in [
        Rule.mock(path: long),
        Rule.mock(
          query: {
            'q': [long],
          },
        ),
        Rule.rewrite(fields: {'name': long}),
        Rule.rewrite(
          edits: [
            JsonEdit.remove([long]),
          ],
        ),
      ]) {
        expect(() => book.add(rule), throwsStateError);
        expect(book.rules, isEmpty);
      }
    });

    test('大量空值也受规则节点上限约束，避免只靠字节数限制', () {
      final values = List.filled(250001, '');
      expect(() => Rule.mock(query: {'q': values}), throwsArgumentError);
    });

    test('拒绝非法配置和不可安全复制的值', () {
      final cyclic = <Object?>[];
      cyclic.add(cyclic);
      for (final create in [
        () => Rule.mock(statusCode: 0),
        () => Rule.mock(port: 65536),
        () => Rule.mock(times: 0),
        () => Rule.mock(delay: const Duration(microseconds: -1)),
        () => Rule.mock(query: {'k': []}),
        () => Rule.mockError(error: NetError.http),
        () => Rule.mock(body: cyclic),
        () => Rule.mock(body: double.infinity),
        () => Rule.mock(body: {1: 'x'}),
        () => Rule.mock(body: Object()),
        () => Rule.rewrite(),
        () => Rule.rewrite(fields: {}),
        () => Rule.rewrite(fields: {'a': 1}, onResponse: (body) => body),
        () => Rule.rewrite(
          edits: [
            JsonEdit.remove(['a']),
          ],
          fields: {'b': 1},
        ),
      ]) {
        expect(create, throwsArgumentError);
      }
    });
  });
}
