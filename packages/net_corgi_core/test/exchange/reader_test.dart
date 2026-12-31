import 'dart:convert';
import 'dart:typed_data';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// 验证原始字节、分块、JSON 词法和整份文件的容量边界。
void main() {
  const bodyPath = '/rules/0/action/body';

  test('长文本中的转义、控制字符和多字节字符均按实际编码检查', () {
    for (final n in [254, 255, 256, 1023, 1024, 4096]) {
      final prefix = 'x' * n;
      for (final suffix in ['', '价😀', '\u007f', '"', '\\', '\n']) {
        final value = '$prefix$suffix';
        final literal = jsonEncode(value);
        final input = exchange.decode(withBody(literal));
        expect(input.rules.single.definition.body, value);
        final book = RuleBook();
        final base = book
            .previewMockImport(exchange.decode(withBody('""')))
            .bytes;
        expect(
          book.previewMockImport(input).bytes - base,
          utf8.encode(literal).length - 2,
        );
      }
      rejected(withBody('"$prefix\u0001"'), 'invalid_json');
      rejected(withBody('"$prefix\\q"'), 'invalid_json');
      rejected(withBody('"$prefix'), 'invalid_json');
    }
  });

  test('按 UTF-8 字节接受恰好 4 MiB 的中英文文件，多一字节就停止', () {
    final size = MockExchange.maxBytes - withBody('"价"').length;
    final bytes = withBody('"价${'a' * size}"');
    expect(bytes.length, 4 * 1024 * 1024);
    final document = exchange.decode(bytes);
    expect((document.rules.single.definition.body as String).length, size + 1);
    rejected(Uint8List(bytes.length + 1), 'file_too_large');

    // 写入缺省的端口和开关会突破上限，不能交付部分输出。
    expect(
      () => exchange.encode(document),
      throwsA(
        isA<MockExchangeException>().having(
          (e) => e.issues.single.code,
          '编码超限',
          'file_too_large',
        ),
      ),
    );
  });

  test('流可在多字节字符中间切分，超限会释放订阅并停止读取', () async {
    final bytes = fixture('minimal.netcorgi');
    final split = bytes.indexWhere((byte) => byte > 127) + 1;
    final chunks = Stream.fromIterable([
      bytes.sublist(0, split),
      bytes.sublist(split),
    ]);
    expect((await exchange.decodeStream(chunks)).name, '最小样本');

    var released = false;
    var continued = false;

    /// 模拟在超限后仍有数据的文件流。
    Stream<List<int>> oversized() async* {
      try {
        yield Uint8List(MockExchange.maxBytes);
        yield [32];
        continued = true;
        yield [32];
      } finally {
        released = true;
      }
    }

    await expectLater(
      exchange.decodeStream(oversized()),
      throwsA(
        isA<MockExchangeException>().having(
          (e) => e.issues.single.code,
          '流超限',
          'file_too_large',
        ),
      ),
    );
    expect(released, isTrue);
    expect(continued, isFalse);
  });

  test('普通列表中的越界整数不能被截断成合法字节', () async {
    final bytes = fixture('minimal.netcorgi').toList();
    bytes[0] += 256;
    rejected(bytes, 'invalid_utf8');
    await expectLater(
      exchange.decodeStream(Stream.value(bytes)),
      throwsA(
        isA<MockExchangeException>().having(
          (e) => e.issues.single.code,
          '分块检查',
          'invalid_utf8',
        ),
      ),
    );
  });

  test('根深度为 0，正文所在深度为 4，深度 64 通过而 65 被拒绝', () {
    final bytes = withBody('${'[' * 60}null${']' * 60}');
    expect(exchange.decode(bytes).rules, hasLength(1));
    rejected(
      withBody('${'[' * 61}null${']' * 61}'),
      'too_deep',
      path: bodyPath,
    );
  });

  test('包括容器在内正好 100000 个值通过，多一项即拒绝，不计算键名', () {
    // 最小文件含根、规则、动作、空正文数组等 17 个值。
    final values = '0,' * (100000 - 17 - 1);
    final document = exchange.decode(withBody('[${values}0]'));
    expect(document.rules.single.definition.body, hasLength(99983));
    rejected(withBody('[${values}0,0]'), 'too_many_values', path: bodyPath);
    expect(
      () => exchange.encode(document),
      throwsA(
        isA<MockExchangeException>().having(
          (e) => e.issues.single.code,
          '补齐缺省字段后回验',
          'too_many_values',
        ),
      ),
    );
  });

  test('拒绝损坏的 UTF-8、孤立代理项和转义后重复的字段名', () {
    rejected([0xc3, 0x28], 'invalid_utf8');
    for (final raw in [r'"\ud800"', r'"\udc00"', r'{"\udfff":1}']) {
      rejected(withBody(raw), 'invalid_unicode', path: bodyPath);
    }
    final valid = exchange.decode(withBody(r'"\ud83d\udc36"'));
    expect(valid.rules.single.definition.body, '🐶');
    for (final raw in [
      '{"name":1,"name":2}',
      r'{"name":1,"n\u0061me":2}',
      r'[{"🐶":1,"\ud83d\udc36":2}]',
    ]) {
      final error = rejected(withBody(raw), 'duplicate_field', path: bodyPath);
      expect(error.issues.single.offset, isNonNegative);
    }
    rejected(
      fixture('invalid/duplicate-field'),
      'duplicate_field',
      path: '/rules/0/action/statusCode',
    );
    rejected(
      utf8.encode(r'{"rules":[],"ru\u006ces":[]}'),
      'duplicate_field',
      path: '/rules',
    );
  });

  test('非法 JSON 不被宽松解析，错误不包含原文', () {
    for (final raw in [
      '[1,]',
      '{"x":1,}',
      '{"x"1}',
      '{x:1}',
      '[1 2]',
      'false true',
      'NaN',
      'Infinity',
      '-Infinity',
      '01',
      '+1',
      '1.',
      '.1',
      '1e-',
      '--2',
      r'"\q"',
      r'"\u12"',
      '"a\nb"',
      '/*private*/null',
      '\u00a0true',
    ]) {
      final error = rejected(withBody(raw), 'invalid_json');
      expect(error.toString(), isNot(contains('private')));
    }
    for (final raw in [
      '',
      'true false',
      '"unfinished',
      '"\\',
      'null,',
      '[',
      '{',
    ]) {
      rejected(utf8.encode(raw), 'invalid_json');
    }
    expect(
      exchange.decode(withBody(' \t\r\nfalse ')).rules.single.definition.body,
      false,
    );
  });

  test('整数先核对有符号 64 位，指数与小数必须为有限双精度', () {
    final document = exchange.decode(
      withBody('[-9223372036854775808,9223372036854775807,1.0,1e0,-0.0]'),
    );
    final values = document.rules.single.definition.body as List;
    expect(values.take(2), everyElement(isA<int>()));
    expect(values.take(2), [-9223372036854775808, 9223372036854775807]);
    expect(values.skip(2), everyElement(isA<double>()));
    expect((values.last as double).isNegative, isTrue);
    for (final raw in [
      '-9223372036854775809',
      '9223372036854775808',
      '9' * 100,
    ]) {
      rejected(withBody(raw), 'integer_overflow', path: bodyPath);
    }
    for (final raw in ['1e999', '-9.9e999']) {
      rejected(withBody(raw), 'non_finite', path: bodyPath);
    }
  });
}
