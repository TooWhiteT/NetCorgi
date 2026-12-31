"""从选定操作和合成实体生成可复现的候选，并对最终合并结果复核契约和引用。"""

import re

from checkpoint import address
from common import Problem, require, same
from contracts import Contract
from parameters import parameters
from sources import load_source, response, target


#: 能根据文档明确判定的输入错误，其他无法验证的情形单独标明。
VIOLATIONS = {"invalid_parameter", "repeated_parameter", "missing_query", "missing_dependency",
              "type_mismatch", "enum_mismatch", "const_mismatch", "number_bounds",
              "string_bounds", "array_bounds", "array_unique", "object_bounds",
              "missing_required", "unexpected_field"}


def _identity(item, op):
    """仅将明确指定的稳定测试 ID 用作单段路径与键后缀。"""
    value = item[op.get("id", "id")]
    require(type(value) in (int, str) and re.fullmatch("[a-z0-9_-]{1,64}", str(value)),
            "invalid_entity_id")
    return str(value)


def _wrap(op, body):
    """按已确认的封装字段添加合成业务数据，不插入说明文字。"""
    if "wrap" in op:
        return {**op.get("fields", {}), op["wrap"]: body}
    return body


def _bodies(plan, op, match):
    """从同一组实体构造分页列表、实例化详情，或使用显式合成的单个响应。"""
    kind = op.get("kind", "single")
    if kind == "single":
        yield op["key"], match, op.get("body", {})
        return
    rows = plan["entities"][op["entity"]]
    require(isinstance(rows, list) and 0 < len(rows) <= 100, "invalid_entities")
    ids = [_identity(row, op) for row in rows]
    require(len(set(ids)) == len(ids), "duplicate_entity")
    if kind == "list":
        body = {op.get("items", "items"): rows, op.get("total", "total"): len(rows)}
        yield op["key"], match, _wrap(op, body)
    elif kind == "detail":
        token = "{" + op.get("param", "id") + "}"
        require(match["path"].count(token) == 1, "missing_path_parameter")
        for ident, row in zip(ids, rows):
            path = match["path"].replace(token, ident)
            yield op["key"] + "." + ident, {**match, "path": path}, _wrap(op, row)
    else:
        raise Problem("unsupported_mapping")


def _rules(plan, op, spec):
    """每个操作的正常、空态和网络异常变体共用地址。只开启成功响应。"""
    match = target(plan, op)
    status, media, schema, example = response(spec, op)
    contract = Contract(spec[0], schema, example)
    variants = op.get("alternates", [])
    require(isinstance(variants, list) and len(variants) == len(set(variants))
            and set(variants) <= {"empty", "timeout", "connection"}, "unsupported_variant")
    for base, address, body in _bodies(plan, op, match):
        require("{" not in address["path"] and "}" not in address["path"], "unresolved_path")
        parameters(spec, op, base)
        primary = "success" if 200 <= status < 300 else "failure"
        for scene in [primary, *variants]:
            if scene in ("timeout", "connection"):
                action = {"type": "mockError", "error": scene}
            else:
                value = body
                if scene == "empty":
                    require(op.get("kind") == "list", "unsupported_empty")
                    value = _wrap(op, {op.get("items", "items"): [], op.get("total", "total"): 0})
                action = {"type": "mock", "statusCode": status, "contentType": media,
                          "body": contract.check(value, fill=True)}
            label = {"success": "正常", "failure": "失败", "empty": "空列表",
                     "timeout": "超时", "connection": "连接失败"}[scene]
            key = base + "." + scene
            suffix = " " + base.split(".")[-1] if op.get("kind") == "detail" else ""
            rule = {"key": key, "name": op["name"] + suffix + " · " + label,
                    "scenario": scene, "enabled": scene == "success",
                    "priority": 0 if scene == "success" else 10, "match": address,
                    "action": action}
            yield rule, contract


def generate(plan, path, report, raw=None):
    """针对已声明范围列出所有未覆盖项。任一读取或契约问题阻止整批落盘。"""
    issues = report["issues"]
    source, specs = load_source(path, plan, issues, raw)
    normal, alternates, bindings = [], [], {}
    selected = plan["operations"]
    require(len(selected) <= 100, "batch_capacity")
    report.update(source=source, operations=len(selected), discovered=len(specs), coverage=[])
    for index, op in enumerate(selected):
        try:
            key = (op["method"].upper(), op["path"])
            require(key in specs, "missing_operation")
            entries = list(_rules(plan, op, specs[key]))
            require(len(bindings) + len(entries) <= 100, "batch_capacity")
            keys = {rule["key"] for rule, _ in entries}
            require(len(keys) == len(entries) and keys.isdisjoint(bindings), "duplicate_key")
            for rule, contract in entries:
                bindings[rule["key"]] = (op, rule, contract)
                if op.get("emit", True):
                    (normal if rule["enabled"] else alternates).append(rule)
            report["coverage"].append({"index": index, "rules": len(entries),
                                       "inferredShape": contract.inferred,
                                       "filledFields": contract.defaults})
        except Problem as problem:
            issues.append({"index": index, **problem.issue})
    rules = normal + alternates
    report["candidateRules"] = len(rules)
    if issues or not bindings:
        if any(item["code"] in VIOLATIONS for item in issues):
            report["contract"] = "failed"
        raise Problem("partial_coverage" if issues else "no_rules")
    return {"format": "netcorgi.mock", "version": 1, "source": source,
            "name": plan["name"], "rules": rules}, bindings


def review(files, bindings, report):
    """校验实际交付的规则，按模块关联列表和详情，包括分散在其他文件中的操作。"""
    actual = {r["key"]: r for file in files for r in file["rules"]}
    related = []
    report["contract"] = "failed"
    for index, (key, (op, expected, contract)) in enumerate(bindings.items()):
        require(key in actual, "missing_rule", index=index)
        rule = actual[key]
        action = rule["action"]
        desired = expected["action"]
        require(same(address(rule["match"]), address(expected["match"])),
                "scope_mismatch", index=index)
        require(action["type"] == desired["type"], "action_mismatch", index=index)
        if action["type"] == "mockError":
            require(action["error"] == desired["error"], "action_mismatch", index=index)
            continue
        require(action["statusCode"] == desired["statusCode"] and
                action.get("contentType", "application/json") == desired["contentType"],
                "response_mismatch", index=index)
        body = action["body"]
        try:
            contract.check(body)
        except Problem as error:
            error.issue.update(index=index, location="response")
            if error.issue["code"] not in VIOLATIONS:
                report["contract"] = "incomplete"
            raise
        if op.get("kind") in ("list", "detail"):
            related.append((op, key, expected, body))
    report["contract"] = "passed"
    report["business"] = "failed"
    report["business"] = _relationships(related)


def _relationships(related):
    """与文档类型检查分开验证实体集合、列表总数和详情的共同字段。"""
    lists, details = {}, {}
    required_details = set()
    for op, key, expected, body in related:
        data = body[op["wrap"]] if "wrap" in op else body
        entity = op["entity"]
        if op["kind"] == "list":
            rows = data[op.get("items", "items")]
            require(data[op.get("total", "total")] == len(rows), "total_mismatch")
            if expected["scenario"] == "empty":
                require(not rows, "nonempty_variant")
                continue
            ids = [_identity(row, op) for row in rows]
            require(len(set(ids)) == len(ids), "duplicate_entity")
            planned = expected["action"]["body"]
            if "wrap" in op:
                planned = planned[op["wrap"]]
            require(set(ids) == {_identity(row, op) for row in planned[op.get("items", "items")]},
                    "list_id_mismatch")
            for ident, row in zip(ids, rows):
                pair = (entity, ident)
                require(same(lists.setdefault(pair, row), row), "entity_mismatch")
        else:
            required_details.add(entity)
            ident = _identity(data, op)
            require(ident == key.split(".")[-2], "detail_id_mismatch")
            pair = (entity, ident)
            require(same(details.setdefault(pair, data), data), "entity_mismatch")
    checked = False
    for pair, row in lists.items():
        if pair[0] in required_details:
            require(pair in details, "missing_detail")
            detail = details[pair]
            require(all(same(detail[k], row[k]) for k in row.keys() & detail.keys()),
                    "entity_mismatch")
            checked = True
    return "passed" if checked else "not_applicable"
