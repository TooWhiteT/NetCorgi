"""对所选响应执行有限的契约检查，示例只用于推断形状，不复制字段值。"""

import re

from common import require, same
from sources import resolve


def _kind(value):
    """区分布尔、整数和浮点，避免 Python 把布尔看成整数。"""
    return {dict: "object", list: "array", str: "string", int: "integer",
            float: "number", bool: "boolean", type(None): "null"}[type(value)]


def infer(example, depth=0):
    """无结构定义时仅从同构示例推断类型，空数组不臆测元素结构。"""
    require(depth <= 48, "schema_limit")
    kind = _kind(example)
    result = {"type": kind}
    if kind == "object":
        result["properties"] = {k: infer(v, depth + 1) for k, v in example.items()}
        result["required"] = list(example)
    if kind == "array":
        require(example, "missing_item_schema")
        item = infer(example[0], depth + 1)
        require(all(infer(v, depth + 1) == item for v in example[1:]), "ambiguous_example")
        result["items"] = item
    return result


def _private(key):
    """拒绝必填凭据与常见个人信息，核心仍会按 v1 再次过滤。"""
    name = re.sub(r"[-_ .]", "", key.lower())
    return re.search(r"authorization|cookie|token|secret|apikey|password|passwd|"
                     r"credential|sessionid|bearer|signature|phone|mobile|email|"
                     r"idcard|passport|realname|身份证|手机号|邮箱|真实姓名", name)


#: 区分必填字段缺失和显式的 JSON 空值。
_MISSING = object()


class Contract:
    """保存一条操作的响应依据，控制引用展开深度和节点总数。"""

    def __init__(self, root, schema, example):
        """示例与明确结构不一致时停止，不使用示例值填充输出。"""
        require(schema is not None or example is not None, "missing_schema")
        #: 当前唯一允许的引用根。
        self.root = root
        #: 直接声明或经合成示例推断的响应结构。
        self.schema = schema if schema is not None else infer(example)
        #: 标记是否缺少明确结构声明。
        self.inferred = schema is None
        #: 当前操作所有变体共享的结构遍历预算。
        self.remaining = 100000
        #: 已填入的固定合成值数量。
        self.defaults = 0
        if example is not None and schema is not None:
            self.check(example, private=False)

    def check(self, value, *, fill=False, private=True):
        """校验完整响应。仅在生成时允许给缺少的必需字段填合成值。"""
        return self._visit(self.schema, value, (), 0, fill, private)

    def _inspect_extra(self, value, depth):
        """文档允许自由添加的对象仍须检查嵌套敏感键，并共用当前操作的遍历上限。"""
        self.remaining -= 1
        require(self.remaining >= 0 and depth <= 48, "schema_limit")
        if isinstance(value, dict):
            for key, item in value.items():
                require(not _private(key), "sensitive_field")
                self._inspect_extra(item, depth + 1)
        elif isinstance(value, list):
            for item in value:
                self._inspect_extra(item, depth + 1)

    def _visit(self, spec, value, chain, depth, fill, private):
        """只遍历存在或必填的字段，必填环、外部引用和未决分支均不可猜测。"""
        self.remaining -= 1
        require(self.remaining >= 0 and depth <= 48, "schema_limit")
        node, chain = resolve(self.root, spec, chain)
        allowed = {"type", "properties", "additionalProperties", "required", "items",
                   "enum", "minimum", "maximum", "uniqueItems", "nullable",
                   "minProperties", "maxProperties", "minItems", "maxItems",
                   "minLength", "maxLength", "title", "description", "example",
                   "examples", "deprecated", "default", "readOnly", "writeOnly",
                   "externalDocs", "xml", "$comment"}
        if str(self.root.get("openapi", "")).startswith("3.1."):
            allowed.update({"const", "dependentRequired"})
            require("nullable" not in node, "unsupported_schema")
        require(all(k in allowed or k.startswith("x-") for k in node),
                "unsupported_schema")
        kind = node.get("type", "object" if "properties" in node else None)
        nullable = node.get("nullable", False)
        if isinstance(kind, list):
            nullable = "null" in kind
            kinds = [k for k in kind if k != "null"]
            require(len(kinds) == 1, "ambiguous_schema")
            kind = kinds[0]
        if value is _MISSING:
            require(fill, "missing_required")
            require("enum" not in node and "const" not in node and "format" not in node,
                    "needs_synthetic_value")
            value = {"object": {}, "array": [], "integer": 1, "number": 1.0,
                     "string": "sample", "boolean": False, "null": None}.get(kind, _MISSING)
            self.defaults += 1
        require(value is not _MISSING, "missing_type")
        if "enum" in node:
            require(any(same(value, option) for option in node["enum"]), "enum_mismatch")
        if "const" in node:
            require(same(value, node["const"]), "const_mismatch")
        if value is None and nullable:
            return value
        actual = _kind(value)
        require(actual == kind or (actual == "integer" and kind == "number"), "type_mismatch")
        if actual == "object":
            properties = node.get("properties", {})
            result = {}
            for key in dict.fromkeys([*value, *node.get("required", [])]):
                require(not private or not _private(key), "sensitive_field")
                if key not in properties:
                    extra = node.get("additionalProperties", True)
                    require(extra is not False and key in value, "unexpected_field")
                    if extra is True:
                        if private:
                            self._inspect_extra(value[key], depth + 1)
                        result[key] = value[key]
                        continue
                    child = extra
                else:
                    child = properties[key]
                result[key] = self._visit(child, value.get(key, _MISSING), chain,
                                          depth + 1, fill, private)
            dependencies = node.get("dependentRequired", {})
            require(isinstance(dependencies, dict), "unsupported_schema")
            for key, required in dependencies.items():
                require(isinstance(required, list) and all(isinstance(k, str) for k in required),
                        "unsupported_schema")
                require(key not in result or all(k in result for k in required),
                        "missing_dependency")
            require(node.get("minProperties", 0) <= len(result) <= node.get("maxProperties", 100000),
                    "object_bounds")
            return result
        if actual == "array":
            require(node.get("minItems", 0) <= len(value) <= node.get("maxItems", 100000),
                    "array_bounds")
            require("items" in node, "missing_item_schema")
            if node.get("uniqueItems"):
                require(len(value) <= 100 and not any(same(a, b) for i, a in enumerate(value)
                                                      for b in value[:i]), "array_unique")
            return [self._visit(node["items"], item, chain, depth + 1, fill, private)
                    for item in value]
        if actual == "string":
            require(node.get("minLength", 0) <= len(value) <= node.get("maxLength", 4194304),
                    "string_bounds")
        if actual in ("integer", "number"):
            require(node.get("minimum", value) <= value <= node.get("maximum", value),
                    "number_bounds")
        return value
