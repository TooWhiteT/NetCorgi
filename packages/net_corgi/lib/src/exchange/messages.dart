import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:net_corgi_core/net_corgi_core.dart';

import '../common/labels.dart';

/// 只显示协议位置和稳定诊断。平台错误、路径及底层异常消息不得进入界面。
String exchangeError(BuildContext context, Object error) {
  if (error is MockExchangeException && error.issues.isNotEmpty) {
    final issue = error.issues.first;
    final path = issue.path.isEmpty ? '/' : issue.path;
    final advice = context.nc(
      issue.message,
      'Check the indicated field and try again.',
    );
    return '${issue.code} · $path\n$advice';
  }
  final code = switch (error) {
    PlatformException e => e.code,
    MockPlanException e => e.code,
    _ => '',
  };
  return switch (code) {
    'clipboard_too_large' => context.nc(
      '超过剪贴板 256 KiB 上限，请改用文件。',
      'Over 256 KiB. Use a file instead.',
    ),
    'file_too_large' => context.nc(
      '文件超过 4 MiB，请拆分后重试。',
      'Split the file into parts under 4 MiB.',
    ),
    'empty_paste' => context.nc('剪贴板里没有文本。', 'No text on the clipboard.'),
    'stale_plan' => context.nc('规则已变化，请重新预览。', 'Rules changed. Review again.'),
    'too_many_rules' => context.nc(
      '最多导出 100 条，请减少选择。',
      'Select at most 100 rules.',
    ),
    _ => context.nc(
      '操作未完成，请检查文件或访问权限后重试。',
      'Could not complete the operation. Check file access and try again.',
    ),
  };
}

/// 已失效的预览不能继续查看或交付旧数据。
String expiredMessage(BuildContext context) => context.nc(
  '规则、使用次数或检查器已变化，请重新预览。',
  'Rules, usage or inspector changed. Review again.',
);

/// 显示每类实际操作的数量，竞争提示不重复计数。
String importCounts(
  BuildContext context,
  MockImportResult result,
) => context.nc(
  '新增 ${result.added} · 更新 ${result.updated} · 未变化 ${result.unchanged} · 跳过 ${result.skipped}',
  'Add ${result.added} · Update ${result.updated} · Unchanged ${result.unchanged} · Skip ${result.skipped}',
);
