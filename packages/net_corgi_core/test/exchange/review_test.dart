import 'dart:convert';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'batch_fixtures.dart';

/// 用全量编码对照增量计量，单独核对动态隐私与 v1 匹配语义。
void main() {
  test('R05 空表、格式升级、过滤、版本和启停变化按真实编码计量', () {
    final book = RuleBook();

    /// 分隔符、控制字符和多字节文本均应计入最终快照。
    bool check(RuleArchive archive) {
      expect(
        archive.definitionBytes,
        utf8.encode(jsonEncode(archive.definitions)).length,
      );
      return true;
    }

    check(book.archive());
    final manual = book.add(
      Rule.mock(
        name: '中文😀',
        body: {'a': 'x\n"😀' * 30000},
        query: {
          'tag': ['一', '二'],
        },
      ),
    );
    book.add(Rule.mock(body: {'token': 'synthetic'}));
    book.add(Rule.rewrite(path: '/rewrite', fields: {'a': 'b'}));
    check(book.archive());
    expect(book.archive().rules, hasLength(2));
    check(book.archive().asFormat2());
    for (var i = 0; i < 12; i++) {
      book.setEnabled(manual.id, i.isOdd);
      check(book.archive());
    }
    final doc = batch([
      entry(
        'one',
        path: '/new',
        body: {'value': '中文' * 50000},
        scenario: 'normal',
      ),
      entry('two', path: '/other'),
    ]);
    final plan = book.previewMockImport(doc, preflight: check);
    final changed = plan.revise({'two': omit});
    expect(plan.isCurrent, isFalse);
    expect(changed.storageAccepted, isTrue);
    book.applyMockImport(changed);
    expect(book.archive().format, 2);
    check(book.archive());
  });

  test('R02 敏感键变化和动态回调拒绝使可见计划失效，恢复权限不能重用', () {
    var permit = true;
    final keys = <String>{};
    final policy = PrivacyConfig(sensitiveKeys: keys, allowPath: (_) => permit);
    final codec = MockExchange(privacy: policy);
    final book = RuleBook();
    final doc = batch([
      entry('first', body: {'field': 12}),
    ]);
    final plan = book.previewMockImport(doc, exchange: codec);
    expect(plan.checkVisibility(), isTrue);
    keys.add('field');
    expect(plan.checkVisibility(), isFalse);
    keys.clear();
    expect(plan.canApply, isFalse);
    book.applyMockImport(book.previewMockImport(doc, exchange: codec));
    final exported = book.previewMockExport(name: '本地', exchange: codec);
    permit = false;
    expect(exported.checkVisibility(), isFalse);
    permit = true;
    expect(exported.canExport, isFalse);
    expect(book.archive(privacy: policy).rules, hasLength(1));
    keys.add('field');
    book.invalidateMockPreviews();
    expect(book.archive(privacy: policy).rules, isEmpty);
    expect(book.rules.single.hits, 0);
  });

  test('R08 等价地址回导五条未变，不混淆查询重复值顺序与编码斜杠', () {
    final book = RuleBook();
    final entries = [
      for (var i = 0; i < 5; i++)
        entry(
          'item.$i',
          path: '/x/$i',
          match: {
            'query': {
              'q': ['a', 'b'],
            },
          },
        ),
    ];
    install(book, entries);
    for (final item in entries) {
      final match = item['match'] as Map;
      match['scheme'] = 'HTTPS';
      match['host'] = 'API.EXAMPLE.TEST';
      match['method'] = 'get';
      match.remove('port');
    }
    expect(book.previewMockImport(batch(entries)).summary.unchanged, 5);
    (entries[0]['match'] as Map)['query'] = {
      'q': ['b', 'a'],
    };
    (entries[1]['match'] as Map)['path'] = '/x%2F1';
    final result = book.previewMockImport(batch(entries));
    expect(result.items.where((e) => e.scopeChanged), hasLength(2));
  });

  test('R09 更新、移除和补充标签保留开关与使用次数', () {
    final book = RuleBook();
    install(book, [entry('item', times: 3)]);
    book.select('API', 'GET', productsUri);
    book.setEnabled(book.rules.single.id, false);
    for (final label in ['success', 'fresh', null]) {
      final plan = book.previewMockImport(
        batch([entry('item', times: 3, scenario: label)]),
        choices: {'item': choose},
      );
      expect(plan.items.single.draft.scenario, label);
      expect(book.applyMockImport(plan).updated, 1);
      final item = book.rules.single;
      expect(item.enabled, isFalse);
      expect(item.scenario, label);
      expect(item.hits, 1);
    }
  });
}
