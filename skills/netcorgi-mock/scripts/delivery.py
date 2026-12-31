"""三方比较、权威校验工具交接与同目录原子写入。"""

import hashlib
import os
import subprocess
import tempfile
from pathlib import Path

from checkpoint import definition
from common import Problem, parse, read, require, same


def revision(raw):
    """返回只用于识别文件版本的内容指纹，新文件使用固定标记。"""
    return "absent" if raw is None else hashlib.sha256(raw).hexdigest()


def snapshot(path, limit=4 * 1024 * 1024):
    """拒绝符号链接，不跟随重定向覆盖其他目标。"""
    require(not path.is_symlink(), "unsafe_target")
    return read(path, limit) if path.exists() else None


def merge(current, baseline, candidate, report):
    """按稳定键对比旧生成版、本地文件和候选。新项追加，本地删除视作人工决定。"""
    proposed = candidate["rules"]
    require(proposed, "no_rules")
    diff = report["diff"] = {"add": [], "update": [], "keep": [], "conflict": []}
    if current is None:
        require(baseline is None, "target_changed")
        diff["add"] = list(range(len(proposed)))
        return candidate
    rows = list(current["rules"])
    positions = {row["key"]: i for i, row in enumerate(rows)}
    before = baseline or {}
    for index, new in enumerate(proposed):
        key = new["key"]
        base = before.get(key)
        pos = positions.get(key)
        local = None if pos is None else rows[pos]
        local_id, new_id = definition(local), definition(new)
        if local_id == new_id:
            continue
        if local is None and base is None:
            diff["add"].append(index)
            rows.append(new)
        elif base is None or (local_id != base and new_id != base):
            diff["conflict"].append(index)
        elif new_id == base:
            diff["keep"].append(index)
        else:
            diff["update"].append(index)
            rows[pos] = new
    if baseline is None:
        require(not diff["conflict"] and not diff["add"], "missing_baseline")
    require(not diff["conflict"], "manual_conflict")
    return {**current, "rules": rows}


def _invoke(command, args):
    """调用指定的本地程序，不向外转发 stderr、命令行或异常正文。"""
    try:
        result = subprocess.run([*command, *args], capture_output=True,
                                timeout=45, check=False)
        payload = parse(result.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired, Problem):
        raise Problem("validator_unavailable") from None
    require(isinstance(payload, dict) and payload.get("format") == "netcorgi.mock"
            and type(payload.get("version")) is int and payload["version"] == 1,
            "validator_incompatible")
    if result.returncode == 1 and payload.get("valid") is False:
        issues = payload.get("issues", [])
        require(issues, "validator_incompatible")
        raise Problem("invalid_file", fileIndex=payload.get("fileIndex", 0), issues=issues)
    require(result.returncode == 0,
            "validator_incompatible" if result.returncode == 64 else "validator_unavailable")
    return payload


def validator(path):
    """检查分发的 Schema、可用的仓库源文件和工具报告的交换版本。"""
    bundle = Path(__file__).resolve().parents[1] / "references/netcorgi.mock.v1.schema.json"
    require(bundle.is_file(), "schema_missing")
    schema = read(bundle)
    try:
        props = parse(schema)["properties"]
        require(props["format"]["const"] == "netcorgi.mock"
                and same(props["version"]["const"], 1), "schema_incompatible")
    except (Problem, KeyError, ValueError, TypeError, RecursionError):
        raise Problem("schema_incompatible") from None
    require(path.is_file(), "validator_unavailable")
    canonical = path.resolve().parents[1] / "schema" / bundle.name
    if path.suffix == ".dart" and canonical.is_file():
        require(schema == read(canonical), "schema_incompatible")
    command = (["dart"] if path.suffix == ".dart" else []) + [str(path.resolve())]
    _invoke(command, ["--version"])
    return command


def validate(command, inputs, *, batch=True):
    """校验确切的原始字节，不通过解码再编码修复非法输入。"""
    require(0 < len(inputs) <= 100, "batch_capacity")
    with tempfile.TemporaryDirectory(prefix="netcorgi-check-") as directory:
        paths = []
        for i, raw in enumerate(inputs):
            path = Path(directory) / f"{i}.json"
            path.write_bytes(raw)
            paths.append(str(path))
        result = _invoke(command, (["--batch"] if batch else []) + paths)
    require(result.get("valid") is True and type(result.get("ruleCount")) is int,
            "validator_incompatible")
    if batch:
        counts = result.get("fileRuleCounts")
        require(isinstance(counts, list) and len(counts) == len(inputs)
                and all(type(n) is int and 1 <= n <= 100 for n in counts)
                and sum(counts) == result["ruleCount"]
                and type(result.get("definitionBytes")) is int
                and type(result.get("enabledCount")) is int, "validator_incompatible")
    return result


def _stage(path, data):
    """在目标同目录准备已刷新的临时文件，异常时清理未完成的候选。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".netcorgi-",
                                     delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            return temporary
        except BaseException:
            temporary.unlink(missing_ok=True)
            raise


def _install(temporary, path, original):
    """新建使用排他链接，旧文件在复查版本后同目录替换。"""
    require(snapshot(path) == original, "target_changed")
    if original is None:
        try:
            os.link(temporary, path)
        except FileExistsError:
            raise Problem("target_changed") from None
    else:
        os.replace(temporary, path)


def publish(path, original, data, guards, *, base=None, check=None, report=None):
    """锁内核对所有输入。先交付目标，再登记基准，区分两次操作的结果。"""
    locked, staged = [], []
    files = [(path, original, data)]
    if base:
        files.append(base)
    try:
        for dest, old, new in sorted(files):
            dest.parent.mkdir(parents=True, exist_ok=True)
            lock = dest.with_name("." + dest.name + ".netcorgi-lock")
            try:
                lock.mkdir()
            except FileExistsError:
                raise Problem("target_busy") from None
            locked.append(lock)
            if old != new:
                staged.append((_stage(dest, new), dest))
        for other, previous in guards:
            require(snapshot(other, 8 * 1024 * 1024) == previous, "input_changed")
        if check:
            check()
        if base:
            require(snapshot(base[0]) == base[1], "input_changed")
        require(snapshot(path) == original, "target_changed")
        pending = {dest: temp for temp, dest in staged}
        if original != data:
            _install(pending[path], path, original)
            if report is not None:
                report.update(written=True, revision=revision(data))
        if base and base[1] != base[2]:
            try:
                require(snapshot(path) == data, "target_changed")
                _install(pending[base[0]], base[0], base[1])
            except (Problem, OSError):
                raise Problem("baseline_pending", candidate=revision(data)) from None
            if report is not None:
                report["baselineWritten"] = True
    finally:
        for temporary, _ in staged:
            temporary.unlink(missing_ok=True)
        for lock in reversed(locked):
            lock.rmdir()
