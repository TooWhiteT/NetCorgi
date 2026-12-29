import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi/net_corgi.dart';
import 'package:net_corgi/src/editor/response_draft.dart';

/// 使用离线快照构建草稿，模拟宿主的记录和脱敏策略。
ResponseDraft _draft(
  PayloadSnapshot snapshot, {
  NetCorgiConfig config = const NetCorgiConfig(),
  bool pathHidden = false,
}) {
  final controller = NetCorgiController(config: config);
  addTearDown(controller.dispose);
  final record = RequestRecord(
    id: 3,
    client: 'API',
    method: 'GET',
    uri: Uri.parse('https://api.example.test/products?view=list'),
    startedAt: DateTime.utc(2026),
    request: const PayloadSnapshot(),
    state: RequestState.completed,
    delivered: snapshot,
    pathHidden: pathHidden,
  );
  final draft = ResponseDraft(controller, record, snapshot);
  addTearDown(draft.dispose);
  return draft;
}

/// 验证编辑草稿、局部改写与隐私限制均基于展示副本。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const original = PayloadSnapshot(
    body: {
      'a.b': [1, 2, 3],
      'a': {'b': '保留'},
      'revision': 1,
    },
  );

  test('U02 JSON 与树共享草稿，含点键、数组插入删除及空值正确应用', () {
    final draft = _draft(original);
    draft.apply(JsonEdit.replace(['a.b', 0], null));
    draft.apply(JsonEdit.remove(['a.b', 2]));
    draft.apply(JsonEdit.add(['a.b', 0], 0));
    draft.apply(JsonEdit.add(['a', 'more'], false));
    expect(jsonDecode(draft.text), draft.value);
    final rule = draft.save(rewrite: true, once: false);
    expect(rule.remaining, isNull);
    expect(rule.kind, RuleKind.rewrite);
    expect(
      rule.rewriteBody({
        'a.b': [1, 2, 3],
        'a': {'b': '服务器更新'},
        'revision': 8,
      }),
      {
        'a.b': [0, null, 2],
        'a': {'b': '服务器更新', 'more': false},
        'revision': 8,
      },
    );
    expect(original.body, {
      'a.b': [1, 2, 3],
      'a': {'b': '保留'},
      'revision': 1,
    });
  });

  test('U02 树形删除保留重复元素的确切位置，下次响应各元素值可变化', () {
    final draft = _draft(
      const PayloadSnapshot(
        body: {
          'items': [1, 1, 1],
        },
      ),
    );
    draft.apply(JsonEdit.remove(['items', 1]));
    draft.apply(JsonEdit.add(['items', 2], 10));
    final changed = draft.save(rewrite: true, once: false);
    expect(
      changed.rewriteBody({
        'items': [3, 4, 5],
      }),
      {
        'items': [3, 5, 10],
      },
    );
  });

  test('P01 新增字段的键名也禁止回填脱敏标记', () {
    final draft = _draft(const PayloadSnapshot(body: {'visible': true}));
    draft.apply(JsonEdit.add([privacyPlaceholder], false));
    expect(
      () => draft.save(rewrite: true, once: true),
      throwsA(DraftIssue.placeholder),
    );
    expect(draft.controller.rules, isEmpty);
  });

  test('U02 一处插入不冻结数组中其他字段，键删除与设置空值可区分', () {
    final draft = _draft(
      const PayloadSnapshot(
        body: {
          'items': [
            {'id': 1},
            {'id': 2},
          ],
          'delete': 0,
          'keep': 1,
        },
      ),
    );
    draft.input('{"items":[{"id":1},{"id":0},{"id":2}],"keep":null}');
    final rule = draft.save(rewrite: true, once: false);
    expect(rule.edits, hasLength(3));
    expect(
      rule.rewriteBody({
        'items': [
          {'id': 8},
          {'id': 9},
        ],
        'delete': 2,
        'keep': 3,
      }),
      {
        'items': [
          {'id': 8},
          {'id': 0},
          {'id': 9},
        ],
        'keep': null,
      },
    );
  });

  test('U02 错误输入保留原稿和偏移，格式化不能保存错误输入', () {
    final draft = _draft(original);
    draft.input('{"x": }');
    expect(draft.issue, DraftIssue.invalid);
    expect(draft.offset, 6);
    draft.format();
    expect(draft.text, '{"x": }');
    expect(
      () => draft.save(rewrite: false, once: true),
      throwsA(DraftIssue.invalid),
    );
    expect(draft.controller.rules, isEmpty);
    draft.input('{"x":1}');
    draft.format();
    expect(draft.text, contains('\n'));
    expect(draft.offset, isNull);
    expect(draft.issue, isNull);
  });

  test('U02 局部操作失败与空差异都不能污染草稿或生成无效规则', () {
    final draft = _draft(original);
    final previous = draft.text;
    expect(
      () => draft.apply(JsonEdit.remove(['不存在'])),
      throwsA(DraftIssue.incompatible),
    );
    expect(draft.text, previous);
    expect(
      () => draft.save(rewrite: true, once: true),
      throwsA(DraftIssue.unchanged),
    );
    draft.input('"新正文"');
    expect(
      () => draft.save(rewrite: true, once: true),
      throwsA(DraftIssue.wholeRequired),
    );
    final rule = draft.save(rewrite: true, once: true, whole: true);
    expect(rule.rewriteBody(original.body), '新正文');
  });

  test('P01 未修改的敏感字段不出现在改写规则中，完整模拟不得回填占位符', () {
    final draft = _draft(
      const PayloadSnapshot(
        bodyRedacted: true,
        body: {
          'price': 39,
          'tokens': [privacyPlaceholder],
        },
      ),
    );
    draft.apply(JsonEdit.replace(['price'], 19));
    expect(
      () => draft.save(rewrite: false, once: true),
      throwsA(DraftIssue.placeholder),
    );
    expect(
      () => draft.save(rewrite: true, once: true, whole: true),
      throwsA(DraftIssue.placeholder),
    );
    final rule = draft.save(rewrite: true, once: false);
    expect(rule.edits.single.path, ['price']);
    expect(
      rule.rewriteBody({
        'price': 40,
        'tokens': ['保留原值'],
      }),
      {
        'price': 19,
        'tokens': ['保留原值'],
      },
    );
    draft.input(r'{"tokens":["\u005bREDACTED]"]}');
    expect(
      () => draft.save(rewrite: false, once: true),
      throwsA(DraftIssue.placeholder),
    );
  });

  test('P01 隐藏与截断快照必须补入完整合成数据，隐藏路径禁止保存', () {
    for (final snapshot in const [
      PayloadSnapshot(body: '截断片段', truncated: true),
      PayloadSnapshot(hidden: true),
    ]) {
      final draft = _draft(snapshot);
      expect(draft.text, isEmpty);
      expect(
        () => draft.save(rewrite: false, once: true),
        throwsA(DraftIssue.missing),
      );
      draft.input('{"items":[]}');
      final rule = draft.save(rewrite: false, once: true);
      expect(rule.body, {'items': []});
    }
    final masked = _draft(original, pathHidden: true);
    expect(
      () => masked.save(rewrite: false, once: true),
      throwsA(DraftIssue.hiddenPath),
    );
  });

  test('保存默认匹配条件、状态码、文本类型、延迟和次数，不记录或重发请求', () {
    final draft = _draft(original);
    draft.input('"测试"');
    final rule = draft.save(
      rewrite: false,
      once: true,
      statusCode: 503,
      contentType: 'text/plain',
      delayMs: 250,
    );
    expect(rule.client, 'API');
    expect(rule.scheme, 'https');
    expect(rule.host, 'api.example.test');
    expect(rule.port, 443);
    expect(rule.method, 'GET');
    expect(rule.path, '/products');
    expect(rule.query, isNull);
    expect(rule.body, '测试');
    expect(rule.statusCode, 503);
    expect(rule.contentType, 'text/plain');
    expect(rule.delay, const Duration(milliseconds: 250));
    expect(rule.remaining, 1);
    expect(rule.hits, 0);
    expect(draft.controller.records, isEmpty);
  });

  test('极深、超长或非有限值不得保存，严格模式下禁止改写', () {
    final draft = _draft(
      original,
      config: const NetCorgiConfig(strictMock: true),
    );
    expect(
      () => draft.save(rewrite: true, once: true),
      throwsA(DraftIssue.disabled),
    );
    draft.input('[' * 68 + ']' * 68);
    expect(draft.issue, DraftIssue.limit);
    draft.input('x' * (ResponseDraft.maxChars + 1));
    expect(draft.issue, DraftIssue.limit);
    draft.input('1e9999');
    expect(draft.issue, DraftIssue.invalid);
    final small = _draft(
      original,
      config: const NetCorgiConfig(mock: MockConfig(maxBytes: 3)),
    );
    expect(
      () => small.save(rewrite: false, once: true),
      throwsA(DraftIssue.limit),
    );
    expect(small.controller.rules, isEmpty);
  });

  testWidgets('P02 停用再启用立即废弃旧草稿，迟到的保存操作无效', (tester) async {
    final draft = _draft(original);
    draft.input('{"pending":true}');
    draft.controller.setEnabled(false);
    draft.controller.setEnabled(true);
    await tester.pump();
    expect(draft.text, isEmpty);
    expect(draft.value, isNull);
    expect(
      () => draft.save(rewrite: false, once: true),
      throwsA(DraftIssue.disabled),
    );
    expect(draft.controller.rules, isEmpty);
  });
}
