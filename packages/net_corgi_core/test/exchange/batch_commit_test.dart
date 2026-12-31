import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'batch_fixtures.dart';

/// 覆盖临时表预算、一次性计划、并发命中及提交期间的重入保护。
void main() {
  test('98 条基础上更新 4 条加 2 条刚好通过，额外 1 条被拒绝且不占用序号', () {
    var notifications = 0;
    final book = RuleBook(onChanged: () => notifications++);
    install(book, [
      for (var i = 0; i < 98; i++) entry('item.$i', enabled: false),
    ]);
    final before = book.rules;
    final delta = batch([
      for (var i = 0; i < 4; i++) entry('item.$i', body: 2),
      for (var i = 98; i < 101; i++) entry('item.$i', enabled: false),
    ]);
    final preview = book.previewMockImport(
      delta,
      choices: {for (var i = 0; i < 4; i++) 'item.$i': choose},
    );
    expect(preview.ruleCount, 101);
    expect(preview.tooManyRules, isTrue);
    expect(preview.tooManyBytes, isFalse);
    expect(preview.summary.updated, 4);
    expect(() => book.applyMockImport(preview), planError('import_blocked'));
    expect(book.rules, before);
    expect(book.archive().sequence, 98);
    expect(notifications, 1);
    final reduced = preview.revise({'item.100': omit});
    expect(reduced.ruleCount, 100);
    expect(reduced.canApply, isTrue);
    expect(book.applyMockImport(reduced).changes, 6);
    expect(book.rules.last.id, 'rule-100');
    expect(book.rules.map((r) => r.enabled), everyElement(isFalse));
    expect(notifications, 2);
  });

  test('字节预算包括标签与外部键，替换释放旧占用，复制只计定义', () {
    final document = batch([
      entry('abc', scenario: 'empty', enabled: false, body: 'x' * 80),
    ]);
    final size = RuleBook().previewMockImport(document).bytes;
    final tight = RuleBook(maxBytes: size - 1);
    final failed = tight.previewMockImport(document);
    expect(failed.tooManyBytes, isTrue);
    expect(failed.tooManyRules, isFalse);
    expect(() => tight.applyMockImport(failed), planError('import_blocked'));
    expect(tight.archive().sequence, 0);
    final book = RuleBook(maxBytes: size);
    book.applyMockImport(book.previewMockImport(document));
    final original = book.rules.single;
    final copy = RuleBook(maxBytes: size - 12);
    expect(copy.add(original).externalKey, isNull);
    expect(() => RuleBook(maxBytes: size - 13).add(original), throwsStateError);
    final changed = book.previewMockImport(
      batch([entry('abc', scenario: 'empty', enabled: false, body: 'x')]),
      choices: {'abc': choose},
    );
    expect(changed.bytes, size - 79);
    book.applyMockImport(changed);
    expect(book.previewMockImport(document).bytes, size - 79);
    book.remove(original.id);
    expect(book.previewMockImport(document).bytes, size);
  });

  test('I03 非法末项、取消、跨表提交、重复点击均不污染原表与通知', () {
    var calls = 0;
    final book = RuleBook(onChanged: () => calls++);
    final snapshot = book.archive();
    final broken = entry('bad')..remove('action');
    expect(
      () => book.previewMockImport(batch([entry('good'), broken])),
      throwsA(isA<MockExchangeException>()),
    );
    final doc = batch([entry('a')]);
    final cancelled = book.previewMockImport(doc);
    cancelled.cancel();
    expect(() => book.applyMockImport(cancelled), planError('stale_plan'));
    final choices = {'a': choose};
    final old = book.previewMockImport(doc, choices: choices);
    choices['a'] = omit;
    expect(old.summary.added, 1);
    final latest = old.revise({'a': turnOn});
    old.cancel();
    expect(() => book.applyMockImport(old), planError('stale_plan'));
    expect(() => RuleBook().applyMockImport(latest), planError('stale_plan'));
    expect(book.archive().revision, same(snapshot.revision));
    expect(book.archive().sequence, 0);
    expect(calls, 0);
    expect(book.applyMockImport(latest).changedIds, ['rule-1']);
    expect(() => book.applyMockImport(latest), planError('stale_plan'));
    expect(calls, 1);
  });

  test('I04/I06 排序、编辑、删除、增删往返、总开关和单条开关往返都废弃旧预览', () {
    for (final mutate in <void Function(RuleBook)>[
      (b) => b.move(0, 1),
      (b) => b.replace('rule-1', Rule.mock()),
      (b) => b.remove('rule-1'),
      (b) => b.remove(b.add(Rule.mock()).id),
      (b) {
        b.enabled = false;
        b.enabled = true;
      },
      (b) {
        b.setEnabled('rule-1', false);
        b.setEnabled('rule-1', true);
      },
      (b) => b.clear(),
    ]) {
      final book = RuleBook()
        ..add(Rule.mock())
        ..add(Rule.mock());
      final plan = book.previewMockImport(batch([entry('a')]));
      mutate(book);
      final before = book.rules;
      expect(plan.isCurrent, isFalse);
      expect(() => plan.revise({'a': choose}), planError('stale_plan'));
      expect(() => book.applyMockImport(plan), planError('stale_plan'));
      expect(book.rules, before);
    }
    final engine = NetCorgiEngine();
    final plan = engine.book.previewMockImport(batch([entry('a')]));
    engine.dispose();
    expect(plan.isCurrent, isFalse);
  });

  test('I07 提交前又命中一次则拒绝降低上限，恢复可用与范围变化分别确认', () {
    final book = RuleBook();
    install(book, [entry('a', times: 3)]);
    book.select('API', 'GET', productsUri);
    book.select('API', 'GET', productsUri);
    final lower = batch([entry('a', times: 2)]);
    final plan = book.previewMockImport(lower, choices: {'a': choose});
    expect(plan.items.single.proposed!.remaining, 0);
    book.select('API', 'GET', productsUri);
    expect(() => book.applyMockImport(plan), planError('stale_plan'));
    expect(book.rules.single.hits, 3);
    final blocked = book.previewMockImport(lower, choices: {'a': choose});
    expect(blocked.items.single.exceedsHits, isTrue);
    expect(blocked.canApply, isFalse);
    expect(blocked.revise({'a': omit}).canApply, isTrue);
    final changed = book.previewMockImport(
      batch([entry('a', path: '/other')]),
      choices: {'a': choose},
    );
    expect(changed.items.single.timesChanged, isTrue);
    expect(changed.items.single.needsScopeConfirmation, isTrue);
    expect(changed.items.single.needsReactivationConfirmation, isTrue);
    final scope = changed.revise({
      'a': const MockImportChoice(selected: true, confirmScope: true),
    });
    expect(scope.canApply, isFalse);
    final both = scope.revise({
      'a': const MockImportChoice(
        selected: true,
        confirmScope: true,
        confirmReactivation: true,
      ),
    });
    expect(both.canApply, isTrue);
    book.applyMockImport(both);
    expect(book.rules.single.hits, 3);
    expect(book.rules.single.times, isNull);
    expect(book.rules.single.path, '/other');
  });

  test('合并无关与持续规则的最新命中，持续改有限和竞争项耗尽需要重新确认', () {
    final book = RuleBook();
    install(book, [entry('a'), entry('b', path: '/other', times: 1)]);
    final update = book.previewMockImport(
      batch([entry('a', body: 2)]),
      choices: {'a': choose},
    );
    book.select('API', 'GET', productsUri);
    book.select('API', 'GET', productsUri.replace(path: '/other'));
    expect(update.canApply, isTrue);
    expect(
      update.preview('API', 'GET', productsUri.replace(path: '/other')).id,
      isNull,
    );
    book.applyMockImport(update);
    expect(book.rules.map((r) => r.hits), [1, 1]);
    expect(book.rules.last.remaining, 0);
    final limited = batch([entry('a', body: 2, times: 3)]);
    final pending = book.previewMockImport(limited, choices: {'a': choose});
    book.select('API', 'GET', productsUri);
    expect(pending.canApply, isFalse);
    book.applyMockImport(
      book.previewMockImport(limited, choices: {'a': choose}),
    );
    final addition = book.previewMockImport(batch([entry('c')]));
    expect(addition.items.single.disabledByConflict, isTrue);
    book.select('API', 'GET', productsUri);
    expect(addition.isCurrent, isFalse);
    expect(
      book
          .previewMockImport(batch([entry('c')]))
          .items
          .single
          .proposed!
          .enabled,
      isTrue,
    );
  });

  test('容量预检仅接收可保存项，异常、拒绝或回调重入均不提交过期整表', () {
    final book = RuleBook()..add(Rule.mock(body: {'token': 'synthetic'}));
    final doc = batch([entry('a', path: '/other')]);
    final snapshots = <RuleArchive>[];
    final preview = book.previewMockImport(
      doc,
      preflight: (archive) {
        snapshots.add(archive);
        if (snapshots.length == 2) throw StateError('private');
        return true;
      },
    );
    expect(snapshots.single.rules.single.externalKey, 'a');
    expect(snapshots.single.sequence, 2);
    expect(() => book.applyMockImport(preview), planError('import_blocked'));
    expect(book.rules, hasLength(1));
    final blocked = book.previewMockImport(doc, preflight: (_) => false);
    expect(blocked.storageAccepted, isFalse);
    expect(blocked.canApply, isFalse);
    var calls = 0;
    final reentrant = book.previewMockImport(
      doc,
      preflight: (_) {
        if (++calls == 2) book.select('API', 'GET', productsUri);
        return true;
      },
    );
    expect(() => book.applyMockImport(reentrant), planError('stale_plan'));
    expect(book.rules.single.hits, 1);
    expect(book.archive().sequence, 1);
  });

  test('通知中的同步重入只能看到完整的新状态，不能再次消费同一计划', () {
    late RuleBook book;
    late MockImportPlan plan;
    final observed = <int>[];
    Object? replay;
    book = RuleBook(
      onChanged: () {
        observed.add(book.rules.length);
        try {
          book.applyMockImport(plan);
        } catch (error) {
          replay = error;
        }
      },
    );
    plan = book.previewMockImport(
      batch([entry('a'), entry('b', enabled: false)]),
    );
    book.applyMockImport(plan);
    expect(observed, [2]);
    expect(replay, isA<MockPlanException>());
    expect(book.archive().sequence, 2);
  });

  test('预检内重复提交同一计划会被拦截，外层只提交一次', () {
    var calls = 0;
    Object? replay;
    late MockImportPlan plan;
    final book = RuleBook();
    plan = book.previewMockImport(
      batch([entry('a')]),
      preflight: (_) {
        if (++calls == 2) {
          try {
            book.applyMockImport(plan);
          } catch (error) {
            replay = error;
          }
        }
        return true;
      },
    );
    expect(book.applyMockImport(plan).added, 1);
    expect(calls, 2);
    expect(replay, isA<MockPlanException>());
    expect(book.archive().sequence, 1);
  });

  test('复核发现输入或同键原项不再可见，不能只提交剩余的新增项', () {
    final book = RuleBook();
    install(book, [entry('a', path: '/old')]);
    final before = book.rules;
    var denied = '';
    final codec = MockExchange(
      privacy: PrivacyConfig(allowPath: (uri) => uri.path != denied),
    );
    final doc = batch([entry('a', path: '/new'), entry('b', path: '/second')]);
    for (final path in ['/old', '/second']) {
      denied = '';
      final plan = book.previewMockImport(
        doc,
        exchange: codec,
        choices: const {
          'a': MockImportChoice(selected: true, confirmScope: true),
        },
      );
      denied = path;
      expect(
        () => book.applyMockImport(plan),
        path == '/old'
            ? planError('stale_plan')
            : throwsA(isA<MockExchangeException>()),
      );
      expect(book.rules, before);
      expect(book.archive().sequence, 1);
    }
  });

  test('在途延迟请求仍交付既有定义，更新后的请求使用新版本', () async {
    final engine = NetCorgiEngine(strictMock: true);
    addTearDown(engine.dispose);
    final book = engine.book;
    install(book, [entry('a', body: 1, delay: 15)]);
    final pending = resolve(engine);
    final update = book.previewMockImport(
      batch([entry('a', body: 2)]),
      choices: {'a': choose},
    );
    book.applyMockImport(update);
    expect(book.rules.single.hits, 1);
    expect((await resolve(engine)).response!.body, 2);
    expect((await pending).response!.body, 1);
    expect(book.rules.single.version, 2);
    expect(book.rules.single.hits, 2);
  });

  test('20 个并发请求中一次性 Mock 只命中一次，期间重导不回退计数', () async {
    for (final strict in [false, true]) {
      final engine = NetCorgiEngine(strictMock: strict);
      addTearDown(engine.dispose);
      final book = engine.book;
      final doc = batch([entry('once', times: 1, delay: 5)]);
      book.applyMockImport(book.previewMockImport(doc));
      final repeat = book.previewMockImport(doc);
      var mocked = 0;
      var transmitted = 0;
      var blocked = 0;
      final requests = List.generate(20, (index) async {
        final attempt = engine.start(productRequest);
        if (index == 0) expect(book.applyMockImport(repeat).unchanged, 1);
        if (!attempt.local) {
          transmitted++;
          attempt.finish(response: const NetResponse(statusCode: 200));
          return;
        }
        final result = await attempt.resolveLocal();
        if (result.error == NetError.local) {
          blocked++;
        } else {
          expect(result.response!.body, 1);
          mocked++;
        }
        attempt.finish(response: result.response, error: result.error);
      });
      await Future.wait(requests);
      expect([mocked, transmitted, blocked], strict ? [1, 0, 19] : [1, 19, 0]);
      expect(book.rules.single.hits, 1);
      expect(book.rules.single.remaining, 0);
    }
  });
}
