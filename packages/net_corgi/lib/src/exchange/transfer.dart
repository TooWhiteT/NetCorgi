import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

/// 区分取消、已完成写入和系统只确认收到请求。
enum MockSaveStatus {
  /// 用户取消，未交付字节。
  cancelled,

  /// 系统已确认文件写入。
  saved,

  /// 已交给系统，无法确认最终存储状态。
  handedOff,
}

/// 可由宿主替换的用户主动文件和剪贴板操作。默认实现仅在 Debug 访问平台。
class MockTransfer {
  /// 无需在启动时连接平台或检查剪贴板。
  const MockTransfer();

  /// 原生侧在后台流式读取，超出 4 MiB 时直接停止。
  static const _channel = MethodChannel('dev.netcorgi/mock');

  /// 选择一个文件，取消时返回空值，不经字符串解码或 JSON 转换。
  Future<Uint8List?> pick() async {
    if (!kDebugMode) return null;
    return _channel.invokeMethod<Uint8List>('pick');
  }

  /// 只在用户主动粘贴时读取一次文本。
  Future<String?> paste() async =>
      kDebugMode ? (await Clipboard.getData(Clipboard.kTextPlain))?.text : null;

  /// 将已通过复核的字节复制为文本。
  Future<void> copy(Uint8List bytes) async {
    if (!kDebugMode || bytes.length > MockExchange.maxClipboardBytes) {
      throw StateError('当前不可复制');
    }
    await Clipboard.setData(ClipboardData(text: utf8.decode(bytes)));
  }

  /// 先选择保存位置，再同步调用一次 [produce] 取得最新字节。取消时不消费预览。
  ///
  /// 自定义实现也应在实际写入前调用 [produce]，异常时停止写入并释放目录授权。
  Future<MockSaveStatus> save(Uint8List Function() produce) async {
    if (!kDebugMode) return MockSaveStatus.cancelled;
    final token = await _channel.invokeMethod<String>('folder');
    if (token == null) return MockSaveStatus.cancelled;
    try {
      final bytes = produce();
      if (bytes.length > MockExchange.maxBytes) throw StateError('文件超限');
      final saved = await _channel.invokeMethod<bool>('write', {
        'token': token,
        'bytes': bytes,
      });
      if (saved == false) throw StateError('写入失败');
      return saved == true ? MockSaveStatus.saved : MockSaveStatus.handedOff;
    } catch (_) {
      // 取消、预览过期或通道失败时，不允许残留凭证阻塞下次操作。
      try {
        await _channel.invokeMethod<void>('discard', {'token': token});
      } catch (_) {
        // 已消费的凭证无需再次释放，保留最初的错误。
      }
      rethrow;
    }
  }
}

/// 文件与粘贴共享的字节边界。先按 UTF-16 长度排除明显超限的剪贴板文本。
Future<Uint8List?> readMockInput(
  MockTransfer transfer, {
  required bool paste,
}) async {
  if (!kDebugMode) return null;
  if (!paste) {
    final bytes = await transfer.pick();
    if (bytes != null && bytes.length > MockExchange.maxBytes) {
      throw PlatformException(code: 'file_too_large');
    }
    return bytes;
  }
  final text = await transfer.paste();
  if (text == null || text.isEmpty) {
    throw PlatformException(code: 'empty_paste');
  }
  if (text.length <= MockExchange.maxClipboardBytes) {
    final bytes = utf8.encode(text);
    if (bytes.length <= MockExchange.maxClipboardBytes) return bytes;
  }
  throw PlatformException(code: 'clipboard_too_large');
}
