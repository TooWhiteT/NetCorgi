part of '../rules/rules.dart';

/// 通过整份校验的不可变文档，不含运行时开关、已用次数或存档序号。
final class MockDocument {
  /// 保存展示信息并按原文件顺序冻结已校验的 [rules]。
  MockDocument._(this.name, this.source, List<MockRuleDraft> rules)
    : rules = List.unmodifiable(rules);

  /// 在解析大文件的后台任务中预先计量冻结字段，避免首次选择时重复编码。
  void prepareStorage() {
    for (final draft in rules) {
      final rule = draft.definition;
      rule._facts.encodedBytes(rule, 2);
    }
  }

  /// 文件展示名，不用作磁盘路径。
  final String name;

  /// 可选的生成来源，只用于展示。
  final String? source;

  /// 原文件中的规则顺序。
  final List<MockRuleDraft> rules;
}

/// 尚未注册的规则及其交换信息。读取草稿不会改变规则表。
final class MockRuleDraft {
  /// 关联文件中的稳定键、场景标签和未注册的规则定义。
  const MockRuleDraft._(this.key, this.scenario, this.definition);

  /// 跨文件的稳定键，在同一份文档中唯一。
  final String key;

  /// 不参与匹配的场景标签。
  final String? scenario;

  /// 文件建议的新建开关，缺省为关闭。
  bool get enabled => definition.enabled;

  /// 尚无本地 ID 的条件、动作和初始开关。
  final Rule definition;
}

/// 只读写 Mock 交换文件，不启动引擎、不发送请求，也不写入存储。
final class MockExchange {
  /// 读取和输出均按 [privacy] 校验，默认使用核心的敏感字段策略。
  const MockExchange({this.privacy = const PrivacyConfig()});

  /// 本次交换的隐私策略。
  final PrivacyConfig privacy;

  /// 普通列表允许无范围限制的手建项。存在范围策略时，无法判定的项一律隐藏。
  bool canDisplay(Rule rule) {
    final issue = _privacyIssue(rule, privacy, '');
    if (issue != null &&
        (issue.code != 'incomplete_target' ||
            privacy.allowPath != null ||
            privacy.hosts != null ||
            privacy.clients != null ||
            rule.body != null &&
                rule.scheme == null &&
                !privacy.bodySchemes.contains(''))) {
      return false;
    }
    if (rule.kind == RuleKind.rewrite) {
      return _canStore(rule, privacy) &&
          privacy.captureBodies &&
          privacy.bodySchemes.contains(rule.scheme ?? '');
    }
    return true;
  }

  /// 文件类型标记，与内部规则存档分开。
  static const format = 'netcorgi.mock';

  /// 支持的交换格式版本。
  static const version = 1;

  /// 单份输入和输出允许的最大 UTF-8 字节数。
  static const maxBytes = 4 * 1024 * 1024;

  /// 可复制到剪贴板的最大 UTF-8 字节数，独立于文件上限。
  static const maxClipboardBytes = 256 * 1024;

  /// 单份文档的最大规则数，独立于运行中实例的容量。
  static const maxRules = 100;

  /// 根节点深度为零，包含正文的所有嵌套值共同受限。
  static const maxDepth = 64;

  /// 单份文档的最大 JSON 值数量，不重复计算对象键。
  static const maxValues = 100000;

  /// 一次最多返回的错误明细数。
  static const maxIssues = 50;

  /// 从原始 UTF-8 [bytes] 读取，失败抛出 [MockExchangeException]，不返回部分文档。
  MockDocument decode(List<int> bytes) {
    try {
      return _validateDocument(_JsonReader.read(bytes), privacy);
    } on MockExchangeIssue catch (issue) {
      throw MockExchangeException._([issue]);
    }
  }

  /// 限量读取 [chunks]。超限时中止订阅，来源本身的读取错误交由调用方处理。
  Future<MockDocument> decodeStream(Stream<List<int>> chunks) async {
    final buffer = BytesBuilder();
    await for (final chunk in chunks) {
      _checkBytes(chunk, maxBytes - buffer.length);
      buffer.add(chunk);
    }
    return decode(buffer.takeBytes());
  }

  /// 以固定的字段顺序编码 [document]，只交付按当前策略回验通过的字节。
  ///
  /// 补全默认值后超限或策略收紧时抛出 [MockExchangeException]。
  Uint8List encode(MockDocument document) {
    final bytes = _encodeDocument(document);
    decode(bytes);
    return bytes;
  }

  /// 根据当前交换策略判断本机 [rule] 的可见范围，不会修改或执行它。
  MockRuleVisibility visibilityOf(Rule rule) => _visibility(rule, privacy);
}
