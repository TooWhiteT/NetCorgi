import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../common/labels.dart';

/// 在用户触发复制时才通过 [readText] 生成脱敏文本，用本地化的 [label] 提示结果。
Future<void> copyInspectorText(
  BuildContext context,
  String label,
  String Function() readText,
) async {
  var copied = false;
  try {
    await Clipboard.setData(ClipboardData(text: readText()));
    copied = true;
  } catch (_) {
    // 序列化失败或平台拒绝访问时不回显错误对象或输入。
  }
  if (!context.mounted) return;
  showCopyFeedback(
    context,
    copied
        ? context.nc('已复制$label', '$label copied')
        : context.nc('复制失败', 'Copy failed'),
  );
}

/// 在当前页面短暂显示 [message]，独立嵌入且没有 Scaffold 时跳过提示。
void showCopyFeedback(BuildContext context, String message) {
  if (Scaffold.maybeOf(context) == null) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 1)),
  );
}
