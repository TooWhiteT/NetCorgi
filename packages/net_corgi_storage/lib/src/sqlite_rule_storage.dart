import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

/// 独占一个应用私有数据库的调试规则存储。不同客户端组须使用不同的 [namespace]。
final class SqliteRuleStorage implements RuleStorage {
  /// 延迟到第一次读写才访问平台。[_factory] 和 [_directory] 供测试指定独立的 SQLite 环境。
  SqliteRuleStorage({
    this.namespace = 'default',
    this._factory,
    this._directory,
  }) {
    if (!RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(namespace)) {
      throw ArgumentError('存储名称须为 1 至 64 个小写字母、数字、下划线或连字符');
    }
  }

  /// 数据库名称后缀，推荐使用固定环境名，禁止写入身份或凭据。
  final String namespace;

  /// 可选的 SQLite 实现。
  final DatabaseFactory? _factory;

  /// 自定义存储目录，省略时使用平台数据库目录。
  final String? _directory;

  /// 仅在 Debug 中解析平台插件。
  DatabaseFactory get _driver => _factory ?? databaseFactory;

  /// 限制存档长度，给默认 4 MiB 规则预算以外的字段名、操作和元数据留出空间。
  static const _maxBytes = 8 * 1024 * 1024;

  /// 限制每行大小，避免 Android 游标窗口装不下大段 JSON。
  static const _chunk = 256 * 1024;

  /// 持有单个打开任务，避免重复打开导致连接泄漏。
  Future<Database>? _opening;

  /// 最近提交的定义标识，不持有正文。
  Object? _revision;

  /// 关闭后不允许写入旧会话。
  bool _closed = false;

  /// 只对当前命名空间进行打开和删除。
  Future<String> _file() async => path.join(
    _directory ?? await _driver.getDatabasesPath(),
    'net_corgi_$namespace.db',
  );

  /// 首次创建两张表。第 1 版只支持整库新建，不静默降级旧库。
  Future<Database> _open() async => _driver.openDatabase(
    await _file(),
    options: OpenDatabaseOptions(
      version: 1,
      singleInstance: false,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA secure_delete = ON');
      },
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE state (id INTEGER PRIMARY KEY CHECK(id=1), metadata TEXT NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE definitions (part INTEGER PRIMARY KEY, data BLOB NOT NULL)',
        );
      },
    ),
  );

  /// 所有存取由控制器串行驱动。
  Future<Database> get _database {
    if (_closed) throw StateError('规则存储已关闭');
    return _opening ??= _open();
  }

  /// 在同一个事务中读取计数和定义，先核对总量再加载正文。
  @override
  Future<RuleArchive?> read() async {
    if (!kDebugMode) return null;
    final db = await _database;
    return db.transaction((txn) async {
      final summary = (await txn.rawQuery(
        'SELECT COUNT(*) AS parts, MAX(length(data)) AS largest, '
        'SUM(length(data)) AS bytes FROM definitions',
      )).single;
      final parts = summary['parts'] as int;
      final sizes = await txn.rawQuery(
        'SELECT length(CAST(metadata AS BLOB)) AS bytes FROM state',
      );
      if (sizes.isEmpty && parts == 0) return null;
      if (sizes.length != 1 ||
          (sizes.single['bytes'] as int) > _chunk ||
          parts < 1 ||
          parts > _maxBytes ~/ _chunk ||
          (summary['largest'] as int) > _chunk ||
          (summary['bytes'] as int) > _maxBytes) {
        throw const FormatException('规则存档不完整或过大');
      }
      final metadata = (await txn.query('state', columns: ['metadata'])).single;
      final bytes = BytesBuilder(copy: false);
      final rows = await txn.query('definitions', orderBy: 'part');
      for (var i = 0; i < rows.length; i++) {
        if (rows[i]['part'] != i) throw const FormatException('规则分片不连续');
        bytes.add(rows[i]['data'] as Uint8List);
      }
      try {
        final json =
            jsonDecode(metadata['metadata'] as String) as Map<String, Object?>;
        json['rules'] = jsonDecode(utf8.decode(bytes.takeBytes()));
        final archive = RuleArchive.fromJson(json);
        _revision = archive.revision;
        return archive;
      } catch (_) {
        throw const FormatException('规则存档解析失败');
      }
    });
  }

  /// 定义变化时原子替换所有分片。仅命中时只写一行计数，提交失败保留原状态。
  @override
  Future<void> write(RuleArchive archive) async {
    if (!kDebugMode) return;
    if (archive.rules.length > 1000) throw StateError('持久化规则过多');
    final db = await _database;
    final changed = !identical(_revision, archive.revision);
    final data = changed
        ? JsonUtf8Encoder().convert(archive.definitions)
        : null;
    if (data != null && data.length > _maxBytes) throw StateError('规则存档过大');
    await db.transaction((txn) async {
      final batch = txn.batch();
      if (data != null) {
        batch.delete('definitions');
        for (var offset = 0; offset < data.length; offset += _chunk) {
          final end = (offset + _chunk).clamp(0, data.length);
          batch.insert('definitions', {
            'part': offset ~/ _chunk,
            'data': data is Uint8List
                ? Uint8List.sublistView(data, offset, end)
                : Uint8List.fromList(data.sublist(offset, end)),
          });
        }
      }
      batch.insert('state', {
        'id': 1,
        'metadata': jsonEncode(archive.metadata),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await batch.commit(noResult: true);
    });
    _revision = archive.revision;
  }

  /// 释放当前句柄，打开失败的库也允许通过 [clear] 删除。
  Future<void> _release() async {
    final opening = _opening;
    _opening = null;
    _revision = null;
    if (opening == null) return;
    final Database db;
    try {
      db = await opening;
    } catch (_) {
      return;
    }
    await db.close();
  }

  /// 删除当前命名空间，绝不遍历或处理宿主的其他数据库。
  @override
  Future<void> clear() async {
    if (!kDebugMode) return;
    if (_closed) throw StateError('规则存储已关闭');
    await _release();
    await _driver.deleteDatabase(await _file());
  }

  /// 正常退出只释放连接，后续可用同名的新实例恢复。
  @override
  Future<void> close() async {
    _closed = true;
    await _release();
  }
}
