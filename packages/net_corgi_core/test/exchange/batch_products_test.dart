import 'dart:convert';
import 'dart:io';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'batch_fixtures.dart';
import 'fixtures.dart';

/// 提取商品样本的合成数据。
JsonObject _data(NetOutcome result) =>
    (result.response!.body as JsonObject)['data'] as JsonObject;

/// 通过公开入口验证商品文件和已有规则之间的往返、增量与身份语义。
void main() {
  final products = exchange.decode(fixture('products.netcorgi'));

  test('I01 商品文件首次导入只通知一次，空一次耗尽后重导不重置状态', () async {
    var changes = 0;
    final book = RuleBook(onChanged: () => changes++);
    final engine = NetCorgiEngine(book: book, strictMock: true);
    addTearDown(engine.dispose);
    final plan = book.previewMockImport(products);
    expect(plan.items.map((item) => item.proposed!.enabled), [
      true,
      false,
      false,
    ]);
    expect(plan.conflictCount, 0);
    expect(plan.preview('API', 'GET', productsUri).id, 'rule-1');
    expect(book.rules, isEmpty);
    expect(changes, 0);
    final first = book.applyMockImport(plan);
    expect(first.added, 3);
    expect(first.changedIds, ['rule-1', 'rule-2', 'rule-3']);
    expect(changes, 1);
    expect(book.rules.map((r) => r.scenario), ['success', 'empty', 'timeout']);
    expect(
      book.rules.map((r) => r.externalKey),
      products.rules.map((r) => r.key),
    );
    expect(book.rules.first.body, same(products.rules.first.definition.body));
    book.setEnabled('rule-2', true);
    expect(_data(await resolve(engine))['items'], isEmpty);
    expect((_data(await resolve(engine))['items'] as List).single['price'], 19);
    final before = book.rules;
    final revision = book.archive().revision;
    final count = changes;
    final repeat = book.previewMockImport(products);
    expect(repeat.summary.unchanged, 3);
    expect(repeat.items[1].switchDiffers, isTrue);
    expect(book.applyMockImport(repeat).changes, 0);
    expect(book.rules, before);
    expect(book.rules[1].remaining, 0);
    expect(book.rules[1].enabled, isTrue);
    expect(book.archive().revision, same(revision));
    expect(changes, count);

    final exported = book.previewMockExport(name: '商品演练');
    expect(exported.readyCount, 3);
    final bytes = book.exportMocks(exported);
    final decoded = exchange.decode(bytes);
    expect(decoded.source, 'netcorgi');
    expect(decoded.rules.map((r) => r.enabled), [true, false, false]);
    expect(decoded.rules[1].definition.times, 1);
    expect(decoded.rules.map((r) => r.scenario), [
      'success',
      'empty',
      'timeout',
    ]);
    expect(book.applyMockImport(book.previewMockImport(decoded)).unchanged, 3);
    expect(book.rules, before);
    expect(changes, count);
    final other = RuleBook();
    expect(other.applyMockImport(other.previewMockImport(decoded)).added, 3);
    expect(other.rules.map((r) => r.enabled), [true, false, false]);
    expect(other.rules[1].hits, 0);
    expect(other.rules[1].remaining, 1);
    expect(other.rules.last.error, NetError.timeout);

    final temp = await Directory.systemTemp.createTemp('netcorgi_m2_');
    addTearDown(() => temp.delete(recursive: true));
    final file = await File('${temp.path}/products.netcorgi.json')
        .writeAsBytes(bytes);
    final cli = await Process.run(Platform.resolvedExecutable, [
      'bin/netcorgi_validate.dart',
      file.path,
    ]);
    expect(cli.exitCode, 0);
    expect(jsonDecode(cli.stdout as String), {
      'format': MockExchange.format,
      'version': 1,
      'valid': true,
      'ruleCount': 3,
    });
  });

  test('商品价格从 29 更新到 19，保留六次命中、耗尽项和手建项，新增关闭的超时项', () {
    final old =
        jsonDecode(utf8.decode(fixture('products.netcorgi'))) as JsonObject;
    final entries = old['rules'] as List;
    entries.removeLast();
    entries.first['action']['body']['data']['items'][0]['price'] = 29;
    var changes = 0;
    final book = RuleBook(onChanged: () => changes++);
    book.applyMockImport(book.previewMockImport(readSample(old)));
    for (var i = 0; i < 6; i++) {
      book.select('API', 'GET', productsUri);
    }
    book.setEnabled('rule-2', true);
    book.select('API', 'GET', productsUri);
    final manual = book.add(Rule.mock(path: '/other'));
    final before = book.rules;
    final count = changes;
    final preview = book.previewMockImport(products);
    expect(preview.summary.skipped, 1);
    expect(preview.items.first.skipReason, 'keep_local');
    expect(preview.items.first.current!.body.toString(), contains('29'));
    final updated = preview.revise({products.rules.first.key: choose});
    expect(updated.summary.changes, 2);
    expect(updated.items.first.proposed!.body.toString(), contains('19'));
    expect(updated.conflictCount, 0);
    expect(book.rules, before);
    final result = book.applyMockImport(updated);
    expect(
      [result.added, result.updated, result.unchanged, result.skipped],
      [1, 1, 1, 0],
    );
    expect(changes, count + 1);
    expect(book.rules.map((r) => r.id), [
      'rule-1',
      'rule-2',
      'rule-3',
      'rule-4',
    ]);
    expect(book.rules.first.hits, 6);
    expect(book.rules.first.version, before.first.version + 1);
    expect(book.rules[1], same(before[1]));
    expect(book.rules[1].remaining, 0);
    expect(book.rules[2], same(manual));
    expect(book.rules.last.enabled, isFalse);
    expect(book.applyMockImport(book.previewMockImport(products)).unchanged, 3);
    expect(changes, count + 1);
  });

  test('身份随启停、排序、命中和手工替换保留，普通新增和复制均清空身份', () {
    final book = RuleBook();
    final input = entry('a', scenario: 'normal', times: 2);
    install(book, [input]);
    final imported = book.rules.single;
    final copy = book.duplicate(imported.id);
    final added = book.add(imported);
    for (final manual in [copy, added]) {
      expect(manual.externalKey, isNull);
      expect(manual.scenario, isNull);
    }
    book.setEnabled(imported.id, false);
    book.move(0, 2);
    book.setEnabled(imported.id, true);
    book.remove(copy.id);
    book.remove(added.id);
    final hit = book.select('API', 'GET', productsUri)!;
    expect(hit.externalKey, 'a');
    expect(hit.scenario, 'normal');
    expect(hit.hits, 1);
    final replaced = book.replace(hit.id, Rule.rewrite(fields: {'a': 1}));
    expect(replaced.hits, 0);
    expect(replaced.externalKey, 'a');
    expect(replaced.scenario, 'normal');
    final blocked = book.previewMockImport(
      batch([input]),
      choices: {'a': choose},
    );
    expect(blocked.items.single.skipReason, 'incompatible');
    expect(blocked.items.single.current, isNull);
    expect(book.applyMockImport(blocked).changes, 0);
    book.remove(imported.id);
    install(book, [input]);
    expect(book.rules.single.id, 'rule-4');
    expect(book.rules.single.hits, 0);
    expect(book.rules.single.version, 1);
  });

  test('重排文件、仅改开关或对象键顺序不改变本机，类型及数组顺序改变可预览', () {
    final book = RuleBook();
    install(book, [
      entry(
        'a',
        body: {
          'a': 1,
          'b': [1, 2],
        },
      ),
      entry('b', enabled: false),
    ]);
    final before = book.rules;
    final reordered = book.previewMockImport(
      batch([
        entry('b'),
        entry(
          'a',
          enabled: false,
          body: {
            'b': [1, 2],
            'a': 1,
          },
        ),
      ]),
    );
    expect(reordered.orderDiffers, isTrue);
    expect(reordered.items.every((item) => item.switchDiffers), isTrue);
    final result = book.applyMockImport(reordered);
    expect(result.unchanged, 2);
    expect(book.rules, before);
    for (final body in [
      {
        'a': 1.0,
        'b': [1, 2],
      },
      {
        'a': '1',
        'b': [1, 2],
      },
      {
        'a': 1,
        'b': [2, 1],
      },
    ]) {
      final plan = book.previewMockImport(
        batch([entry('a', body: body)]),
        choices: {'a': choose},
      );
      expect(plan.summary.updated, 1);
      expect(plan.items.single.scopeChanged, isFalse);
    }
  });
}
