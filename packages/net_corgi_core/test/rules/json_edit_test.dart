import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 用可变对象构造测试正文，以便检测原对象被意外写入的情况。
Map<String, Object?> _products() => {
  'data': {
    'items': [
      {'name': '杯子', 'price': 39},
      {'name': '茶壶', 'price': 60},
    ],
  },
  'revision': 7,
};

/// 验证字段路径、数据隔离和事务失败时保留原响应。
void main() {
  test('C03 第二处越界或抛错时保留整个宿主对象和原始字段', () {
    final engine = NetCorgiEngine();
    addTearDown(engine.dispose);
    final request = NetRequest(
      client: 'API',
      method: 'GET',
      uri: Uri.https('api.example.test', '/products'),
    );
    final body = _products();
    final original = NetResponse(body: body, statusCode: 200);
    for (final rule in [
      Rule.rewrite(
        fields: {'data.items[0].price': 19, 'data.items[2].name': '越界'},
        times: 1,
      ),
      Rule.rewrite(
        onResponse: (copy) {
          (copy as Map<String, Object?>).clear();
          throw StateError('模拟回调失败');
        },
        times: 1,
      ),
    ]) {
      final registered = engine.book.add(rule);
      final attempt = engine.start(request);
      expect(attempt.local, isFalse);
      expect(attempt.finish(response: original), same(original));
      expect(original.body, same(body));
      expect(body, _products());
      final result = engine.store.records.first.result!;
      expect(result.id, registered.id);
      expect(result.success, isFalse);
      expect(result.reason, 'rewriteFailed');
      expect(engine.book.rules.last.remaining, 0);
    }
  });

  test('点路径支持对象、根数组和连续下标，未编辑字段来自本次响应', () {
    final rule = Rule.rewrite(
      fields: {'data.items[0].price': 19.50, 'data.items[1].name': '瓷壶'},
    );
    final expected = {
      'data': {
        'items': [
          {'name': '杯子', 'price': 19.50},
          {'name': '瓷壶', 'price': 60},
        ],
      },
      'revision': 8,
    };
    final latest = _products()..['revision'] = 8;
    expect(rule.rewriteBody(latest), expected);
    expect(latest, _products()..['revision'] = 8);
    final nested = Rule.rewrite(fields: {'[0][0].a': false});
    expect(
      nested.rewriteBody([
        [
          {'a': true},
        ],
      ]),
      [
        [
          {'a': false},
        ],
      ],
    );
  });

  test('含点及数字键与下标分离，删除和设为 null 含义不同', () {
    final original = {
      'a.b': {'1': 42, 'x': '保留', 'y': null},
      'a': {'b': '不改'},
    };
    final rule = Rule.rewrite(
      edits: [
        JsonEdit.replace(['a.b', '1'], null),
        JsonEdit.remove(['a.b', 'x']),
        JsonEdit.replace(['a.b', 'y'], false),
        JsonEdit.add(['a.b', 'z'], [2]),
      ],
    );
    expect(rule.rewriteBody(original), {
      'a.b': {
        '1': null,
        'y': false,
        'z': [2],
      },
      'a': {'b': '不改'},
    });
    expect(original['a.b']?['1'], 42);
    expect(original['a.b']?['x'], '保留');
  });

  test('数组操作逐项按当前顺序生效，允许追加到末尾', () {
    final edits = [
      JsonEdit.remove([0]),
      JsonEdit.replace([0], 'B'),
      JsonEdit.add([1], 'C'),
      JsonEdit.add([0], 'A'),
    ];
    final rule = Rule.rewrite(edits: edits);
    edits.clear();
    expect(rule.rewriteBody(['a', 'b']), ['A', 'B', 'C']);
  });

  test('缺失、已存在、类型错误或越界均拒绝整组修改', () {
    final input = {
      'a': [true],
      'b': '字符串',
      'n': null,
    };
    for (final edit in [
      JsonEdit.remove(['missing']),
      JsonEdit.add(['n'], '重复'),
      JsonEdit.replace(['b'], 1),
      JsonEdit.replace(['a', 1], false),
      JsonEdit.replace(['a', '0'], false),
      JsonEdit.remove(['a', 0, 'x']),
      JsonEdit.add(['a', 2], true),
      JsonEdit.add(['missing', 'nested'], true),
    ]) {
      expect(
        () => JsonEdit.apply(input, [
          JsonEdit.replace(['b'], '修改'),
          edit,
        ]),
        throwsStateError,
      );
      expect(input['b'], '字符串');
    }
  });

  test('空路径显式替换整个正文，区分空正文、空字符串及字符串形式的 JSON', () {
    for (final value in [
      null,
      '',
      '{"x":true}',
      {'x': true},
    ]) {
      final rule = Rule.rewrite(edits: [JsonEdit.replace([], value)]);
      expect(rule.rewriteBody({'a': 1}), value);
    }
  });

  test('冻结路径与值，宿主修改交付结果不影响后续改写', () {
    final path = <Object>['a'];
    final values = [1, 2];
    final edit = JsonEdit.add(path, values);
    path.clear();
    values.clear();
    final rule = Rule.rewrite(edits: [edit]);
    final first = rule.rewriteBody({}) as Map<String, Object?>;
    (first['a'] as List<Object?>).clear();
    expect(rule.rewriteBody({}), {
      'a': [1, 2],
    });
    expect(() => edit.path.clear(), throwsUnsupportedError);
    expect(() => (edit.value as List<Object?>).clear(), throwsUnsupportedError);
    expect(() => rule.edits.clear(), throwsUnsupportedError);
  });

  test('回调的输入与输出均同外部引用隔离，拒绝非 JSON 返回值', () {
    final body = _products();
    final returned = <Object?>['新内容'];
    final rule = Rule.rewrite(
      onResponse: (draft) {
        (draft as Map<String, Object?>).clear();
        return returned;
      },
    );
    final next = rule.rewriteBody(body);
    returned.clear();
    expect(next, ['新内容']);
    expect(body, _products());
    final invalid = Rule.rewrite(onResponse: (_) => Object());
    expect(() => invalid.rewriteBody(body), throwsArgumentError);
  });

  test('拒绝非法快捷路径和不确定的分隔符位置', () {
    for (final path in [
      '',
      'a..b',
      '.a',
      'a.',
      'a[].b',
      'a.[1]',
      'a[1]b',
      'a[-1]',
      'a[0x1]',
      'a[1',
      'a]b',
      '[999999999999999999999999999]',
    ]) {
      expect(
        () => Rule.rewrite(fields: {path: 1}),
        throwsArgumentError,
        reason: path,
      );
    }
    expect(() => JsonEdit.add([], 0), throwsArgumentError);
    expect(() => JsonEdit.remove([]), throwsArgumentError);
    expect(() => JsonEdit.remove([-1]), throwsArgumentError);
    expect(() => JsonEdit.remove([false]), throwsArgumentError);
  });
}
