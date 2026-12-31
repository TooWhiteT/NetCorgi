import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';
import 'package:net_corgi_storage/net_corgi_storage.dart';

/// 分离大文件解析、初次预览、选择调整与同步提交。每轮都从独立空表开始。
Future<void> measureImport(
  List<int> sample, {
  Future<void> Function(VoidCallback)? frame,
}) async {
  final file = jsonDecode(utf8.decode(sample)) as Map;
  final storage = SqliteRuleStorage(namespace: 'm6_cost');
  try {
    for (final nodes in [false, true]) {
      file['rules'][0]['action']['body'] = nodes
          ? List.filled(45000, {'field': 'x' * 60})
          : 'x' * 3700000;
      final raw = utf8.encode(jsonEncode(file));
      final parse = Stopwatch()..start();
      final doc = const MockExchange().decode(raw);
      parse.stop();
      for (final sqlite in [false, true]) {
        final edits = <int>[], commits = <int>[], setup = <int>[];
        final total = Stopwatch()..start();
        for (var i = 0; i < 35; i++) {
          final book = RuleBook();
          final watch = Stopwatch()..start();
          final initial = book.previewMockImport(
            doc,
            preflight: sqlite ? storage.canStore : null,
          );
          final ready = watch.elapsedMicroseconds;
          late int added;

          /// 单独计时，设备运行时安排在帧回调内。
          void run() {
            watch.reset();
            final changed = initial.revise({
              doc.rules.last.key: const MockImportChoice(selected: false),
            });
            final edit = watch.elapsedMicroseconds;
            watch.reset();
            final result = book.applyMockImport(changed);
            final commit = watch.elapsedMicroseconds;
            added = result.added;
            if (i >= 5) {
              edits.add(edit);
              commits.add(commit);
              setup.add(ready);
            }
          }

          if (frame == null) {
            run();
          } else {
            await frame(run);
          }
          expect(added, 2);
          if (i == 34) {
            final archive = book.archive();
            final measured = archive.definitionBytes;
            expect(
              measured,
              utf8.encode(jsonEncode(archive.definitions)).length,
            );
            if (frame != null && sqlite) {
              final disk = Stopwatch()..start();
              await storage.write(archive);
              final elapsed = disk.elapsedMilliseconds;
              final stored = await storage.read();
              expect(stored!.definitionBytes, measured);
              expect(stored.rules.length, archive.rules.length);
              debugPrint('NC_M6_DISK bytes=$measured writeMs=$elapsed');
            }
          }
        }

        /// 最近秩计算 P50 和 P95，单位微秒。
        String stats(List<int> samples) {
          samples.sort();
          return '${samples[14]}/${samples[28]}';
        }

        debugPrint(
          'NC_M6_COST bytes=${raw.length} sqlite=$sqlite decodeUs=${parse.elapsedMicroseconds} '
          'previewUs=${stats(setup)} selectionUs=${stats(edits)} commitUs=${stats(commits)} '
          'totalMs=${total.elapsedMilliseconds} maxRss=${ProcessInfo.maxRss}',
        );
      }
      // 补充诊断在四组主计时之外执行，避免引入额外的策略切换或磁盘写入。
      if (frame == null) _measureStages(doc, storage, raw.length);
    }
  } finally {
    if (frame != null) await storage.clear();
    await storage.close();
  }
}

/// 用同一份输入独立计时策略变化、带竞争的预览、存档预检与全量编码。
void _measureStages(MockDocument doc, SqliteRuleStorage storage, int bytes) {
  final book = RuleBook();
  const exchange = MockExchange(
    privacy: PrivacyConfig(sensitiveKeys: {'synthetic_extra_key'}),
  );
  final rule = doc.rules.first.definition;
  final watch = Stopwatch()..start();
  final first = exchange.visibilityOf(rule);
  final scan = watch.elapsedMicroseconds;
  watch.reset();
  final repeated = exchange.visibilityOf(rule);
  final reuse = watch.elapsedMicroseconds;
  expect(first, MockRuleVisibility.allowed);
  expect(repeated, first);

  // 显式启用两个备用场景，三条同地址规则产生三个交集。
  final choices = {
    for (final draft in doc.rules)
      draft.key: const MockImportChoice(selected: true, enabled: true),
  };
  watch.reset();
  final plan = book.previewMockImport(
    doc,
    exchange: exchange,
    choices: choices,
  );
  final preview = watch.elapsedMicroseconds;
  expect(plan.conflictCount, 3);
  book.applyMockImport(plan.confirmConflicts());
  final archive = book.archive(privacy: exchange.privacy);
  expect(archive.rules, hasLength(3));
  watch.reset();
  final accepted = storage.canStore(archive);
  final preflight = watch.elapsedMicroseconds;
  expect(accepted, isTrue);
  watch.reset();
  final length = JsonUtf8Encoder(
    null,
    null,
    256 * 1024,
  ).convert(archive.definitions).length;
  final encode = watch.elapsedMicroseconds;
  expect(length, archive.definitionBytes);
  debugPrint(
    'NC_M6_PHASE bytes=$bytes scanUs=$scan reuseUs=$reuse '
    'threePairsUs=$preview preflightUs=$preflight encodeUs=$encode',
  );
}
