import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 加载核心包的共享商品样本，保留原始文件的外部键和场景。
MockDocument _products() => const MockExchange().decode(
  File('../net_corgi_core/test/fixtures/exchange/products.netcorgi.json')
      .readAsBytesSync(),
);

/// 查询实际落库的元数据，不改变存储对象缓存的定义标记。
Future<Map<String, dynamic>> _metadata(Database db) async {
  final rows = await db.query('state');
  return jsonDecode(rows.single['metadata'] as String) as Map<String, dynamic>;
}

/// 独立检查数据库内分片顺序与版本字段。
Future<List<dynamic>> _definitions(Database db) async {
  final buffer = BytesBuilder(copy: false);
  for (final row in await db.query('definitions', orderBy: 'part')) {
    buffer.add(row['data'] as Uint8List);
  }
  return jsonDecode(utf8.decode(buffer.takeBytes())) as List;
}

/// 使用独立的 SQLite 临时目录检查按需升级、事务回滚和真实编码容量。
void main() {
  sqfliteFfiInit();
  late Directory directory;
  late SqliteRuleStorage storage;
  late String filename;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('net_corgi_upgrade_');
    filename = path.join(directory.path, 'net_corgi_test.db');
    storage = SqliteRuleStorage(
      factory: databaseFactoryFfi,
      directory: directory.path,
      namespace: 'test',
    );
  });
  tearDown(() async {
    await storage.close();
    await directory.delete(recursive: true);
  });

  test('S03 第二分片失败保留完整格式 1，重试才升级，前后计次均不重写分片', () async {
    final book = RuleBook();
    book.add(Rule.mock(path: '/old', body: '旧' * 100000, times: 3));
    await storage.write(book.archive());
    final db = await databaseFactoryFfi.openDatabase(filename);
    addTearDown(db.close);
    expect(await db.getVersion(), 1);
    final oldDefinition = await _definitions(db);
    expect((oldDefinition.single as Map).containsKey('externalKey'), isFalse);
    await db.execute('CREATE TABLE writes (part INTEGER)');
    await db.execute(
      'CREATE TRIGGER count_parts AFTER INSERT ON definitions '
      'BEGIN INSERT INTO writes VALUES (NEW.part); END',
    );
    book.select('API', 'GET', Uri.https('api.example.test', '/old'));
    book.enabled = false;
    await storage.write(book.archive());
    expect(await db.query('writes'), isEmpty);
    final old = await _metadata(db);
    expect(old['format'], 1);
    expect(old['hits'], [1]);
    expect(old['enabled'], isFalse);

    book.enabled = true;
    book.applyMockImport(book.previewMockImport(_products()));
    final update = book.archive();
    expect(update.format, 2);
    await db.execute(
      'CREATE TRIGGER stop_upgrade BEFORE INSERT ON definitions '
      "WHEN NEW.part = 1 BEGIN SELECT RAISE(ABORT, 'synthetic'); END",
    );
    await expectLater(storage.write(update), throwsA(isA<DatabaseException>()));
    expect(await _metadata(db), old);
    expect(await _definitions(db), oldDefinition);
    expect(await db.query('writes'), isEmpty);
    final reader = SqliteRuleStorage(
      factory: databaseFactoryFfi,
      directory: directory.path,
      namespace: 'test',
    );
    try {
      final restored = (await reader.read())!;
      expect(restored.format, 1);
      expect(restored.rules.single.remaining, 2);
      expect(restored.enabled, isFalse);
    } finally {
      await reader.close();
    }

    await db.execute('DROP TRIGGER stop_upgrade');
    await storage.write(update);
    final parts = (await db.query('writes')).length;
    expect(parts, greaterThan(1));
    expect((await _metadata(db))['format'], 2);
    final definitions = await _definitions(db);
    expect(definitions, hasLength(4));
    expect(definitions.first['externalKey'], isNull);
    expect((definitions.first as Map).containsKey('scenario'), isTrue);
    expect(definitions[1]['externalKey'], 'demo.products.list.success');
    expect(definitions[1]['scenario'], 'success');
    expect(await db.getVersion(), 1);
    book.select('API', 'GET', Uri.https('api.example.test', '/products'));
    await storage.write(book.archive());
    expect(await db.query('writes'), hasLength(parts));
    expect((await _metadata(db))['hits'], [1, 1, 0, 0]);
    expect(
      (await storage.read())!.rules[1].externalKey,
      'demo.products.list.success',
    );
    book.clear();
    await storage.write(book.archive());
    expect((await _metadata(db))['format'], 2);
    expect(await _definitions(db), isEmpty);
  });

  test('同一个定义标记强制升级时仍需重写定义，失败不推进格式标记', () async {
    final old = (RuleBook()..add(Rule.mock())).archive();
    await storage.write(old);
    final upgraded = old.asFormat2();
    expect(upgraded.revision, same(old.revision));
    final db = await databaseFactoryFfi.openDatabase(filename);
    addTearDown(db.close);
    await db.execute(
      "CREATE TRIGGER fail BEFORE INSERT ON state BEGIN SELECT RAISE(ABORT, 'fail'); END",
    );
    await expectLater(
      storage.write(upgraded),
      throwsA(isA<DatabaseException>()),
    );
    expect((await _metadata(db))['format'], 1);
    expect(
      ((await _definitions(db)).single as Map).containsKey('externalKey'),
      isFalse,
    );
    await db.execute('DROP TRIGGER fail');
    await storage.write(upgraded);
    expect((await _metadata(db))['format'], 2);
    expect(
      ((await _definitions(db)).single as Map).containsKey('externalKey'),
      isTrue,
    );
    expect((await storage.read())!.format, 2);
  });

  test('预检用过滤后的整表，1000 项通过，1001 项阻止提交且不打开库', () async {
    final book = RuleBook(maxRules: 1010);
    for (var i = 0; i < 997; i++) {
      book.add(Rule.mock(enabled: false));
    }
    book.add(Rule.mock(body: {'token': 'synthetic'}));
    final pass = book.previewMockImport(
      _products(),
      preflight: storage.canStore,
    );
    expect(pass.ruleCount, 1001);
    expect(pass.storageAccepted, isTrue);
    book.add(Rule.mock(enabled: false));
    final fail = book.previewMockImport(
      _products(),
      preflight: storage.canStore,
    );
    expect(fail.tooManyRules, isFalse);
    expect(fail.storageAccepted, isFalse);
    expect(() => book.applyMockImport(fail), throwsA(isA<MockPlanException>()));
    expect(book.rules, hasLength(999));
    final reduced = fail.revise({
      'demo.products.list.timeout': const MockImportChoice(selected: false),
    });
    expect(reduced.storageAccepted, isTrue);
    book.applyMockImport(reduced);
    expect(book.archive().rules, hasLength(1000));
    expect(File(filename).existsSync(), isFalse);
    await storage.write(book.archive());
    expect((await storage.read())!.rules, hasLength(1000));
    book.add(Rule.mock());
    await expectLater(storage.write(book.archive()), throwsStateError);
    expect((await storage.read())!.rules, hasLength(1000));
  });

  test('定义分片正好 8 MiB 可读写，多一字节预检与真实写入均拒绝', () async {
    const limit = 8 * 1024 * 1024;
    final book = RuleBook(maxBytes: limit * 2);
    final first = book.add(Rule.mock(body: '价'));
    final base = utf8.encode(jsonEncode(book.archive().definitions)).length;
    final text = '价${'a' * (limit - base)}';
    book.replace(first.id, Rule.mock(body: text));
    final exact = book.archive();
    expect(storage.canStore(exact), isTrue);
    await storage.write(exact);
    final db = await databaseFactoryFfi.openDatabase(filename);
    addTearDown(db.close);
    final rows = await db.rawQuery('SELECT length(data) AS n FROM definitions');
    expect(rows, hasLength(32));
    expect(rows.map((row) => row['n']), everyElement(256 * 1024));
    book.replace(first.id, Rule.mock(body: '${text}b'));
    expect(storage.canStore(book.archive()), isFalse);
    await expectLater(storage.write(book.archive()), throwsStateError);
    expect((await storage.read())!.rules.single.body, text);
  });

  test('元数据按 UTF-8 字节限制在 256 KiB，边界加一拒绝整库', () async {
    final book = RuleBook()..add(Rule.mock());
    await storage.write(book.archive());
    final db = await databaseFactoryFfi.openDatabase(filename);
    addTearDown(db.close);
    // 合法 1000 条的计数本身达不到上限，追加 JSON 空白构造合法的边界输入。
    final exact = jsonEncode(book.archive().metadata).padRight(256 * 1024);
    await db.update('state', {'metadata': exact});
    expect((await storage.read())!.rules.single.id, 'rule-1');
    await db.update('state', {'metadata': '$exact '});
    await expectLater(storage.read(), throwsFormatException);
  });
}
