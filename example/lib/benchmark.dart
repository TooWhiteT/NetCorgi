import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_dio/net_corgi_dio.dart';

import 'products_adapter.dart';

/// 每次启动只跑一组，避免其他场景的历史和进程峰值干扰本次结果。
const _scenario = String.fromEnvironment('NC_BENCH', defaultValue: 'baseline');

/// 基线分支不引入拦截器或界面初始化，AOT 编译时可删除未使用的代码。
const _attached = _scenario != 'baseline';

/// 首屏加载及预热不参与分位数和慢帧统计。
const _warmup = 16;

/// 每个样本独占一帧，保证展开的详情有机会完成布局和绘制。
const _samples = 120;

/// 通过编译参数选择 baseline、off、capture 或 detail。
void main() => runApp(
  const MaterialApp(debugShowCheckedModeBanner: false, home: _BenchmarkPage()),
);

/// 统计引擎批量上报的帧信息，只累计测量区间内的帧。
final class _Frames {
  /// 记录预热结束时的帧号和启动时显示器刷新率。
  _Frames(this.after, this.refreshRate);

  /// 不含此帧之前的预热时间。
  final int after;

  /// 末个正式样本所在的帧，未结束时为空。
  int? last;

  /// 当前屏幕报告的刷新率，单位为赫兹。
  final double refreshRate;

  /// 有效帧总数。引擎未提供帧数据时保持为零。
  int count = 0;

  /// 构建或光栅化阶段超过一帧预算的帧数。
  int slow = 0;

  /// 每帧只计一次，流水线中两个阶段的时间不相加。
  void record(List<FrameTiming> timings) {
    final budget = Duration.microsecondsPerSecond / refreshRate;
    for (final frame in timings) {
      if (frame.frameNumber <= after ||
          (last != null && frame.frameNumber > last!)) {
        continue;
      }
      count++;
      if (frame.buildDuration.inMicroseconds > budget ||
          frame.rasterDuration.inMicroseconds > budget) {
        slow++;
      }
    }
  }
}

/// 用相同的合成商品请求分别测量未接入、关闭、采集、详情四种场景。
class _BenchmarkPage extends StatefulWidget {
  /// 性能入口不接受运行时场景切换。
  const _BenchmarkPage();

  /// 为本次运行创建独立的客户端和计数器。
  @override
  State<_BenchmarkPage> createState() => _BenchmarkState();
}

/// 限制采样数量，完成后只保留报告文本。
class _BenchmarkState extends State<_BenchmarkPage> {
  /// 实际进入传输层的独立计数。
  final _adapter = ProductsAdapter();

  /// 专用客户端，始终使用内存适配器。
  late final _dio = Dio()..httpClientAdapter = _adapter;

  /// 三个接入场景使用完全隔离的控制器。
  NetCorgiClient? _client;

  /// 记录已完成的请求数，用于更新同一份进度界面。
  int _completed = 0;

  /// 只在测量时订阅帧数据。
  _Frames? _frames;

  /// 留出引擎推送最后一批帧数据的时间。
  Timer? _flush;

  /// 测量结束后展示的结果。
  String? _result;

  /// 在首帧完成后启动单轮测量。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_measure());
    });
  }

  /// 取得帧序号，用于排除批量上报时混入的预热帧。
  int get _frame =>
      WidgetsBinding.instance.platformDispatcher.frameData.frameNumber;

  /// 同步校验构建开关，避免误将普通正式包记为已启用采集。
  void _prepare() {
    if (!const {'baseline', 'off', 'capture', 'detail'}.contains(_scenario)) {
      throw StateError('NC_BENCH 配置无效');
    }
    if (_attached) {
      const enabled = _scenario != 'off';
      final client = _client = NetCorgi.create(
        config: const NetCorgiConfig(enabled: enabled),
      );
      if (client.controller.active != enabled) {
        throw StateError('检查器不可用，请核对内测构建开关');
      }
      _dio.interceptors.add(client.interceptor(name: 'API'));
    }
  }

  /// 单独计时每次 Dio 调用，不将等待下一帧的时间算入请求耗时。
  Future<void> _measure() async {
    final timings = <int>[];
    final binding = WidgetsBinding.instance;
    try {
      _prepare();
      final rate = View.of(context).display.refreshRate;
      for (var i = 0; i < _warmup + _samples; i++) {
        if (i == _warmup) {
          final frames = _frames = _Frames(_frame, rate > 0 ? rate : 60);
          binding.addTimingsCallback(frames.record);
        }
        final watch = Stopwatch()..start();
        final response = await _dio.get<Map<String, dynamic>>(
          ProductsAdapter.url,
        );
        watch.stop();
        if (!mounted) return;
        if (response.data?['revision'] != i + 1 || _adapter.calls != i + 1) {
          throw StateError('合成结果与传输计数不一致');
        }
        if (i >= _warmup) timings.add(watch.elapsedMicroseconds);
        setState(() => _completed++);
        await binding.endOfFrame;
        if (!mounted) return;
      }
      _frames!.last = _frame;
      // Release 模式会约每秒推送一次帧数据，避免遗漏尾批。
      _flush = Timer(
        const Duration(milliseconds: 1300),
        () => _finish(timings),
      );
    } catch (_) {
      if (mounted) _show('NC_BENCH_ERROR $_scenario，请检查构建配置及离线响应');
    }
  }

  /// 使用最近秩法计算请求时延分位数，峰值 RSS 覆盖整个进程生命周期。
  void _finish(List<int> timings) {
    timings.sort();
    final frames = _frames!;
    final records = _attached ? _client!.records.length : 0;
    final expected = _scenario == 'capture' || _scenario == 'detail'
        ? _completed
        : 0;
    if (records != expected) {
      _show('NC_BENCH_ERROR 记录数不符合场景配置');
      return;
    }
    final report = jsonEncode({
      'scenario': _scenario,
      'warmup': _warmup,
      'samples': timings.length,
      'p50_us': timings[(timings.length * .50).ceil() - 1],
      'p95_us': timings[(timings.length * .95).ceil() - 1],
      'p99_us': timings[(timings.length * .99).ceil() - 1],
      'max_rss_bytes': ProcessInfo.maxRss,
      'refresh_hz': frames.refreshRate,
      'slow_frames': frames.slow,
      'frames': frames.count,
      'transfers': _adapter.calls - _warmup,
      'total_transfers': _adapter.calls,
      'records': records,
    });
    _show('NC_BENCH_RESULT $report');
  }

  /// 页面与终端使用同一行报告，不记录请求正文。
  void _show(String text) {
    _release();
    setState(() => _result = text);
    debugPrint(text);
  }

  /// 停止计时与帧监听，回收本次运行创建的资源。
  void _release() {
    _flush?.cancel();
    if (_frames case final frames?) {
      WidgetsBinding.instance.removeTimingsCallback(frames.record);
      _frames = null;
    }
    if (_attached) {
      _client?.dispose();
      _client = null;
    }
    _dio.close(force: true);
  }

  /// 中途退出也要关闭客户端并取消尾批计时。
  @override
  void dispose() {
    if (_result == null) _release();
    super.dispose();
  }

  /// 进度与结果独立于示例首页，只有详情场景持续展示最新记录。
  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('NetCorgi · $_scenario')),
      body: SafeArea(
        child: result == null
            ? Column(
                children: [
                  LinearProgressIndicator(
                    value: _completed / (_warmup + _samples),
                  ),
                  if (_scenario == 'detail' && _completed > 0)
                    Expanded(
                      child: NetRequestDetail(
                        record: _client!.records.first,
                        controller: _client!.controller,
                      ),
                    ),
                ],
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  result,
                  key: const Key('nc-bench-result'),
                ),
              ),
      ),
    );
  }
}
