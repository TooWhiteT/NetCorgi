import 'dart:convert';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'batch_fixtures.dart';
import 'fixtures.dart';

/// 构造非文件来源的本地 Mock，带可选的查询、正文和交付约束。
Rule _manual({
  String path = '/products',
  Object? body = 1,
  Map<String, List<String>>? query,
  String contentType = 'application/json',
  Duration delay = Duration.zero,
  int? times,
}) => Rule.mock(
  name: '列表',
  method: 'GET',
  scheme: 'https',
  host: 'api.example.test',
  port: 443,
  path: path,
  query: query,
  body: body,
  delay: delay,
  contentType: contentType,
  times: times,
);

/// 通过真实导出和重新读取验证可分享副本，无须访问私有候选表。
void main() {
  test('E01 只导出选中的安全可表达项，顺序来自本机且文件不带内部状态', () {
    final book = RuleBook();
    final a = book.add(_manual());
    book.add(Rule.rewrite(fields: {'value': 1}));
    book.add(Rule.rewrite(onResponse: (value) => value));
    book.add(
      _manual(
        query: {
          'Authorization': ['private'],
        },
      ),
    );
    book.add(
      _manual(
        body: [
          {'token': 'private'},
        ],
      ),
    );
    book.add(_manual(body: privacyPlaceholder));
    book.add(_manual(contentType: 'text/plain'));
    book.add(_manual(delay: const Duration(microseconds: 1001)));
    book.add(_manual(delay: const Duration(minutes: 2)));
    final b = book.add(_manual(path: '/orders'));
    book.enabled = false;
    final before = book.rules;
    final snapshot = book.archive();
    final ids = book.rules.reversed.map((r) => r.id).toSet();
    final plan = book.previewMockExport(name: '交换', ids: ids);
    ids.clear();
    expect(plan.items, hasLength(10));
    expect(plan.readyCount, 2);
    for (final item in plan.items.skip(1).take(8)) {
      expect(item.state, MockExportState.excluded);
      expect(item.draft, isNull);
    }
    expect(plan.items.first.draft!.key, 'mock.products.get');
    expect(plan.items.last.draft!.key, 'mock.orders.get');
    final bytes = book.exportMocks(plan);
    final doc = exchange.decode(bytes);
    expect(doc.rules.map((d) => d.definition.path), ['/products', '/orders']);
    expect(doc.rules.map((d) => d.enabled), [true, true]);
    final text = utf8.decode(bytes);
    for (final forbidden in [
      'private',
      'token',
      'Authorization',
      privacyPlaceholder,
      '"hits"',
      '"id"',
      '"strictMock"',
      'rule-',
    ]) {
      expect(text, isNot(contains(forbidden)));
    }
    expect(book.rules, before);
    expect(book.enabled, isFalse);
    expect(book.archive().revision, same(snapshot.revision));
    expect(book.rules.first.externalKey, isNull);
    expect(() => book.exportMocks(plan), planError('stale_plan'));
    final selected = book.previewMockExport(name: '部分', ids: {b.id, a.id});
    expect(selected.items.map((i) => i.id), [a.id, b.id]);
  });

  test('无键规则可编辑候选键，重复或非法键需解决，同定义回导保留手建项', () {
    final book = RuleBook();
    final first = book.add(_manual());
    final second = book.add(_manual(body: 2));
    final duplicates = book.previewMockExport(name: '重复');
    expect(
      duplicates.items.map((e) => e.candidateKey),
      everyElement('mock.products.get'),
    );
    expect(
      duplicates.items.map((item) => item.reason),
      everyElement('duplicate_key'),
    );
    expect(duplicates.canExport, isFalse);
    expect(() => book.exportMocks(duplicates), planError('export_blocked'));
    final invalid = book.previewMockExport(
      name: '非法',
      options: {first.id: const MockExportOptions(key: 'Invalid')},
    );
    expect(invalid.canExport, isFalse);
    final edited = book.previewMockExport(
      name: '手工',
      options: {
        first.id: const MockExportOptions(key: 'catalog.success'),
        second.id: const MockExportOptions(key: 'catalog.other'),
      },
    );
    expect(edited.items.first.keyEditable, isTrue);
    final doc = exchange.decode(book.exportMocks(edited));
    expect(doc.rules.map((d) => d.key), ['catalog.success', 'catalog.other']);
    final incoming = book.previewMockImport(doc);
    expect(incoming.summary.skipped, 2);
    expect(incoming.items.first.skipReason, 'manual_duplicate');
    final separate = incoming.revise({'catalog.success': choose});
    expect(separate.items.first.disabledByConflict, isTrue);
    expect(book.applyMockImport(separate).added, 1);
    expect(book.rules.first.externalKey, isNull);
    expect(book.rules.last.externalKey, 'catalog.success');
    expect(book.rules.last.enabled, isFalse);
    expect(book.rules.last.id, isNot(first.id));
  });

  test('未指定范围必须显式补齐有效端口，补齐只作用于副本且再次检查隐私', () {
    final book = RuleBook();
    final local = book.add(Rule.mock(path: '/products', body: {'ok': true}));
    const codec = MockExchange(
      privacy: PrivacyConfig(clients: {'API'}, hosts: {'api.example.test'}),
    );
    final incomplete = book.previewMockExport(name: '未补齐', exchange: codec);
    expect(incomplete.items.single.state, MockExportState.needsScope);
    expect(incomplete.items.single.missing, {
      'scheme',
      'host',
      'port',
      'method',
      'client',
    });
    expect(incomplete.items.single.draft, isNull);
    expect(() => book.exportMocks(incomplete), planError('export_blocked'));
    final missingPort = book.previewMockExport(
      name: '端口',
      exchange: codec,
      options: {
        local.id: const MockExportOptions(
          client: 'API',
          scheme: 'https',
          host: 'api.example.test',
          method: 'get',
        ),
      },
    );
    expect(missingPort.items.single.missing, {'port'});
    final denied = book.previewMockExport(
      name: '拒绝',
      exchange: codec,
      options: {
        local.id: const MockExportOptions(
          client: 'Other',
          scheme: 'https',
          host: 'api.example.test',
          port: 443,
          method: 'GET',
        ),
      },
    );
    expect(denied.items.single.state, MockExportState.excluded);
    final complete = book.previewMockExport(
      name: '补齐',
      exchange: codec,
      options: {
        local.id: const MockExportOptions(
          client: 'API',
          scheme: 'https',
          host: 'api.example.test',
          port: 8443,
          method: 'get',
          path: '/cannot-override',
          key: 'custom.get',
        ),
      },
    );
    expect(complete.items.single.draft!.definition.body, same(local.body));
    final rule = codec
        .decode(book.exportMocks(complete))
        .rules
        .single
        .definition;
    expect(rule.client, 'API');
    expect(rule.method, 'GET');
    expect(rule.path, '/products');
    expect(rule.port, 8443);
    // 从补齐草稿创建的规则和从文件读取的同一定义必须具有完全一致的预算。
    final fromDraft = RuleBook()..add(complete.items.single.draft!.definition);
    final fromFile = RuleBook()..add(rule);
    final input = batch([entry('size', path: '/other')]);
    expect(
      fromDraft.previewMockImport(input).bytes,
      fromFile.previewMockImport(input).bytes,
    );
    expect(book.rules.single, same(local));
    expect(local.port, isNull);
    expect(local.client, isNull);
  });

  test('E02 初始三次已用两次，回导原表剩一次，新表关闭并从零开始', () {
    final book = RuleBook();
    install(book, [entry('three', times: 3, scenario: 'success')]);
    book.select('API', 'GET', productsUri);
    book.select('API', 'GET', productsUri);
    final local = book.rules.single;
    final plan = book.previewMockExport(
      name: '有限',
      options: {local.id: const MockExportOptions(key: 'cannot.override')},
    );
    final draft = plan.items.single.draft!;
    expect(draft.key, 'three');
    expect(draft.scenario, 'success');
    expect(draft.enabled, isFalse);
    expect(draft.definition.id, isEmpty);
    expect(draft.definition.hits, 0);
    final doc = exchange.decode(book.exportMocks(plan));
    expect(doc.rules.single.definition.times, 3);
    expect(book.applyMockImport(book.previewMockImport(doc)).unchanged, 1);
    expect(book.rules.single, same(local));
    expect(local.enabled, isTrue);
    expect(local.remaining, 1);
    final other = RuleBook();
    other.applyMockImport(other.previewMockImport(doc));
    expect(other.rules.single.enabled, isFalse);
    expect(other.rules.single.remaining, 3);
    other.setEnabled(other.rules.single.id, true);
    expect(other.select('API', 'GET', productsUri)!.remaining, 2);
  });

  test('E03 首次命中废弃旧输出，后续有限次或持续命中不改变开关', () {
    final book = RuleBook()..add(_manual(times: 3));
    final first = book.previewMockExport(name: '有限');
    expect(first.items.single.draft!.enabled, isTrue);
    book.select('API', 'GET', productsUri);
    expect(first.isCurrent, isFalse);
    expect(() => book.exportMocks(first), planError('stale_plan'));
    final used = book.previewMockExport(name: '已用');
    book.select('API', 'GET', productsUri);
    expect(
      exchange.decode(book.exportMocks(used)).rules.single.enabled,
      isFalse,
    );
    final other = book.add(_manual(path: '/other'));
    final ongoing = book.previewMockExport(name: '持续', ids: {other.id});
    book.select('API', 'GET', productsUri.replace(path: '/other'));
    expect(
      exchange.decode(book.exportMocks(ongoing)).rules.single.enabled,
      isTrue,
    );
    final changed = book.previewMockExport(name: '定义变化');
    book.move(0, 1);
    expect(() => book.exportMocks(changed), planError('stale_plan'));
    final cancelled = book.previewMockExport(name: '取消');
    cancelled.cancel();
    expect(() => book.exportMocks(cancelled), planError('stale_plan'));
  });

  test('E04 现有敏感目标不进入差异或导出，回调抛错和策略收紧阻断旧文件', () {
    final book = RuleBook();
    install(book, [entry('key', path: '/private')]);
    final local = book.rules.single;
    var allow = false;
    final codec = MockExchange(
      privacy: PrivacyConfig(
        allowPath: (uri) {
          if (uri.path == '/private' && !allow) throw StateError('private');
          return true;
        },
        requestSensitiveKeys: {'envelope'},
      ),
    );
    final plan = book.previewMockImport(
      batch([entry('key')]),
      choices: {'key': choose},
      exchange: codec,
    );
    expect(plan.items.single.current, isNull);
    expect(plan.items.single.skipReason, 'hidden');
    expect(book.applyMockImport(plan).changes, 0);
    expect(book.rules.single, same(local));
    final hidden = book.previewMockExport(name: '隐私', exchange: codec);
    expect(hidden.items.single.draft, isNull);
    expect(hidden.items.single.reason, 'path_denied');
    allow = true;
    final share = book.previewMockExport(name: '隐私', exchange: codec);
    expect(share.canExport, isTrue);
    allow = false;
    expect(() => book.exportMocks(share), planError('stale_plan'));
    final sensitive = book.replace(
      local.id,
      _manual(
        query: {
          'envelope': ['private'],
        },
      ),
    );
    final skipped = book.previewMockImport(
      batch([entry('key', body: 2)]),
      exchange: codec,
    );
    expect(skipped.items.single.skipReason, 'hidden');
    expect(skipped.items.single.current, isNull);
    expect(book.rules.single, same(sensitive));
    book.add(_manual(body: {'envelope': 'ok'}));
    final mixed = book.previewMockExport(name: '请求专用', exchange: codec);
    expect(mixed.readyCount, 1);
    final bytes = book.exportMocks(mixed);
    expect(utf8.decode(bytes), isNot(contains('private')));
    expect(codec.decode(bytes).rules.single.definition.body, {
      'envelope': 'ok',
    });
  });

  test('编码回验期间首次命中时不交付旧字节，路径检查不能再次导出同一计划', () {
    final book = RuleBook()..add(_manual(times: 1));
    var calls = 0;
    Object? replay;
    late MockExportPlan plan;
    final codec = MockExchange(
      privacy: PrivacyConfig(
        allowPath: (uri) {
          calls++;
          if (calls == 2) {
            try {
              book.exportMocks(plan);
            } catch (error) {
              replay = error;
            }
          }
          if (calls == 3) book.select('API', 'GET', productsUri);
          return true;
        },
      ),
    );
    plan = book.previewMockExport(name: '回验', exchange: codec);
    expect(() => book.exportMocks(plan), planError('stale_plan'));
    expect(replay, isA<MockPlanException>());
    expect(book.rules.single.remaining, 0);
    expect(
      book.previewMockExport(name: '最新').items.single.draft!.enabled,
      isFalse,
    );
  });

  test('本机容量可以大于交换格式上限，多于 100 项须先减少选择', () {
    final book = RuleBook(maxRules: 101);
    for (var i = 0; i < 101; i++) {
      book.add(_manual(path: '/item$i'));
    }
    final all = book.previewMockExport(name: '超限');
    expect(all.readyCount, 101);
    expect(all.tooManyRules, isTrue);
    expect(all.canExport, isFalse);
    expect(() => book.exportMocks(all), planError('too_many_rules'));
    final ids = book.rules.take(100).map((e) => e.id).toSet();
    final part = book.previewMockExport(name: '分组', ids: ids);
    expect(exchange.decode(book.exportMocks(part)).rules, hasLength(100));
  });

  test('大文件预编码不交付字节，仍复核剪贴板容量、策略和一次性规则首次命中', () async {
    final book = RuleBook()..add(_manual(body: '商' * 200000, times: 1));
    var allow = true;
    final codec = MockExchange(privacy: PrivacyConfig(allowPath: (_) => allow));
    final plan = book.previewMockExport(name: '大文件', exchange: codec);
    await plan.prepareLargeFile();
    expect(
      () => book.exportMocks(plan, clipboard: true),
      planError('clipboard_too_large'),
    );
    allow = false;
    expect(() => book.exportMocks(plan), planError('stale_plan'));
    plan.cancel();
    allow = true;
    final current = book.previewMockExport(name: '大文件', exchange: codec);
    await current.prepareLargeFile();
    book.select('API', 'GET', productsUri);
    expect(() => book.exportMocks(current), planError('stale_plan'));
    final next = book.previewMockExport(name: '大文件', exchange: codec);
    await next.prepareLargeFile();
    final prepared = book.exportMocks(next);
    expect(exchange.decode(prepared).rules.single.enabled, isFalse);
    final direct = book.exportMocks(book.previewMockExport(name: '大文件'));
    expect(prepared, direct);
  });

  test('大文件准备期间取消或重新预览时，迟到的结果不可交付', () async {
    final book = RuleBook()..add(_manual(body: 'a' * (512 * 1024)));
    final plan = book.previewMockExport(name: '旧预览');
    final preparing = plan.prepareLargeFile();
    expect(() => book.exportMocks(plan), planError('stale_plan'));
    plan.cancel();
    final latest = book.previewMockExport(name: '新预览');
    await expectLater(preparing, planError('stale_plan'));
    expect(latest.isCurrent, isTrue);
    expect(() => book.exportMocks(plan), planError('stale_plan'));
  });

  test('零项不生成文件，剪贴板只限 256 KiB，超过一字节仍可保存为文件', () {
    final book = RuleBook();
    final empty = book.previewMockExport(name: '空');
    expect(() => book.exportMocks(empty), planError('export_blocked'));
    final local = book.add(_manual(body: '价'));
    final base = book.exportMocks(book.previewMockExport(name: '商品')).length;
    final padding = MockExchange.maxClipboardBytes - base;
    book.replace(local.id, _manual(body: '价${'a' * padding}'));
    final exact = book.previewMockExport(name: '商品');
    expect(book.exportMocks(exact, clipboard: true), hasLength(256 * 1024));
    book.replace(local.id, _manual(body: '价${'a' * (padding + 1)}'));
    final extra = book.previewMockExport(name: '商品');
    expect(
      () => book.exportMocks(extra, clipboard: true),
      planError('clipboard_too_large'),
    );
    expect(book.exportMocks(extra), hasLength(256 * 1024 + 1));
  });
}
