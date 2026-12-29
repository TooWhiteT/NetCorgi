import 'dart:convert';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 强制经过 JSON 编解码，避免内存引用相同掩盖格式缺陷。
RuleArchive _roundTrip(RuleBook book) => RuleArchive.fromJson(
  jsonDecode(jsonEncode(book.archive())) as Map<String, Object?>,
);

/// 验证快照往返、容量和权限收紧时的行为。
void main() {
  test('签名请求的敏感字段不落盘，响应同名数据仍可展示和模拟', () {
    const privacy = PrivacyConfig(requestSensitiveKeys: {'data'});
    final store = RecordStore(privacy: privacy);
    addTearDown(store.dispose);
    store.start(
      1,
      NetRequest(
        client: 'API',
        method: 'POST',
        uri: Uri.parse('https://example.test/a?data=private'),
        contentType: 'application/json',
        body: const {'data': 'private'},
      ),
      DateTime.utc(2026),
    );
    store.finish(
      1,
      Duration.zero,
      original: const NetResponse(
        statusCode: 200,
        contentType: 'application/json',
        body: {'data': 42},
      ),
    );
    final record = store.records.single;
    expect(record.uri.queryParameters['data'], privacyPlaceholder);
    expect(record.request.body, {'data': privacyPlaceholder});
    expect(record.original!.body, {'data': 42});
    final book = RuleBook()
      ..add(
        Rule.mock(
          query: {
            'data': ['private'],
          },
        ),
      )
      ..add(Rule.mock(body: {'data': 42}));
    expect(book.archive(privacy: privacy).rules.single.body, {'data': 42});
  });

  test('恢复匹配条件、排序、已耗尽次数、版本、总开关及递增标识', () {
    final book = RuleBook();
    final uri = Uri.parse('https://example.test:8080/a%2Fb?k=x&k=y');
    book.add(
      Rule.mock(
        name: '原规则',
        client: 'API',
        scheme: 'HTTPS',
        host: 'EXAMPLE.TEST',
        port: 8080,
        method: 'post',
        path: uri.path,
        query: {
          'k': ['x', 'y'],
        },
        priority: 8,
        times: 1,
        statusCode: 201,
        contentType: 'application/json; charset=utf-8',
        body: {
          'data': [23, null],
        },
        delay: const Duration(microseconds: 57),
      ),
    );
    final second = book.add(Rule.mockError(error: NetError.timeout));
    book.move(1, 0);
    book.setEnabled(second.id, false);
    book.remove(book.duplicate(second.id).id);
    final initial = book.archive();
    expect(book.select('API', 'POST', uri)?.name, '原规则');
    expect(book.archive().revision, same(initial.revision));
    expect(initial.rules.last.hits, 0);
    book.enabled = false;
    final restored = RuleBook()..restore(_roundTrip(book));
    expect(restored.enabled, isFalse);
    expect(restored.rules.first.version, 2);
    expect(restored.rules.first.enabled, isFalse);
    expect(restored.rules.first.error, NetError.timeout);
    final saved = restored.rules.last;
    expect(saved.remaining, 0);
    expect(saved.statusCode, 201);
    expect(saved.contentType, 'application/json; charset=utf-8');
    expect(saved.delay.inMicroseconds, 57);
    expect(saved.body, {
      'data': [23, null],
    });
    expect(saved.priority, 8);
    restored.enabled = true;
    expect(restored.select('API', 'POST', uri), isNull);
    final duplicate = restored.duplicate(saved.id);
    expect(duplicate.id, 'rule-4');
    expect(
      restored.select('API', 'POST', uri.replace(query: 'k=y&k=x')),
      isNull,
    );
    expect(restored.select('API', 'POST', uri)?.id, duplicate.id);
  });

  test('字段快捷方式与有序改写保留数组下标、带点的键、空值和整段替换', () {
    final book = RuleBook()
      ..add(Rule.rewrite(fields: {'a.b': null}))
      ..add(
        Rule.rewrite(
          edits: [
            JsonEdit.replace([], {
              'a.b': [1, 2],
            }),
            JsonEdit.remove(['a.b', 0]),
            JsonEdit.add(['a.b', 0], null),
            JsonEdit.replace(['a.b', 1], 3),
          ],
        ),
      );
    final saved = _roundTrip(book);
    expect(saved.rules.first.fields, {'a.b': null});
    expect(
      saved.rules.first.rewriteBody({
        'a': {'b': 1},
      }),
      {
        'a': {'b': null},
      },
    );
    expect(saved.rules.last.rewriteBody(null), {
      'a.b': [null, 3],
    });
  });

  test('回调、嵌套凭据、查询票据、敏感路径和脱敏占位只保留在当前会话', () {
    final book = RuleBook()
      ..add(Rule.rewrite(onResponse: (body) => body))
      ..add(
        Rule.mock(
          query: {
            'Access_Token': ['private'],
          },
        ),
      )
      ..add(Rule.rewrite(fields: {'a.password': 'private'}))
      ..add(
        Rule.mock(
          body: [
            {'cookie': 'private'},
          ],
        ),
      )
      ..add(Rule.mock(body: {'safe': privacyPlaceholder}))
      ..add(Rule.mock(body: {'otp': 'private'}))
      ..add(Rule.mock(body: {'price': 19}));
    const privacy = PrivacyConfig(sensitiveKeys: {'otp'});
    final filtered = book.archive(privacy: privacy);
    expect(filtered.rules.single.id, 'rule-7');
    expect(jsonEncode(filtered), isNot(contains('private')));
    expect(book.rules, hasLength(7));
    final target = RuleBook();
    expect(target.restore(_roundTrip(book), privacy: privacy), 1);
    expect(target.rules.single.id, 'rule-7');
  });

  test('损坏、越界或预算不足时整份拒绝，不得把匹配条件降为通配', () {
    final book = RuleBook()..add(Rule.mock(path: '/a', times: 1));
    final archive = book.archive();
    final json = archive.toJson();
    for (final invalid in [
      {...json, 'format': 2},
      {...json, 'sequence': 0},
      {
        ...json,
        'hits': [2],
      },
      {
        ...json,
        'hits': [-1],
      },
      {
        ...json,
        'hits': [0, 0],
        'rules': [...archive.definitions, ...archive.definitions],
      },
      {
        ...json,
        'rules': [archive.definitions.single..remove('path')],
      },
    ]) {
      expect(() => RuleArchive.fromJson(invalid), throwsFormatException);
    }
    for (final target in [RuleBook(maxRules: 0), RuleBook(maxBytes: 1)]) {
      expect(() => target.restore(archive), throwsStateError);
      expect(target.rules, isEmpty);
    }
    expect(() => book.restore(archive), throwsStateError);
  });
}
