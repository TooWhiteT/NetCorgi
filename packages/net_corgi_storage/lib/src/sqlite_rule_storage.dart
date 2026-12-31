import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kDebugMode;
import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

part 'archive_encoding.dart';

/// 独占一个应用私有数据库的调试规则存储。不同客户端组须使用不同的 [namespace]。
final class SqliteRuleStorage implements RuleStoragePreflight {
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

  /// 与核心存档读取限制一致，包括关闭和耗尽的可保存规则。
  static const _maxRules = 1000;

  /// 持有单个打开任务，避免重复打开导致连接泄漏。
  Future<Database>? _opening;

  /// 最近提交的定义标识，不持有正文。
  Object? _revision;

  /// 最近一次成功读取或提交的内部格式。事务失败不得提前推进此标记。
  int? _format;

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

  /// 在同一事务中读取计数和定义，成功后才记录持久化格式与定义标记。
  @override
  Future<RuleArchive?> read() async {
    if (!kDebugMode) return null;
    final db = await _database;
    final archive = await db.transaction<RuleArchive?>((txn) async {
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
        return RuleArchive.fromJson(json);
      } catch (_) {
        throw const FormatException('规则存档解析失败');
      }
    });
    _revision = archive?.revision;
    _format = archive?.format;
    return archive;
  }

  /// 删除已导入规则后仍保留成功升级过的格式，不将旧定义误配给新元数据。
  RuleArchive _forDatabase(RuleArchive archive) =>
      _format == 2 ? archive.asFormat2() : archive;

  /// 按实际 JSON 编码计量过滤后的候选快照，超限时提前停止，不创建数据库。
  @override
  bool canStore(RuleArchive archive) {
    if (!kDebugMode || _closed) return false;
    try {
      final candidate = _forDatabase(archive);
      _checkedMetadata(candidate);
      return candidate.definitionBytes <= _maxBytes;
    } on StateError {
      return false;
    }
  }

  /// 定义或格式变化时原子替换所有分片。仅计次时写元数据，提交失败保留旧标记。
  @override
  Future<void> write(RuleArchive archive) async {
    if (!kDebugMode) return;
    final candidate = _forDatabase(archive);
    final metadata = _checkedMetadata(candidate);
    final changed =
        _format != candidate.format ||
        !identical(_revision, candidate.revision);
    final parts = !changed
        ? null
        : candidate.definitionBytes > _chunk
        ? await compute(
            _encodeDefinitions,
            candidate,
            debugLabel: 'NetCorgi SQLite',
          )
        : _encodeDefinitions(candidate);
    final db = await _database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      if (parts != null) {
        batch.delete('definitions');
        for (var index = 0; index < parts.length; index++) {
          batch.insert('definitions', {'part': index, 'data': parts[index]});
        }
      }
      batch.insert('state', {
        'id': 1,
        'metadata': metadata,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await batch.commit(noResult: true);
    });
    _revision = candidate.revision;
    _format = candidate.format;
  }

  /// 释放当前句柄，打开失败的库也允许通过 [clear] 删除。
  Future<void> _release() async {
    final opening = _opening;
    _opening = null;
    _revision = null;
    _format = null;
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
