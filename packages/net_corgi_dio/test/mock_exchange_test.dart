import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'support/counting_adapter.dart';

/// 构造仅供离线适配器使用的精确匹配条件。
Map<String, Object?> _rule(
  String key, {
  String path = '/products',
  int status = 200,
  int? times,
  int delay = 0,
  int priority = 0,
  String? error,
  int revision = 101,
}) => {
  'key': key,
  'name': key,
  'enabled': true,
  'times': ?times,
  'priority': priority,
  'match': {
    'method': 'GET',
    'scheme': 'https',
    'host': 'api.example.test',
    'path': path,
    'client': 'API',
  },
  'action': error == null
      ? {
          'type': 'mock',
          'statusCode': status,
          'body': {'revision': revision},
          'delayMs': delay,
        }
      : {'type': 'mockError', 'error': error, 'delayMs': delay},
};

/// 使用纯 JSON 字节调用控制器，不依赖核心内部 API。
List<int> _file(List<Map<String, Object?>> rules) => utf8.encode(
  jsonEncode({
    'format': 'netcorgi.mock',
    'version': 1,
    'name': '离线接口',
    'rules': rules,
  }),
);

/// 让首次计次停在保存阶段，验证在首次异步等待前已占用次数。
final class _GateStorage implements RuleStorage {
  /// 记录进入存储的首次计次快照。
  final entered = Completer<RuleArchive>();

  /// 测试完成确认后允许本地响应交付。
  final release = Completer<void>();

  /// 使用全新会话。
  @override
  Future<RuleArchive?> read() async => null;

  /// 首次导入直接保存，之后仅等待计次变更。
  @override
  Future<void> write(RuleArchive archive) async {
    if (archive.rules.single.hits == 0) return;
    if (!entered.isCompleted) entered.complete(archive);
    await release.future;
  }

  /// 不保留磁盘内容。
  @override
  Future<void> clear() async {}

  /// 释放由测试持有的同步点。
  @override
  Future<void> close() async {
    if (!release.isCompleted) release.complete();
  }
}

/// 仅导入 Dio 包的 NetCorgi 公开入口，独立核对宿主、检查器与传输计数。
void main() {
  for (final strict in [false, true]) {
    final mode = strict ? '严格' : '普通';
    test('R04 $mode 模式整表按一次性 Mock、改写、导入项先后选中', () async {
      final client = NetCorgi.create(
        config: NetCorgiConfig(strictMock: strict),
      );
      addTearDown(client.dispose);
      final owner = client.controller;
      final adapter = strict ? CountingAdapter.strict() : CountingAdapter();
      final dio = testDio(adapter, client.interceptor(name: 'API'));
      final task = client.mock(
        path: '/products',
        priority: 20,
        times: 1,
        body: {'revision': 20},
      )!;
      final middle = client.rewrite(
        path: '/products',
        priority: 10,
        fields: {'revision': 10},
      )!;
      final plan = owner.previewMockImport(_file([_rule('success')])).revise(
        const {'success': MockImportChoice(selected: true, enabled: true)},
      ).confirmConflicts();
      final request = NetRequest(
        client: 'API',
        method: 'GET',
        uri: Uri.https('api.example.test', '/products'),
      );
      expect(plan.conflictCount, 2);
      expect(plan.preview(request).id, task.id);
      expect(plan.preview(request).local, isTrue);
      expect(client.rules.first.hits, 0);
      expect((await owner.applyMockImport(plan)).committed, isTrue);
      expect((await dio.get('/products')).data, {'revision': 20});
      expect(client.records.first.result!.id, task.id);
      expect(adapter.calls, 0);
      if (strict) {
        await expectLater(dio.get('/products'), throwsA(isA<DioException>()));
        expect(client.records.first.result!.reason, 'rewriteBlocked');
      } else {
        expect((await dio.get('/products')).data, {'revision': 10});
      }
      expect(client.records.first.result!.id, middle.id);
      expect(client.records.first.local, strict);
      owner.toggleRule(middle.id, false);
      expect((await dio.get('/products')).data, {'revision': 101});
      expect(client.records.first.result!.id, client.rules.last.id);
      expect(client.rules.map((rule) => rule.hits), [1, 1, 1]);
      expect(adapter.calls, strict ? 0 : 1);
    });

    test('D01 $mode 模式下的 200、503、超时、断连和未匹配路径', () async {
      final client = NetCorgi.create(
        config: NetCorgiConfig(strictMock: strict),
      );
      addTearDown(client.dispose);
      final owner = client.controller;
      final adapter = strict ? CountingAdapter.strict() : CountingAdapter();
      final dio = testDio(adapter, client.interceptor(name: 'API'));
      final plan = owner.previewMockImport(
        _file([
          _rule('ok'),
          _rule('busy', path: '/busy', status: 503),
          _rule('slow', path: '/slow', error: 'timeout'),
          _rule('offline', path: '/offline', error: 'connection'),
        ]),
      );
      expect(
        (await owner.applyMockImport(plan)).status,
        MockImportStatus.memory,
      );
      expect(client.records, isEmpty);
      expect(adapter.calls, 0);
      final ok = await dio.get('/products');
      expect(ok.statusCode, 200);
      expect(ok.data, {'revision': 101});
      expect(client.records.first.delivered!.body, ok.data);
      expect(client.records.first.original, isNull);
      expect(client.records.first.result!.id, client.rules.first.id);
      final accepted = await dio.get(
        '/busy',
        options: Options(validateStatus: (code) => code == 503),
      );
      expect(accepted.statusCode, 503);
      expect(accepted.data, {'revision': 101});
      expect(client.records.first.statusCode, 503);
      expect(client.records.first.error, isNull);
      for (final keep in [true, false]) {
        try {
          await dio.get(
            '/busy',
            options: Options(receiveDataWhenStatusError: keep),
          );
          fail('应按宿主默认策略拒绝 503');
        } on DioException catch (e) {
          expect(e.type, DioExceptionType.badResponse);
          expect(e.response!.statusCode, 503);
          expect(e.response!.data, keep ? {'revision': 101} : null);
          final record = client.records.first;
          expect(record.statusCode, 503);
          expect(record.error, NetError.http);
          expect(record.delivered?.body, e.response!.data);
        }
      }
      for (final (path, type, category) in [
        ('/slow', DioExceptionType.receiveTimeout, NetError.timeout),
        ('/offline', DioExceptionType.connectionError, NetError.connection),
      ]) {
        await expectLater(
          dio.get(path),
          throwsA(isA<DioException>().having((e) => e.type, '异常类型', type)),
        );
        expect(client.records.first.error, category);
        expect(client.records.first.statusCode, isNull);
      }
      expect(client.records.every((r) => r.local), isTrue);
      expect(client.rules.map((r) => r.hits), [1, 3, 1, 1]);
      expect(adapter.calls, 0);
      if (strict) {
        await expectLater(
          dio.get('/uncovered'),
          throwsA(
            isA<DioException>().having((e) => e.error, '严格拦截', 'unmatched'),
          ),
        );
        expect(client.records.first.error, NetError.local);
      } else {
        expect((await dio.get('/uncovered')).data, {'revision': 1});
        expect(client.records.first.original!.body, {'revision': 1});
      }
      expect(client.records.first.local, strict);
      expect(client.records.first.result, isNull);
      expect(adapter.calls, strict ? 0 : 1);
    });

    test('D02 $mode 模式下优先改写用尽后选中导入的 Mock', () async {
      final client = NetCorgi.create(
        config: NetCorgiConfig(strictMock: strict),
      );
      addTearDown(client.dispose);
      final adapter = strict ? CountingAdapter.strict() : CountingAdapter();
      final dio = testDio(adapter, client.interceptor(name: 'API'));
      final rewrite = client.rewrite(
        path: '/products',
        priority: 10,
        times: 1,
        fields: {'revision': 29},
      )!;
      final owner = client.controller;
      final initial = owner.previewMockImport(_file([_rule('success')]));
      expect(initial.items.single.disabledByConflict, isTrue);
      final competing = initial.revise(const {
        'success': MockImportChoice(selected: true, enabled: true),
      });
      expect(competing.conflicts.single.preferredId, rewrite.id);
      final preview = competing.preview(
        NetRequest(
          client: 'API',
          method: 'GET',
          uri: Uri.https('api.example.test', '/products'),
        ),
      );
      expect(preview.local, strict);
      expect(preview.blockedReason, strict ? 'rewriteBlocked' : null);
      expect(client.rules.single.hits, 0);
      expect(
        (await owner.applyMockImport(competing.confirmConflicts())).committed,
        isTrue,
      );
      if (strict) {
        await expectLater(
          dio.get('/products'),
          throwsA(
            isA<DioException>().having(
              (e) => e.error,
              '禁止改写',
              'rewriteBlocked',
            ),
          ),
        );
        expect(client.records.first.error, NetError.local);
        expect(client.records.first.result!.reason, 'rewriteBlocked');
      } else {
        expect((await dio.get('/products')).data, {'revision': 29});
        expect(client.records.first.original!.body, {'revision': 1});
        expect(client.records.first.delivered!.body, {'revision': 29});
      }
      expect(client.records.first.local, strict);
      expect(client.records.first.result!.id, rewrite.id);
      expect((await dio.get('/products')).data, {'revision': 101});
      expect(client.records.first.local, isTrue);
      expect(client.records.first.result!.id, client.rules.last.id);
      expect(client.rules.map((r) => r.hits), [1, 1]);
      expect(adapter.calls, strict ? 0 : 1);
    });

    test('I05 $mode 模式下计次保存未完成时并发 20 次，重复预览和导入不恢复次数', () async {
      final storage = _GateStorage();
      final client = await NetCorgi.createPersistent(
        storage: storage,
        config: NetCorgiConfig(strictMock: strict),
      );
      addTearDown(() async {
        if (!storage.release.isCompleted) storage.release.complete();
        await client.close();
      });
      final adapter = strict ? CountingAdapter.strict() : CountingAdapter();
      final dio = testDio(adapter, client.interceptor(name: 'API'));
      final owner = client.controller;
      final file = _file([_rule('once', times: 1)]);
      expect(
        (await owner.applyMockImport(owner.previewMockImport(file))).batchSaved,
        isTrue,
      );
      final pending = owner.previewMockImport(file);
      var completed = 0;
      final othersDone = Completer<void>();
      final requests = List.generate(20, (index) async {
        try {
          final response = await dio.get('/products');
          return response.data['revision'] as int;
        } on DioException catch (e) {
          expect(e.error, 'unmatched');
          return -1;
        } finally {
          if (++completed == 19) othersDone.complete();
        }
      });
      final snapshot = await storage.entered.future.timeout(
        const Duration(seconds: 5),
      );
      expect(snapshot.rules.single.remaining, 0);
      expect((await owner.applyMockImport(pending)).reason, 'no_changes');
      expect(owner.previewMockImport(file).summary.unchanged, 1);
      await othersDone.future.timeout(const Duration(seconds: 5));
      expect(completed, 19);
      expect(client.rules.single.hits, 1);
      expect(adapter.calls, strict ? 0 : 19);
      storage.release.complete();
      final responses = await Future.wait(requests);
      expect(responses.where((v) => v == 101), hasLength(1));
      expect(responses.where((v) => v == -1), hasLength(strict ? 19 : 0));
      expect(client.records, hasLength(20));
      expect(client.records.where((r) => r.result != null), hasLength(1));
      expect(
        client.records.where((r) => r.error == NetError.local),
        hasLength(strict ? 19 : 0),
      );
      expect(adapter.calls, strict ? 0 : 19);
    });
  }

  testWidgets('I04 在途保留旧版本，新请求使用新版本，取消不退次且不会二次交付', (tester) async {
    final client = NetCorgi.create(
      config: const NetCorgiConfig(strictMock: true),
    );
    addTearDown(client.dispose);
    final owner = client.controller;
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor(name: 'API'));
    var delivered = 0;
    var cancelled = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          delivered++;
          handler.next(response);
        },
        onError: (error, handler) {
          if (error.type == DioExceptionType.cancel) cancelled++;
          handler.next(error);
        },
      ),
    );
    await owner.applyMockImport(
      owner.previewMockImport(
        _file([
          _rule('current', delay: 1000, revision: 29),
          _rule('cancel', path: '/cancel', times: 1, delay: 5000),
        ]),
      ),
    );
    final old = dio.get('/products');
    await tester.pump(Duration.zero);
    expect(client.records.single.state, RequestState.pending);
    final change = owner.previewMockImport(
      _file([_rule('current', revision: 19)]),
      choices: const {'current': MockImportChoice(selected: true)},
    );
    expect((await owner.applyMockImport(change)).result!.updated, 1);
    final next = dio.get('/products');
    await tester.pump(Duration.zero);
    expect((await next).data, {'revision': 19});
    expect(client.records.first.result!.version, 2);
    await tester.pump(const Duration(seconds: 1));
    expect((await old).data, {'revision': 29});
    expect(client.records.last.result!.version, 1);
    expect(client.rules.first.hits, 2);
    final token = CancelToken();
    final cancellation = expectLater(
      dio.get('/cancel', cancelToken: token),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          '取消',
          DioExceptionType.cancel,
        ),
      ),
    );
    await tester.pump(Duration.zero);
    expect(client.rules.last.remaining, 0);
    token.cancel();
    await tester.pump(Duration.zero);
    await cancellation;
    final record = client.records.first;
    expect(record.state, RequestState.cancelled);
    await tester.pump(const Duration(seconds: 6));
    expect(client.records.first, same(record));
    expect(client.rules.last.hits, 1);
    expect([delivered, cancelled], [2, 1]);
    expect(adapter.calls, 0);
  });

  test('一次性超时后宿主重试同一请求参数，重新选择持续 Mock', () async {
    final client = NetCorgi.create(
      config: const NetCorgiConfig(strictMock: true),
    );
    addTearDown(client.dispose);
    final adapter = CountingAdapter.strict();
    final dio = testDio(adapter, client.interceptor(name: 'API'));
    final owner = client.controller;
    final preview = owner.previewMockImport(
      _file([
        _rule('timeout', priority: 5, error: 'timeout', times: 1),
        _rule('success'),
      ]),
    );
    await owner.applyMockImport(preview.confirmConflicts());
    var retries = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) async {
          if (error.type != DioExceptionType.receiveTimeout || retries > 0) {
            handler.next(error);
            return;
          }
          retries++;
          handler.resolve(await dio.fetch(error.requestOptions));
        },
      ),
    );
    expect((await dio.get('/products')).data, {'revision': 101});
    expect(retries, 1);
    expect(client.records, hasLength(2));
    expect(client.records.last.error, NetError.timeout);
    expect(client.records.first.result!.id, client.rules.last.id);
    expect(client.rules.map((r) => r.hits), [1, 1]);
    expect(adapter.calls, 0);
  });
}
