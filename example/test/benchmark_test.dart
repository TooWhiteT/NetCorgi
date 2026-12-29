import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_example/benchmark.dart' as benchmark;

/// 仅检查离线入口和报告结构，不把 Widget 测试的虚拟帧计入性能结果。
void main() {
  testWidgets('性能入口完成离线采样，输出本组传输次数和时延分位数', (tester) async {
    const scenario = String.fromEnvironment(
      'NC_BENCH',
      defaultValue: 'baseline',
    );
    benchmark.main();
    for (var i = 0; i < 145; i++) {
      await tester.pump(const Duration(milliseconds: 17));
    }
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final text = tester
        .widget<SelectableText>(find.byKey(const Key('nc-bench-result')))
        .data!;
    const prefix = 'NC_BENCH_RESULT ';
    expect(text, startsWith(prefix));
    final result =
        jsonDecode(text.substring(prefix.length)) as Map<String, dynamic>;
    expect(result['scenario'], scenario);
    expect(result['samples'], 120);
    expect(result['transfers'], 120);
    expect(result['total_transfers'], 136);
    expect(
      result['records'],
      scenario == 'capture' || scenario == 'detail' ? 136 : 0,
    );
    expect(result['p50_us'], lessThanOrEqualTo(result['p95_us'] as int));
    expect(result['p95_us'], lessThanOrEqualTo(result['p99_us'] as int));
    expect(result['max_rss_bytes'], isPositive);
    expect(result['slow_frames'], lessThanOrEqualTo(result['frames'] as int));
  });
}
