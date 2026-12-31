import 'dart:convert';
import 'dart:io';

import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

/// 共享样本在核心包内的位置。
const samples = 'test/fixtures/exchange';

/// 使用默认隐私策略的公开校验器。
const exchange = MockExchange();

/// 可供各用例独立修改的输入对象。
typedef JsonObject = Map<String, Object?>;

/// 读取原始文件，保留转义和重复键。
List<int> fixture(String name) => File('$samples/$name.json').readAsBytesSync();

/// 仅在构造测试输入时解析最小正例。
final _minimal = utf8.decode(fixture('minimal.netcorgi'));

/// 生成独立文件，支持向目标层级增加字段或替换字段。
JsonObject sample({
  JsonObject document = const {},
  JsonObject rule = const {},
  JsonObject match = const {},
  JsonObject action = const {},
}) {
  final root = jsonDecode(_minimal) as JsonObject;
  final first = (root['rules'] as List).single as JsonObject;
  (first['match'] as JsonObject).addAll(match);
  (first['action'] as JsonObject).addAll(action);
  first.addAll(rule);
  return root..addAll(document);
}

/// 生成多条规则，默认让各条的外部键不同。
List<JsonObject> rules(int count) => [
  for (var i = 0; i < count; i++)
    (sample(rule: {'key': 'item.$i'})['rules'] as List).single as JsonObject,
];

/// 将指定 JSON 片段直接放入正文，避免提前解码或修正非法输入。
List<int> withBody(String raw) =>
    utf8.encode(jsonEncode(sample()).replaceFirst('"body":[]', '"body":$raw'));

/// 使用原始 UTF-8 字节调用包的公共入口。
MockDocument readSample(JsonObject input, [MockExchange codec = exchange]) =>
    codec.decode(utf8.encode(jsonEncode(input)));

/// 确认失败只暴露受控的错误报告，并返回报告供检查。
MockExchangeException rejected(
  List<int> bytes,
  String code, {
  String? path,
  MockExchange codec = exchange,
}) {
  try {
    codec.decode(bytes);
  } on MockExchangeException catch (error) {
    expect(error.issues.first.code, code, reason: error.toString());
    if (path != null) expect(error.issues.first.path, path);
    return error;
  }
  fail('非法文件意外通过');
}

/// 对构造的协议对象断言首项错误及其字段位置。
MockExchangeException invalid(
  JsonObject input,
  String code, {
  String? path,
  MockExchange codec = exchange,
}) => rejected(utf8.encode(jsonEncode(input)), code, path: path, codec: codec);
