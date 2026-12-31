"""只消费显式输入的本地文档或只读工具返回，不发现文件、不发网络请求。"""

import re
from urllib.parse import quote, urlsplit

from common import parse, read, require


def _markdown(text):
    """读取方法路径标题下的状态、媒体类型和 JSON 示例或结构块。"""
    paths = {}
    endpoint = None
    response = None
    block = None
    for line in text.splitlines():
        if block is not None:
            if line.strip() == '```':
                if kind in ("json", "json-schema") and response is not None:
                    field = "schema" if kind == "json-schema" else "example"
                    require(field not in response, "ambiguous_response")
                    response[field] = parse("\n".join(block))
                block = None
            else:
                block.append(line)
            continue
        if line.startswith('```'):
            block = []
            kind = line[3:].strip().lower()
            continue
        operation = re.fullmatch(r"##\s+([A-Z]+)\s+(/\S+)\s*", line)
        header = re.fullmatch(r"###\s+(\d{3})\s+(application/\S+)\s*", line)
        if operation:
            method, path = operation.groups()
            current = paths.setdefault(path, {})
            require(method.lower() not in current, "ambiguous_operation")
            endpoint = current[method.lower()] = {"responses": {}}
            response = None
        elif endpoint and header:
            code, media = header.groups()
            content = endpoint["responses"].setdefault(code, {"content": {}})["content"]
            require(media not in content, "ambiguous_response")
            response = content[media] = {}
        elif line.startswith("#"):
            response = None
            if not line.startswith("###"):
                endpoint = None
    require(block is None and paths, "unreadable_markdown")
    return {"openapi": "3.0.3", "paths": paths}


def _apikit(doc, scope, issues):
    """检查连续分页、项目与分支证据。只对已检索到的标识使用详情。"""
    project = scope.get("project_id")
    branch = scope.get("branch_name")
    require(project and doc.get("project_id") == project, "project_mismatch")
    # 明确选择的基线用 null 表示，缺字段则代表分支未知。
    require("branch_name" in scope and "branch_name" in doc and doc["branch_name"] == branch
            and (branch is None or isinstance(branch, str) and branch.strip()),
            "branch_unverified")
    seen = {}
    complete = False
    count = 0
    for number, page in enumerate(doc["pages"], 1):
        if (number > 100 or page.get("success") is not True or page.get("page") != number
                or not isinstance(page.get("items"), list) or complete):
            issues.append({"code": "page_incomplete", "page": number})
            break
        previous = len(seen)
        for item in page["items"]:
            count += 1
            require(count <= 10000, "source_limit")
            ident = (item.get("project_id"), item.get("api_id"))
            require(ident[0] == project and type(ident[1]) is int, "project_mismatch")
            match = (item["method"].upper(), item["path"])
            require(seen.setdefault(ident, match) == match, "ambiguous_operation")
        complete = page.get("has_more") is False
        if ((not complete and (page.get("has_more") is not True or not page["items"]))
                or (page["items"] and previous == len(seen))):
            issues.append({"code": "page_incomplete", "page": number})
            break
    if not complete and not issues:
        issues.append({"code": "page_incomplete", "page": len(doc["pages"]) + 1})
    if "total" in doc and doc["total"] != len(seen):
        issues.append({"code": "scope_incomplete"})
    details = {}
    for detail in doc["details"]:
        ident = (detail.get("project_id"), detail.get("api_id"))
        if ident in seen:
            require(ident not in details, "ambiguous_detail")
            details[ident] = detail
    for index, (ident, match) in enumerate(seen.items()):
        detail = details.get(ident)
        if not detail or detail.get("success") is not True:
            issues.append({"code": "detail_unavailable", "index": index})
        elif "branch_name" not in detail or detail["branch_name"] != branch:
            issues.append({"code": "branch_unverified", "index": index})
        else:
            yield detail["data"], match, ident[1]


def load_source(path, plan, issues, raw=None):
    """按用户选择的来源建立方法和路径索引，不按展示名称配对。"""
    if raw is None:
        raw = read(path, 8 * 1024 * 1024)
    markdown = path.suffix.lower() in (".md", ".markdown")
    doc = _markdown(raw.decode("utf-8")) if markdown else parse(raw)
    if "apikit" in plan:
        source = "apikit"
        documents = _apikit(doc, plan["apikit"], issues)
    else:
        source = "markdown" if markdown else "openapi"
        documents = [(doc, None, None)]
    operations = {}
    for api, expected, ident in documents:
        require(str(api.get("openapi", "")).startswith("3.") or api.get("swagger") == "2.0",
                "unsupported_document")
        found = False
        for path_key, group in api["paths"].items():
            for method in ("get", "post", "patch", "put", "delete", "options", "head", "trace"):
                key = (method.upper(), path_key)
                if method not in group or (expected and expected != key):
                    continue
                found = True
                require(key not in operations, "ambiguous_operation")
                operations[key] = (api, group, group[method], ident)
        if expected and not found:
            issues.append({"code": "detail_mismatch"})
    return source, operations


def resolve(root, node, chain=()):
    """只沿同一份 JSON 的本地指针解析，返回引用链供必填子字段防环。"""
    require(isinstance(node, dict), "unsupported_schema")
    while "$ref" in node:
        ref = node["$ref"]
        require(isinstance(ref, str) and ref.startswith("#/"), "external_ref")
        require(ref not in chain and len(chain) < 32, "cyclic_ref")
        require(not (node.keys() - {"$ref", "description", "summary"}), "ambiguous_ref")
        chain += (ref,)
        node = root
        for pointer in ref[2:].split("/"):
            key = pointer.replace("~1", "/").replace("~0", "~")
            require(isinstance(node, dict) and key in node, "missing_ref")
            node = node[key]
        require(isinstance(node, dict), "unsupported_schema")
    return node, chain


def target(plan, op):
    """使用确认的环境、客户端和前缀，不读取接口文档里的远程地址。"""
    base = urlsplit(plan.get("baseUrl", ""))
    client = plan.get("client")
    require(base.scheme in ("http", "https") and base.hostname and client
            and base.username is None and not base.query and not base.fragment,
            "missing_target")
    path = op["path"]
    require(path.startswith("/") and not path.startswith("//"), "invalid_path")
    # 地址参数由本地计划显式提供，按单个路径段编码，不能引入查询或额外路由。
    for name, value in op.get("params", {}).items():
        token = "{" + name + "}"
        require(token in path and type(value) in (int, str) and str(value) not in ("", ".", ".."),
                "invalid_path_parameter")
        path = path.replace(token, quote(str(value), safe=""))
    prefix = base.path.rstrip("/")
    if path != prefix and not path.startswith(prefix + "/"):
        path = prefix + path
    match = {"client": client, "method": op["method"].upper(), "scheme": base.scheme,
             "host": base.hostname, "port": base.port if base.port is not None else
             (443 if base.scheme == "https" else 80), "path": path}
    if "query" in op:
        match["query"] = op["query"]
    return match


def response(spec, op):
    """选定唯一的成功响应或显式状态，只接受能按现有条件区分的 JSON 契约。"""
    api, group, operation, ident = spec
    require("api_id" not in op or ident == op["api_id"], "detail_mismatch")
    require(not any(x.get("x-response-by") or x.get("dependsOn") for x in (group, operation, op)),
            "unsupported_selector")
    choices = operation["responses"]
    if "status" in op:
        code = str(op["status"])
    else:
        success = [k for k in choices if re.fullmatch("2[0-9]{2}", k)]
        require(len(success) == 1, "ambiguous_response")
        code = success[0]
    require(code in choices and re.fullmatch("[1-5][0-9]{2}", code), "missing_response")
    data, _ = resolve(api, choices[code])
    if "swagger" in api:
        produces = operation.get("produces", api.get("produces", []))
        content = {key: {"schema": data.get("schema"),
                         "example": data.get("examples", {}).get(key)}
                   for key in produces}
    else:
        content = data.get("content", {})
    media = [key for key in content if re.fullmatch(
        r"application/(?:[\w.+-]+\+)?json(?:\s*;\s*charset=utf-8)?", key, re.I)]
    selected = op.get("media")
    if selected:
        media = [key for key in media if key == selected]
    require(len(media) == 1, "ambiguous_media")
    value = content[media[0]]
    schema = value.get("schema")
    example = value.get("example", (schema or {}).get("example"))
    if "examples" in value:
        examples = value["examples"]
        require(len(examples) == 1, "ambiguous_example")
        example_node, _ = resolve(api, next(iter(examples.values())))
        require("externalValue" not in example_node, "external_ref")
        example = example_node["value"]
    return int(code), media[0], schema, example
