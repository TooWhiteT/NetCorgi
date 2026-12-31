import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import '../../test/support/import_cost.dart';

/// 重复取消、导入、导出接近 4 MiB 的单条规则，记录实际帧与进程峰值。
Future<void> measureExchange(WidgetTester tester, List<int> sample) async {
  final file = jsonDecode(utf8.decode(sample)) as Map;
  final rule = (file['rules'] as List).first;
  file['rules'] = [rule];
  rule['action']['body'] = 'x' * (MockExchange.maxBytes - 2048);
  final input = utf8.encode(jsonEncode(file));
  expect(input.length, lessThanOrEqualTo(MockExchange.maxBytes));
  final times = <int>[];
  final exportTimes = <int>[];
  final frames = <int>[];
  final initial = ProcessInfo.currentRss;
  final owner = NetCorgiController();
  final binding = tester.binding;

  /// 只保留测量区间的帧耗时，不保留逐帧对象。
  void collect(List<FrameTiming> timings) {
    for (final timing in timings) {
      frames.add(timing.buildDuration.inMicroseconds);
    }
  }

  await tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: Text('Mock 交换性能测试'))),
  );
  await tester.pumpAndSettle();
  binding.addTimingsCallback(collect);
  try {
    await measureImport(
      sample,
      frame: (operation) async {
        binding.scheduleFrameCallback((_) {
          operation();
        });
        await tester.pump();
      },
    );
    await tester.pump(const Duration(seconds: 1));
    debugPrint(
      'NC_M6_FRAMES frames=${frames.length} slow=${frames.where((us) => us > 16667).length} '
      'maxUs=${frames.fold<int>(0, (a, b) => a > b ? a : b)}',
    );
    frames.clear();
    for (var i = 0; i < 3; i++) {
      // 解析与交付分别计时，记录启动解析的帧和实际交付所在的帧。
      late Future<MockImportPreview> pending;
      final watch = Stopwatch();
      binding.scheduleFrameCallback((_) {
        watch.start();
        pending = owner.previewMockImportAsync(input);
      });
      await tester.pump();
      (await pending).cancel();
      times.add(watch.elapsedMilliseconds);
      final outcome = await owner.applyMockImport(
        await owner.previewMockImportAsync(input),
      );
      expect(outcome.status, MockImportStatus.memory);
      late MockExportPreview plan;
      late Future<void> prepared;
      binding.scheduleFrameCallback((_) {
        watch.reset();
        plan = owner.previewMockExport(name: '商品压测');
        prepared = plan.prepareLargeFile();
      });
      await tester.pump();
      await prepared;
      final size = owner.exportMocks(plan).length;
      exportTimes.add(watch.elapsedMilliseconds);
      expect(size, greaterThan(MockExchange.maxBytes - 2048));
      owner.clearRules();
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(times, hasLength(3));
    final slow = frames.where((value) => value > 16667).length;
    debugPrint(
      'NC_M4_PERF bytes=${input.length} previewMs=$times exportMs=$exportTimes rssStart=$initial '
      'maxRss=${ProcessInfo.maxRss} slow=$slow frames=${frames.length} '
      'maxBuildUs=${frames.fold<int>(0, (a, b) => a > b ? a : b)}',
    );
  } finally {
    binding.removeTimingsCallback(collect);
    owner.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  }
}
