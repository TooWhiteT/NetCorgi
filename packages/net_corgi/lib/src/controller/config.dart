import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../exchange/transfer.dart';

/// 请求采集和完成期限，暂停采集不改变规则匹配。
final class CaptureConfig {
  /// 配置采集的初始开关和判定时限。
  const CaptureConfig({
    this.enabled = true,
    this.slowRequestThreshold,
    this.pendingTimeout,
  });

  /// 是否接收新记录。
  final bool enabled;

  /// 慢请求标记阈值。
  final Duration? slowRequestThreshold;

  /// 未收到回调时标记结果未知的期限。
  final Duration? pendingTimeout;
}

/// 仅限制检查器持有的历史缓存，不代表堆峰值。
final class StorageConfig {
  /// 使用字节而非字符数计算预览预算。
  const StorageConfig({
    this.maxRecords,
    this.maxBodySize,
    this.maxHistoryBytes,
  });

  /// 最大历史条数。
  final int? maxRecords;

  /// 每份预览的字节上限。
  final int? maxBodySize;

  /// 请求、响应和交付快照共享的字节上限。
  final int? maxHistoryBytes;
}

/// 各类干预能力和合成数据预算。
final class MockConfig {
  /// 开关独立于运行时总开关。
  const MockConfig({
    this.transfer = const MockTransfer(),
    this.enableMock,
    this.enableRewrite,
    this.strictMock,
    this.maxRules = 100,
    this.maxBytes = 4 * 1024 * 1024,
  });

  /// 规则页主动交换时使用的文件与剪贴板适配器。
  final MockTransfer transfer;

  /// 是否允许本地响应和异常。
  final bool? enableMock;

  /// 是否允许改写实际响应。
  final bool? enableRewrite;

  /// 是否只允许本地结束。
  final bool? strictMock;

  /// 最大规则数量。
  final int maxRules;

  /// 规则内容总预算。
  final int maxBytes;
}

/// 悬浮入口的初始设置。
final class OverlayConfig {
  /// 不挂载浮层时该设置不影响手动入口。
  const OverlayConfig({this.showFloatingButton});

  /// 是否显示可拖动按钮。
  final bool? showFloatingButton;
}

/// 允许检查器单独选择主题和语言。
final class ThemeConfig {
  /// 默认跟随系统明暗和应用语言。
  const ThemeConfig({this.mode = ThemeMode.system, this.locale});

  /// 检查器明暗主题。
  final ThemeMode mode;

  /// 仅影响检查器的语言，支持中文与英文。
  final Locale? locale;
}

/// 检查器同步配置。常用字段和对应分组中的同名字段不能重复指定。
final class NetCorgiConfig {
  /// 默认开启调试能力，构建时禁用的能力无法用配置恢复。
  const NetCorgiConfig({
    this.enabled = true,
    this.capture = const CaptureConfig(),
    this.storage = const StorageConfig(),
    this.privacy = const PrivacyConfig(),
    this.mock = const MockConfig(),
    this.overlay = const OverlayConfig(),
    this.theme = const ThemeConfig(),
    int? maxRecords,
    int? maxBodySize,
    int? maxHistoryBytes,
    Duration? slowRequestThreshold,
    Duration? pendingTimeout,
    bool? showFloatingButton,
    bool? enableMock,
    bool? enableRewrite,
    bool? strictMock,
  }) : _records = maxRecords,
       _body = maxBodySize,
       _history = maxHistoryBytes,
       _slow = slowRequestThreshold,
       _pending = pendingTimeout,
       _show = showFloatingButton,
       _mock = enableMock,
       _rewrite = enableRewrite,
       _strict = strictMock;

  /// 是否初始启用整个实例。
  final bool enabled;

  /// 采集设置。
  final CaptureConfig capture;

  /// 历史容量。
  final StorageConfig storage;

  /// 记录脱敏策略。
  final PrivacyConfig privacy;

  /// 干预能力与规则容量。
  final MockConfig mock;

  /// 显示入口。
  final OverlayConfig overlay;

  /// 检查器主题和语言。
  final ThemeConfig theme;

  /// 顶层传入的记录数量。
  final int? _records;

  /// 顶层传入的预览容量。
  final int? _body;

  /// 顶层传入的历史容量。
  final int? _history;

  /// 顶层慢请求阈值。
  final Duration? _slow;

  /// 顶层未结束记录期限。
  final Duration? _pending;

  /// 顶层入口开关。
  final bool? _show;

  /// 顶层模拟开关。
  final bool? _mock;

  /// 顶层改写开关。
  final bool? _rewrite;

  /// 顶层严格模式。
  final bool? _strict;

  /// 每个选项只允许一种来源，正式构建也不能静默接受冲突。
  T _resolve<T>(T? direct, T? nested, T fallback, String name) {
    if (direct != null && nested != null) throw ArgumentError('重复配置 $name');
    return direct ?? nested ?? fallback;
  }

  /// 最大历史条数。
  int get maxRecords =>
      _resolve(_records, storage.maxRecords, 200, 'maxRecords');

  /// 正文预览字节上限。
  int get maxBodySize =>
      _resolve(_body, storage.maxBodySize, 256 * 1024, 'maxBodySize');

  /// 历史内容字节上限。
  int get maxHistoryBytes => _resolve(
    _history,
    storage.maxHistoryBytes,
    20 * 1024 * 1024,
    'maxHistoryBytes',
  );

  /// 慢请求阈值。
  Duration get slowRequestThreshold => _resolve(
    _slow,
    capture.slowRequestThreshold,
    const Duration(seconds: 3),
    'slowRequestThreshold',
  );

  /// 记录的过期期限。
  Duration get pendingTimeout => _resolve(
    _pending,
    capture.pendingTimeout,
    const Duration(minutes: 5),
    'pendingTimeout',
  );

  /// 是否显示浮动按钮。
  bool get showFloatingButton =>
      _resolve(_show, overlay.showFloatingButton, true, 'showFloatingButton');

  /// 是否允许模拟。
  bool get enableMock => _resolve(_mock, mock.enableMock, true, 'enableMock');

  /// 是否允许改写。
  bool get enableRewrite =>
      _resolve(_rewrite, mock.enableRewrite, true, 'enableRewrite');

  /// 是否采用仅限本地的决策策略。
  bool get strictMock =>
      _resolve(_strict, mock.strictMock, false, 'strictMock');

  /// 同步发现冲突和无效预算，避免实例部分初始化。
  void validate() {
    if (maxRecords < 0 ||
        maxBodySize < 0 ||
        maxHistoryBytes < 0 ||
        slowRequestThreshold.isNegative ||
        pendingTimeout <= Duration.zero ||
        mock.maxRules < 0 ||
        mock.maxBytes < 0) {
      throw ArgumentError('容量和慢请求阈值不能为负，记录期限必须为正');
    }
    // 读取所有开关，使分组与顶层的重复配置在启动时即报错。
    showFloatingButton;
    enableMock;
    enableRewrite;
    strictMock;
  }
}
