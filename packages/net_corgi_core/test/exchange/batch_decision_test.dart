import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'batch_fixtures.dart';

/// 验证只读选择、批量竞争与严格模式对实际执行去向的影响。
void main() {
  test('J02 拟提交和实际匹配使用相同的 URI 和客户端，反复预览不扣次', () async {
    var notifications = 0;
    final book = RuleBook(onChanged: () => notifications++);
    final engine = NetCorgiEngine(book: book, strictMock: true);
    addTearDown(engine.dispose);
    final plan = book.previewMockImport(
      batch([
        entry(
          'exact',
          path: '/Orders/a%2Fb/',
          times: 1,
          match: {
            'client': 'API',
            'query': {
              'tag': ['a', 'b'],
            },
          },
        ),
      ]),
    );
    const url =
        'https://api.example.test:443/Orders/a%2Fb/?tag=a&tag=b&extra=1';
    final uri = Uri.parse(url);
    for (final other in [
      url.replaceFirst(':443', ':8443'),
      url.replaceFirst('Orders', 'orders'),
      url.replaceFirst('/?', '?'),
      url.replaceFirst('%2F', '/'),
      url.replaceFirst('tag=a&tag=b', 'tag=b&tag=a'),
    ]) {
      expect(plan.preview('API', 'get', Uri.parse(other)).id, isNull);
    }
    expect(plan.preview('Other', 'GET', uri).id, isNull);
    final expected = plan.preview('API', 'get', uri);
    expect(expected.id, 'rule-1');
    expect(notifications, 0);
    book.applyMockImport(plan);
    final request = NetRequest(client: 'API', method: 'get', uri: uri);
    for (var i = 0; i < 10; i++) {
      final preview = engine.preview(request);
      expect(preview.id, expected.id);
      expect(preview.version, expected.version);
      expect(preview.local, isTrue);
    }
    expect(notifications, 1);
    expect(book.rules.single.hits, 0);
    expect(engine.store.records, isEmpty);
    final attempt = engine.start(request);
    final outcome = await attempt.resolveLocal();
    attempt.finish(response: outcome.response);
    expect(outcome.response!.body, 1);
    expect(book.rules.single.hits, 1);
    expect(engine.preview(request).blockedReason, 'unmatched');
  });

  test('I02 改写优先时严格模式本地失败且扣次，关闭改写能力才会改选 Mock', () async {
    for (final strict in [true, false]) {
      for (final allowRewrite in [true, false]) {
        final book = RuleBook(enableRewrite: allowRewrite);
        final engine = NetCorgiEngine(book: book, strictMock: strict);
        addTearDown(engine.dispose);
        final rewrite = book.add(
          Rule.rewrite(priority: 10, times: 1, fields: {'price': 19}),
        );
        final initial = book.previewMockImport(batch([entry('a')]));
        expect(initial.items.single.disabledByConflict, allowRewrite);
        expect(initial.items.single.proposed!.enabled, !allowRewrite);
        final active = initial.revise({'a': turnOn});
        expect(active.canApply, !allowRewrite);
        if (allowRewrite) {
          expect(active.conflicts.single.preferredId, rewrite.id);
          expect(active.conflicts.single.preferredKind, RuleKind.rewrite);
          expect(
            () => book.applyMockImport(active),
            planError('import_blocked'),
          );
        }
        final plan = active.confirmConflicts();
        final preview = plan.preview(
          'API',
          'GET',
          productsUri,
          strictMock: strict,
        );
        expect(preview.local, strict || !allowRewrite);
        expect(
          preview.blockedReason,
          strict && allowRewrite ? 'rewriteBlocked' : null,
        );
        expect(preview.kind, allowRewrite ? RuleKind.rewrite : RuleKind.mock);
        book.applyMockImport(plan);
        expect(engine.preview(productRequest).id, preview.id);
        final attempt = engine.start(productRequest);
        expect(attempt.local, preview.local);
        if (attempt.local) {
          final outcome = await attempt.resolveLocal();
          expect(outcome.reason, preview.blockedReason);
          attempt.finish(response: outcome.response, error: outcome.error);
        } else {
          final response = attempt.finish(
            response: const NetResponse(body: {'price': 29}),
          );
          expect(response!.body, {'price': 19});
        }
        expect(book.rules.first.hits, allowRewrite ? 1 : 0);
        expect(book.rules.last.hits, allowRewrite ? 0 : 1);
        expect(engine.preview(productRequest).kind, RuleKind.mock);
      }
    }
    final unavailable = RuleBook(enableMock: false);
    expect(
      () => unavailable.previewMockImport(batch([entry('a')])),
      planError('mock_unavailable'),
    );
  });

  test('I08 同键替换只计算新范围，第一页只与通用页相交，调整选择撤销并存确认', () {
    final book = RuleBook();
    install(book, [entry('general', path: '/old')]);
    final selected = book.previewMockImport(
      batch([
        entry(
          'page1',
          priority: 10,
          match: {
            'query': {
              'page': ['1'],
            },
          },
        ),
        entry('general', body: 2),
        entry(
          'page2',
          priority: 10,
          match: {
            'query': {
              'page': ['2'],
            },
          },
        ),
      ]),
      choices: const {
        'general': MockImportChoice(selected: true, confirmScope: true),
        'page1': turnOn,
        'page2': turnOn,
      },
    );
    expect(selected.conflictCount, 2);
    expect(selected.conflicts.map((c) => c.otherId), everyElement('rule-1'));
    expect(selected.conflicts.map((c) => c.preferredId), ['rule-2', 'rule-3']);
    expect(selected.canApply, isFalse);
    final confirmed = selected.confirmConflicts();
    expect(confirmed.canApply, isTrue);
    final revised = confirmed.revise({'page2': omit});
    expect(confirmed.isCurrent, isFalse);
    expect(revised.conflictCount, 1);
    expect(revised.canApply, isFalse);
    final finalPlan = revised.confirmConflicts();
    for (final page in ['1', '2', '3']) {
      final uri = productsUri.replace(queryParameters: {'page': page});
      expect(
        finalPlan.preview('API', 'GET', uri).id,
        page == '1' ? 'rule-2' : 'rule-1',
      );
    }
    expect(
      finalPlan.preview('API', 'GET', productsUri.replace(path: '/old')).id,
      isNull,
    );
    book.applyMockImport(finalPlan);
    expect(book.rules.map((r) => r.externalKey), ['general', 'page1']);
  });

  test('暂停时可查看恢复后的竞争顺序，同级按列表优先，关闭或耗尽项不竞争', () {
    final book = RuleBook();
    final first = book.add(Rule.mock(times: 1));
    book.select('API', 'GET', productsUri);
    book.add(Rule.mock(enabled: false));
    final existing = book.add(Rule.mock());
    book.enabled = false;
    final plan = book.previewMockImport(
      batch([entry('new')]),
      choices: {'new': turnOn},
    );
    expect(plan.conflictCount, 1);
    expect(plan.conflicts.single.preferredId, existing.id);
    expect(
      plan.preview('API', 'GET', productsUri, strictMock: true).blockedReason,
      'mockDisabled',
    );
    expect(plan.preview('API', 'GET', productsUri).local, isFalse);
    expect(
      plan.preview('API', 'GET', productsUri, resume: true).id,
      existing.id,
    );
    expect(book.applyMockImport(plan.confirmConflicts()).enabled, isFalse);
    expect(book.enabled, isFalse);
    expect(book.rules.first.id, first.id);
    expect(book.rules.first.remaining, 0);
    book.enabled = true;
    expect(book.select('API', 'GET', productsUri)!.id, existing.id);
  });

  test('仅共同查询键完全一致才竞争，候选之间同级按文件顺序决定', () {
    final book = RuleBook();
    final plan = book.previewMockImport(
      batch([
        entry(
          'a',
          match: {
            'query': {
              'tag': ['a', 'b'],
            },
          },
        ),
        entry(
          'b',
          match: {
            'query': {
              'tag': ['b', 'a'],
            },
          },
        ),
        entry(
          'c',
          match: {
            'query': {
              'page': ['1'],
            },
          },
        ),
        entry('other', match: {'host': 'other.example.test'}),
      ]),
    );
    expect(plan.conflictCount, 2);
    expect(plan.conflicts.map((c) => c.preferredId), ['rule-1', 'rule-2']);
    expect(plan.conflicts.map((c) => c.otherId), everyElement('rule-3'));
    expect(plan.summary.added, 4);
    expect(plan.canApply, isFalse);
    final simple = plan.revise({'c': omit});
    expect(simple.canApply, isTrue);
    expect(simple.conflicts, isEmpty);
    expect(book.applyMockImport(simple).added, 3);
  });

  test('重叠明细有界且无关的既有竞争对无需重新确认', () {
    final book = RuleBook();
    for (var i = 0; i < 60; i++) {
      book.add(Rule.mock(path: '/products'));
    }
    final plan = book.previewMockImport(
      batch([entry('x')]),
      choices: {'x': turnOn},
    );
    expect(plan.conflictCount, 60);
    expect(plan.conflicts, hasLength(MockExchange.maxIssues));
    expect(() => plan.conflicts.clear(), throwsUnsupportedError);
    final other = book.previewMockImport(batch([entry('y', path: '/other')]));
    expect(other.canApply, isTrue);
    expect(other.conflictCount, 0);
  });
}
