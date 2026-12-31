"""按所选操作检查请求参数，类型转换仅服务于检查，不改变最终匹配条件。"""

import math
import re

from common import Problem, require
from contracts import Contract
from sources import resolve


def _scalar(root, spec, raw):
    """按 JSON 标量语法解释 URI 参数，禁止隐式修正、浮点溢出和空串补零。"""
    schema, _ = resolve(root, spec)
    kind = schema.get("type")
    if isinstance(kind, list):
        choices = [v for v in kind if v != "null"]
        require(len(choices) == 1, "unsupported_parameter")
        kind = choices[0]
    require(isinstance(raw, str), "invalid_parameter")
    if kind == "string":
        return raw
    if kind == "boolean":
        require(raw in ("true", "false"), "invalid_parameter")
        return raw == "true"
    if kind == "integer":
        require(re.fullmatch(r"-?(?:0|[1-9][0-9]*)", raw), "invalid_parameter")
        return int(raw)
    if kind == "number":
        require(re.fullmatch(r"-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?", raw),
                "invalid_parameter")
        value = float(raw)
        require(math.isfinite(value), "invalid_parameter")
        return value
    raise Problem("unsupported_parameter")


def _check(root, param, values):
    """支持简单路径、单值查询与展开数组，其他编码必须显式报告。"""
    query = param["in"] == "query"
    require(isinstance(values, list) and values, "invalid_parameter")
    if "swagger" in root:
        schema = {k: v for k, v in param.items() if k not in
                  ("name", "in", "required", "collectionFormat", "allowEmptyValue")}
        expanded = param.get("collectionFormat") == "multi"
    else:
        style = "form" if query else "simple"
        require(param.get("style", style) == style and "schema" in param
                and "content" not in param, "unsupported_parameter")
        schema, _ = resolve(root, param["schema"])
        expanded = param.get("explode", True) is True
    if schema.get("type") == "array":
        require(query and expanded and "items" in schema, "unsupported_parameter")
        value = [_scalar(root, schema["items"], v) for v in values]
    else:
        require(len(values) == 1, "repeated_parameter")
        value = _scalar(root, schema, values[0])
    Contract(root, schema, None).check(value)


def parameters(spec, op, base):
    """同层按位置和名称去重，操作级声明覆盖路径级声明，包括本地引用。"""
    api, group, operation, _ = spec
    merged = {}
    for layer in (group, operation):
        seen = set()
        for item in layer.get("parameters", []):
            param, _ = resolve(api, item)
            ident = param["in"], param["name"]
            require(ident not in seen, "ambiguous_parameter")
            seen.add(ident)
            merged[ident] = param
    for (where, name), param in merged.items():
        if where not in ("query", "path"):
            continue
        try:
            if where == "path":
                require("{" + name + "}" in op["path"], "invalid_path_parameter")
                if op.get("kind") == "detail" and name == op.get("param", "id"):
                    values = [base.rsplit(".", 1)[1]]
                else:
                    require(name in op.get("params", {}), "unresolved_path")
                    values = [str(op["params"][name])]
            else:
                query = op.get("query", {})
                if name not in query:
                    require(not param.get("required"), "missing_query")
                    continue
                values = query[name]
            _check(api, param, values)
        except Problem as error:
            error.issue["location"] = where
            raise
