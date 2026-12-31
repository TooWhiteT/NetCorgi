import 'dart:convert';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import '../exchange/batch_fixtures.dart';

/// 经真实 JSON 文本重建快照，避免对象引用掩盖字段丢失。
Map<String, Object?> _json(RuleArchive archive) =>
    jsonDecode(jsonEncode(archive)) as Map<String, Object?>;

/// 检查存档双版本、外部身份唯一性和整份拒绝行为。
void main() {
  test('S01 格式 1 保留旧定义、开关、排序与命中，计数及总开关不升级格式', () {
    final book = RuleBook();
    final a = book.add(Rule.mock(times: 3));
    final b = book.add(Rule.mockError(error: NetError.timeout));
    book.setEnabled(b.id, false);
    book.move(1, 0);
    book.select('API', 'GET', productsUri);
    book.enabled = false;
    final old = book.archive();
    expect(old.format, 1);
    expect(old.definitions.first.containsKey('externalKey'), isFalse);
    expect(old.definitions.first.containsKey('scenario'), isFalse);
    final restored = RuleBook()..restore(RuleArchive.fromJson(_json(old)));
    expect(restored.enabled, isFalse);
    expect(restored.rules.map((r) => r.id), [b.id, a.id]);
    expect(restored.rules.map((r) => r.version), [2, 1]);
    expect(restored.rules.first.enabled, isFalse);
    expect(restored.rules.last.remaining, 2);
    expect(restored.rules.map((r) => r.externalKey), everyElement(isNull));
    restored.enabled = true;
    restored.select('API', 'GET', productsUri);
    expect(restored.archive().format, 1);
    expect(restored.archive().rules.last.remaining, 1);
  });

  test('格式 2 每项显式含身份字段，重启后同键不新增且耗尽不复活', () {
    final book = RuleBook()..add(Rule.mock(path: '/other'));
    final inputs = [
      entry('item', times: 1, scenario: 'empty'),
      entry('later', enabled: false),
    ];
    install(book, inputs);
    book.select('API', 'GET', productsUri);
    final saved = book.archive();
    expect(saved.format, 2);
    expect(saved.metadata['format'], 2);
    for (final definition in saved.definitions) {
      expect(definition.containsKey('externalKey'), isTrue);
      expect(definition.containsKey('scenario'), isTrue);
    }
    expect(saved.definitions.first['externalKey'], isNull);
    expect(saved.definitions.first['scenario'], isNull);
    final restored = RuleBook()..restore(RuleArchive.fromJson(_json(saved)));
    expect(restored.rules[1].id, 'rule-2');
    expect(restored.rules[1].scenario, 'empty');
    expect(restored.rules[1].remaining, 0);
    expect(install(restored, inputs).unchanged, 2);
    expect(restored.select('API', 'GET', productsUri), isNull);
    expect(restored.rules.last.externalKey, 'later');
    expect(restored.rules.last.enabled, isFalse);
    expect(restored.duplicate('rule-2').externalKey, isNull);
    restored.clear();
    expect(restored.archive().format, 2);
  });

  test('仅不可保存项带外部键时不需要升级，过滤之后才决定候选版本', () {
    final book = RuleBook();
    install(book, [entry('a')]);
    book.replace(book.rules.single.id, Rule.mock(body: {'token': 'synthetic'}));
    book.add(Rule.mock(path: '/other'));
    final saved = book.archive();
    expect(saved.rules, hasLength(1));
    expect(saved.format, 1);
    expect(saved.asFormat2().rules, same(saved.rules));
    expect(saved.asFormat2().revision, same(saved.revision));
  });

  test('未知版本、混合格式、重复键、丢失字段与非法标签都整份拒绝', () {
    final book = RuleBook();
    install(book, [entry('a'), entry('b', enabled: false)]);
    final archive = book.archive();
    for (final format in [0, 1, 2.0, 3, '2', null]) {
      expect(
        () => RuleArchive.fromJson({..._json(archive), 'format': format}),
        throwsFormatException,
      );
    }
    for (final mutate in <void Function(Map<String, Object?>)>[
      (e) => e.remove('externalKey'),
      (e) => e.remove('scenario'),
      (e) => e['externalKey'] = 'a',
      (e) => e['externalKey'] = 'Wrong',
      (e) => e['externalKey'] = 1,
      (e) => e['scenario'] = 'Uppercase',
      (e) => e['scenario'] = false,
    ]) {
      final data = _json(archive);
      mutate((data['rules'] as List).last as Map<String, Object?>);
      final target = RuleBook();
      expect(
        () => target.restore(RuleArchive.fromJson(data)),
        throwsFormatException,
      );
      expect(target.rules, isEmpty);
      expect(target.archive().sequence, 0);
    }
  });
}
