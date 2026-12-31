import 'package:net_corgi_core/net_corgi_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// 多数用例使用的请求地址。
final productsUri = Uri.https('api.example.test', '/products');

/// 建立不带请求正文的合成商品请求。
final productRequest = NetRequest(
  client: 'API',
  method: 'GET',
  uri: productsUri,
);

/// 明确选中一条差异，开关使用默认策略。
const choose = MockImportChoice(selected: true);

/// 明确要求开启新增规则，用于处理重叠选择。
const turnOn = MockImportChoice(selected: true, enabled: true);

/// 取消勾选，不修改已存在的规则。
const omit = MockImportChoice(selected: false);

/// 构造一条可独立调整的合成输入。
JsonObject entry(
  String key, {
  bool enabled = true,
  String path = '/products',
  Object? body = 1,
  int priority = 0,
  int? times,
  String? scenario,
  JsonObject match = const {},
  int delay = 0,
}) =>
    (sample(
                  rule: {
                    'key': key,
                    'enabled': enabled,
                    'times': ?times,
                    'priority': priority,
                    'scenario': ?scenario,
                  },
                  match: {'path': path, ...match},
                  action: {'body': body, 'delayMs': delay},
                )['rules']
                as List)
            .single
        as JsonObject;

/// 使用公共解码入口验证文件，避免手工绕开格式和隐私检查。
MockDocument batch(List<JsonObject> entries) =>
    readSample(sample(document: {'rules': entries}));

/// 明确建立并应用一份新计划。
MockImportResult install(RuleBook book, List<JsonObject> entries) =>
    book.applyMockImport(book.previewMockImport(batch(entries)));

/// 验证计划的异常类别，避免异常文字变化影响测试。
Matcher planError(String code) =>
    throwsA(isA<MockPlanException>().having((e) => e.code, '错误码', code));

/// 对照实际执行并结束请求，防止测试留下计时器。
Future<NetOutcome> resolve(NetCorgiEngine engine) async {
  final attempt = engine.start(productRequest);
  expect(attempt.local, isTrue);
  final outcome = await attempt.resolveLocal();
  attempt.finish(response: outcome.response, error: outcome.error);
  return outcome;
}
