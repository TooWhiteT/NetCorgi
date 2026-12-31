import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi/net_corgi.dart';

/// 仅实现原存储接口，可逐次暂停、失败和合并写入。
class _Storage implements RuleStorage {
  /// 用原存档或读取失败模拟重启。
  _Storage({this.saved, this.failRead = false});

  /// 最近一次成功提交的快照。
  RuleArchive? saved;

  /// 是否模拟无法读取旧库。
  final bool failRead;

  /// 是否拒绝写入。
  bool failWrite = false;

  /// 每个写入任务单独取得其启动时的闸门。
  Completer<void>? gate;

  /// 实际进入存储的快照，不含尚未开始的排队项。
  final writes = <RuleArchive>[];

  /// 读取失败时保留原有内容。
  @override
  Future<RuleArchive?> read() async {
    if (failRead) throw const FormatException('synthetic');
    return saved;
  }

  /// 按测试指定的顺序让写入完成。
  @override
  Future<void> write(RuleArchive archive) async {
    writes.add(archive);
    await gate?.future;
    if (failWrite) throw StateError('synthetic');
    saved = archive;
  }

  /// 仅撤回时删除。
  @override
  Future<void> clear() async => saved = null;

  /// 纯内存存储没有外部资源。
  @override
  Future<void> close() async {}
}

/// 可选容量能力，验证控制器只传入实际允许持久化的规则。
final class _LimitedStorage extends _Storage implements RuleStoragePreflight {
  /// 允许设置读取失败以检查预检是否被绕过。
  _LimitedStorage({super.failRead, super.saved});

  /// 本次允许保存的规则数。
  int limit = 1;

  /// 历次预检实际看到的快照。
  final checked = <RuleArchive>[];

  /// 只检查整份快照，不执行写入。
  @override
  bool canStore(RuleArchive archive) {
    checked.add(archive);
    return archive.rules.length <= limit;
  }
}

/// 复用 M1 的同一份原始字节。
List<int> _fixture(String name) =>
    File('../net_corgi_core/test/fixtures/exchange/$name.netcorgi.json')
        .readAsBytesSync();

/// 通过 Flutter 公开入口验证预览所属实例、提交、容量和保存反馈。
void main() {
  final bytes = _fixture('products');
  final minimal = _fixture('minimal');
  final uri = Uri.https('api.example.test', '/products');

  test('内存往返不误报失败，调整选择不重新读取源字节，重放和取消均不提交', () async {
    final owner = NetCorgiController();
    addTearDown(owner.dispose);
    final input = bytes.toList();
    final initial = owner.previewMockImport(input);
    input.clear();
    expect(initial.summary.added, 3);
    expect(
      initial.preview(NetRequest(client: 'API', method: 'GET', uri: uri)).local,
      isTrue,
    );
    expect(owner.records, isEmpty);
    expect(owner.rules, isEmpty);
    final revised = initial.revise({
      'demo.products.list.timeout': const MockImportChoice(selected: false),
    });
    expect(revised.items, hasLength(3));
    expect(revised.ruleCount, 2);
    expect((await owner.applyMockImport(initial)).reason, 'stale_plan');
    final pending = owner.applyMockImport(revised);
    expect(owner.rules, hasLength(2));
    final outcome = await pending;
    expect(outcome.status, MockImportStatus.memory);
    expect(outcome.committed, isTrue);
    expect(outcome.batchSaved, isFalse);
    expect(outcome.result!.added, 2);
    expect((await owner.applyMockImport(revised)).reason, 'stale_plan');
    final export = owner.previewMockExport(name: '合成商品');
    expect(export.readyCount, 2);
    final output = owner.exportMocks(export);
    expect(() => owner.exportMocks(export), throwsStateError);
    final result = await owner.applyMockImport(owner.previewMockImport(output));
    expect(result.status, MockImportStatus.notCommitted);
    expect(result.reason, 'no_changes');
    expect(result.result!.unchanged, 2);
    final cancelled = owner.previewMockImport(bytes)..cancel();
    expect((await owner.applyMockImport(cancelled)).reason, 'cancelled');
    expect(owner.rules, hasLength(2));
  });

  test('I06 跨实例、总开关往返、关闭重建或旧选择不能越过生命周期', () async {
    final owner = NetCorgiController();
    final other = NetCorgiController();
    addTearDown(other.dispose);
    final plan = owner.previewMockImport(bytes);
    expect((await other.applyMockImport(plan)).reason, 'stale_plan');
    expect(other.rules, isEmpty);
    owner.disableMock();
    owner.enableMock();
    expect((await owner.applyMockImport(plan)).reason, 'stale_plan');
    await owner.applyMockImport(owner.previewMockImport(bytes));
    final generation = owner.generation;
    final old = owner.previewMockImport(bytes);
    final export = owner.previewMockExport(name: 'A');
    expect(() => other.exportMocks(export), throwsStateError);
    final latest = owner.previewMockExport(name: 'B');
    expect(() => owner.exportMocks(export), throwsStateError);
    owner.setEnabled(false);
    expect(owner.canExchangeMocks, isFalse);
    owner.setEnabled(true);
    expect(
      () => owner.previewMockImport(bytes, expectedGeneration: generation),
      throwsStateError,
    );
    expect(() => owner.exportMocks(latest), throwsStateError);
    expect((await owner.applyMockImport(old)).reason, 'stale_plan');
    expect(owner.rules, isEmpty);
    final pending = owner.previewMockImport(bytes);
    await owner.close();
    expect((await owner.applyMockImport(pending)).committed, isFalse);
    expect(() => owner.previewMockImport(bytes), throwsStateError);
  });

  test('Mock 能力与隐私策略在解析、复核和导出时生效，暂停总开关仍可导入', () async {
    final disabled = NetCorgiController(
      config: const NetCorgiConfig(enableMock: false),
    );
    addTearDown(disabled.dispose);
    expect(disabled.canExchangeMocks, isFalse);
    expect(() => disabled.previewMockImport([0xff]), throwsStateError);
    expect(() => disabled.previewMockExport(name: '不可用'), throwsStateError);
    var allow = true;
    final owner = NetCorgiController(
      config: NetCorgiConfig(
        strictMock: true,
        privacy: PrivacyConfig(allowPath: (_) => allow),
      ),
    );
    addTearDown(owner.dispose);
    owner.disableMock();
    final plan = owner.previewMockImport(bytes);
    final request = NetRequest(client: 'API', method: 'GET', uri: uri);
    expect(plan.preview(request).blockedReason, 'mockDisabled');
    expect(plan.preview(request, resume: true).kind, RuleKind.mock);
    allow = false;
    final rejected = await owner.applyMockImport(plan);
    expect(rejected.reason, 'invalid_document');
    expect(rejected.issues.single.code, 'path_denied');
    expect(owner.rules, isEmpty);
    expect(
      () => owner.previewMockImport(bytes),
      throwsA(isA<MockExchangeException>()),
    );
    allow = true;
    await owner.applyMockImport(owner.previewMockImport(bytes));
    expect(owner.mockEnabled, isFalse);
    allow = false;
    expect(owner.previewMockExport(name: '复核').readyCount, 0);
  });

  test('隐私回调期间重建实例时不能继续使用旧字节', () {
    late NetCorgiController owner;
    owner = NetCorgiController(
      config: NetCorgiConfig(
        privacy: PrivacyConfig(
          allowPath: (_) {
            owner.configure(const NetCorgiConfig());
            return true;
          },
        ),
      ),
    );
    addTearDown(owner.dispose);
    expect(() => owner.previewMockImport(minimal), throwsStateError);
    expect(owner.rules, isEmpty);
  });

  test('预览及提交前均检查过滤后的整表，预检失败不分配标识也不写盘', () async {
    final storage = _LimitedStorage();
    final owner = await NetCorgiController.createPersistent(storage: storage);
    addTearDown(owner.close);
    owner.add(Rule.mock(body: {'token': 'synthetic'}));
    await owner.flushRules();
    final count = storage.writes.length;
    final blocked = owner.previewMockImport(bytes);
    expect(blocked.storageAccepted, isFalse);
    expect(blocked.canApply, isFalse);
    expect(storage.checked.single.rules, hasLength(3));
    expect((await owner.applyMockImport(blocked)).reason, 'import_blocked');
    final smaller = blocked.revise(const {
      'demo.products.list.timeout': MockImportChoice(selected: false),
      'demo.products.list.empty': MockImportChoice(selected: false),
    });
    expect(smaller.canApply, isTrue);
    storage.limit = 0;
    expect((await owner.applyMockImport(smaller)).reason, 'import_blocked');
    expect(storage.writes.length, count);
    expect(owner.rules, hasLength(1));
    storage.limit = 1;
    final result = await owner.applyMockImport(
      owner.previewMockImport(minimal),
    );
    expect(result.status, MockImportStatus.saved);
    expect(result.result!.changedIds, ['rule-2']);
    expect(storage.saved!.rules.single.externalKey, 'demo.list');
  });

  test('S02 读失败禁写且跳过预检，明确反馈旧存档仍保留', () async {
    final old = (RuleBook()..add(Rule.mock())).archive();
    final storage = _LimitedStorage(saved: old, failRead: true);
    final owner = await NetCorgiController.createPersistent(storage: storage);
    final outcome = await owner.applyMockImport(owner.previewMockImport(bytes));
    expect(outcome.status, MockImportStatus.unavailable);
    expect(outcome.committed, isTrue);
    expect(outcome.batchSaved, isFalse);
    expect(owner.rules, hasLength(3));
    expect(storage.checked, isEmpty);
    expect(await owner.flushRules(), isFalse);
    await owner.close();
    expect(storage.writes, isEmpty);
    expect(storage.saved, same(old));
  });

  test('S02 合并同一轮快照，本批完成时后续保存继续，关闭等待最新快照', () async {
    final first = Completer<void>();
    final second = Completer<void>();
    final storage = _Storage()..gate = first;
    final owner = await NetCorgiController.createPersistent(storage: storage);
    final pending = owner.applyMockImport(owner.previewMockImport(bytes));
    owner.disableMock();
    expect(owner.storageStatus, RuleStorageStatus.saving);
    await Future<void>.delayed(Duration.zero);
    expect(storage.writes.single.enabled, isFalse);
    expect(storage.writes.single.rules, hasLength(3));
    storage.gate = second;
    owner.enableMock();
    owner.engine!.book.select('API', 'GET', uri);
    first.complete();
    final outcome = await pending;
    expect(outcome.status, MockImportStatus.saving);
    expect(outcome.batchSaved, isTrue);
    expect(storage.saved!.enabled, isFalse);
    expect(storage.writes, hasLength(2));
    second.complete();
    expect(await owner.close(), isTrue);
    expect(storage.saved!.enabled, isTrue);
    expect(storage.saved!.rules.first.hits, 1);
  });

  test('S02 写入失败仍可命中，重试仅刷新最新快照，不重复导入或回滚计数', () async {
    final storage = _Storage()..failWrite = true;
    final owner = await NetCorgiController.createPersistent(storage: storage);
    addTearDown(owner.close);
    final plan = owner.previewMockImport(bytes);
    final failed = await owner.applyMockImport(plan);
    expect(failed.status, MockImportStatus.failed);
    expect(failed.committed, isTrue);
    expect(storage.writes, hasLength(1));
    expect((await owner.applyMockImport(plan)).reason, 'stale_plan');
    expect(
      (await owner.applyMockImport(owner.previewMockImport(bytes))).reason,
      'no_changes',
    );
    expect(storage.writes, hasLength(1));
    final hit = owner.engine!.book.select('API', 'GET', uri)!;
    await Future<void>.delayed(Duration.zero);
    expect(owner.storageStatus, RuleStorageStatus.failed);
    expect(hit.hits, 1);
    storage.failWrite = false;
    expect(await owner.flushRules(), isTrue);
    expect(storage.writes, hasLength(3));
    expect(storage.saved!.rules.first.hits, 1);
    expect(storage.saved!.rules.first.id, hit.id);
    expect(storage.saved!.rules.first.version, 1);
    expect(storage.saved!.rules, hasLength(3));
    expect(owner.storageStatus, RuleStorageStatus.saved);
  });
}
