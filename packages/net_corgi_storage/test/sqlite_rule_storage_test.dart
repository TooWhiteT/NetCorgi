import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 用真实临时 SQLite 文件验证提交、冷启动和撤回清理。
void main() {
  sqfliteFfiInit();
  late Directory directory;

  /// 每次重建数据库连接，模拟全新的应用会话。
  SqliteRuleStorage open([String name = 'test']) => SqliteRuleStorage(
    factory: databaseFactoryFfi,
    directory: directory.path,
    namespace: name,
  );

  setUp(
    () async => directory = await Directory.systemTemp.createTemp('net_corgi_'),
  );
  tearDown(() async => directory.delete(recursive: true));

  test('分片跨越两兆字节，计数和总开关随重启恢复，命名空间互相隔离', () async {
    final storage = open();
    expect(await storage.read(), isNull);
    final large = '测' * 800000;
    final book = RuleBook()..add(Rule.mock(body: {'data': large}, times: 1));
    await storage.write(book.archive());
    book.select('API', 'GET', Uri.parse('/'));
    await storage.write(book.archive());
    await storage.close();
    final other = open('other');
    expect(await other.read(), isNull);
    final next = open();
    final restored = RuleBook()..restore((await next.read())!);
    expect(restored.rules.single.remaining, 0);
    expect(restored.rules.single.body, {'data': large});
    restored.enabled = false;
    await next.write(restored.archive());
    expect((await next.read())!.enabled, isFalse);
    await other.clear();
    await other.close();
    expect((await next.read())!.rules.single.hits, 1);
    restored.clear();
    await next.write(restored.archive());
    expect((await next.read())!.rules, isEmpty);
    await next.clear();
    expect(
      await File(path.join(directory.path, 'net_corgi_test.db')).exists(),
      isFalse,
    );
    await next.close();
    await expectLater(next.read(), throwsStateError);
  });

  test('中途写入失败回滚整份事务，损坏的存档不会部分恢复', () async {
    final storage = open();
    final book = RuleBook()..add(Rule.mock(name: '第一条'));
    await storage.write(book.archive());
    final db = await databaseFactoryFfi.openDatabase(
      path.join(directory.path, 'net_corgi_test.db'),
    );
    await db.execute(
      "CREATE TRIGGER fail BEFORE INSERT ON state BEGIN SELECT RAISE(ABORT, 'fail'); END",
    );
    book.add(Rule.mock(name: '第二条'));
    await expectLater(
      storage.write(book.archive()),
      throwsA(isA<DatabaseException>()),
    );
    expect((await storage.read())!.rules.single.name, '第一条');
    await db.execute('DROP TRIGGER fail');
    await storage.write(book.archive());
    expect((await storage.read())!.rules, hasLength(2));
    await db.delete('definitions');
    await expectLater(storage.read(), throwsFormatException);
    await db.close();
    await storage.clear();
    expect(await storage.read(), isNull);
    await storage.close();
  });

  test('不允许使用目录或文件名跳出规则库', () {
    expect(() => open('../app'), throwsArgumentError);
    expect(() => open(''), throwsArgumentError);
  });
}
