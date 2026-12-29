import 'dart:convert';
import 'dart:io';

/// 生产构建只接受固定目标和显式参数，阻止内测开关通过脚本进入产物。
Future<void> main(List<String> args) async {
  if (args.isEmpty || !const {'apk', 'appbundle', 'ios'}.contains(args.first)) {
    stderr.writeln('用法：dart run tool/build_production.dart apk|appbundle|ios');
    exitCode = 64;
    return;
  }
  if (!productionAllowed(args, Platform.environment)) {
    stderr.writeln('生产构建拒绝 NET_CORGI_INTERNAL 或未审核的编译参数');
    exitCode = 64;
    return;
  }
  final build = await Process.start(
    'flutter',
    [
      'build',
      args.first,
      '--release',
      ...args.skip(1),
      '--dart-define=NET_CORGI_INTERNAL=false',
    ],
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  exitCode = await build.exitCode;
}

/// 审核常规参数以及构建工具转交的逗号分隔 Base64 编译选项。
bool productionAllowed(List<String> args, Map<String, String> env) {
  if (env.containsKey('NET_CORGI_INTERNAL')) return false;
  for (final entry in (env['DART_DEFINES'] ?? '').split(',')) {
    if (entry.isEmpty) continue;
    try {
      if (utf8.decode(base64.decode(entry)).startsWith('NET_CORGI_INTERNAL=')) {
        return false;
      }
    } on FormatException {
      return false;
    }
  }
  // 本示例没有其他业务编译变量，显式列出生产任务允许的选项。
  return args
      .skip(1)
      .every(const {'--no-codesign', '--split-per-abi'}.contains);
}
