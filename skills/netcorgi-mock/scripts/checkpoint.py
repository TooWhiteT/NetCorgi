"""只保留纯生成定义的摘要，用本地、候选各自的摘要执行三方比较。"""

import hashlib
import json
from pathlib import Path

from common import Problem, encode, parse, require


def digest(value):
    """对象键顺序不参与版本比较，数组顺序及数字类型保持不变。"""
    raw = json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)
    return hashlib.sha256(raw.encode()).hexdigest()


def location(path):
    """只在本地计算位置摘要，不向报告输出用户路径。"""
    return digest(str(path.resolve()))


def address(match):
    """与 Dart v1 对齐大小写和有效端口，精确保留编码路径、客户端与查询数组。"""
    scope = dict(match)
    scope["method"] = scope["method"].upper()
    scheme = scope["scheme"] = scope["scheme"].lower()
    scope.setdefault("port", 443 if scheme == "https" else 80)
    host = scope["host"].lower()
    if ":" in host and host.startswith("[") and host.endswith("]"):
        host = host[1:-1]
    scope["host"] = host
    return scope


def definition(row):
    """比较已校验的匹配条件，保持其他字段的语义差异。"""
    return digest({**row, "match": address(row["match"])}) if row else None


def checkpoint(raw, target, plan, candidate, bindings, inputs):
    """核对目标与模块归属，更新本轮覆盖的键。快照不包含请求、响应和文件路径。"""
    owner = location(target)
    previous = {}
    if raw is not None:
        try:
            saved = parse(raw)
        except Problem:
            raise Problem("invalid_file") from None
        require(isinstance(saved, dict) and saved.get("format") == "netcorgi.baseline.v1",
                "untrusted_baseline")
        checksum = saved.pop("checksum", None)
        require(checksum == digest(saved) and saved.get("target") == owner,
                "untrusted_baseline")
        previous = saved["entries"]
    entries = dict(previous)
    before = {}
    for row in candidate["rules"]:
        key = row["key"]
        op = bindings[key][0]
        scope = digest([candidate["source"], plan.get("apikit"), op["key"], op.get("api_id")])
        token = digest(key)
        if token in previous:
            require(previous[token]["scope"] == scope, "baseline_scope_changed")
            before[key] = previous[token]["value"]
        entries[token] = {"scope": scope, "value": definition(row), "inputs": inputs}
    require(len(entries) <= 1000, "baseline_limit")
    result = {"format": "netcorgi.baseline.v1", "target": owner, "entries": entries}
    return before, encode({**result, "checksum": digest(result)})


def tool_version(path):
    """绑定助手、校验入口及随附 Schema 的文件内容，不将可执行文件整个读入内存。"""
    root = Path(__file__).resolve().parent
    paths = [*sorted(root.glob("*.py")), root.parent / "references/netcorgi.mock.v1.schema.json",
             path]
    if path.suffix == ".dart":
        lib = path.resolve().parent.parent / "lib"
        if path.name == "netcorgi_validate.dart" and lib.is_dir():
            paths.extend(sorted(lib.rglob("*.dart")))
    result = hashlib.sha256()
    for file in paths:
        with file.open("rb") as stream:
            stamp = hashlib.sha256()
            while block := stream.read(65536):
                stamp.update(block)
            result.update(stamp.digest())
    return result.hexdigest()
