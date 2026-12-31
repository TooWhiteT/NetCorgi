"""NetCorgi Mock v1 的离线生成、预览、更新和独立校验入口。"""

import argparse
import json
from pathlib import Path

from checkpoint import checkpoint, digest, location, tool_version
from common import Problem, encode, parse, require, same
from delivery import merge, publish, revision, snapshot, validate, validator
from generate import generate, review


def arguments(argv=None):
    """分离只读校验和显式写入。文档内容无法指定工具、目标或其他文件。"""
    cli = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    cli.add_argument("--validator", type=Path,
                     default=Path("packages/net_corgi_core/bin/netcorgi_validate.dart"))
    modes = cli.add_subparsers(dest="mode", required=True)
    create = modes.add_parser("generate", allow_abbrev=False)
    check = modes.add_parser("validate", allow_abbrev=False)
    for parser in [create, check]:
        parser.add_argument("--plan", type=Path, required=parser is create)
        parser.add_argument("--source", type=Path, required=parser is create)
    create.add_argument("--target", type=Path, required=True)
    create.add_argument("--base", type=Path)
    create.add_argument("--with", dest="others", type=Path, action="append", default=[])
    create.add_argument("--expect")
    create.add_argument("--confirm")
    create.add_argument("--write", action="store_true")
    check.add_argument("files", nargs="+", type=Path)
    return cli.parse_args(argv)


def _inputs(paths):
    """限制并行保留的输入总量，避免大量填充空白的文件耗尽内存。"""
    require(len(paths) <= 100, "batch_capacity")
    result = []
    total = 0
    for path in paths:
        raw = snapshot(path)
        require(raw is not None, "file_unavailable")
        total += len(raw)
        require(total <= 16 * 1024 * 1024, "batch_input_limit")
        result.append((path, raw))
    return result


def _run(args, report):
    """先读取目标快照，再核对数据源、三方差异、全批字节与业务一致性。"""
    writing = args.mode == "generate"
    require(bool(args.plan) == bool(args.source), "missing_source_or_plan")
    if writing:
        original = snapshot(args.target)
        report["revision"] = revision(original)
        require(args.expect is None or args.expect == report["revision"], "target_changed")
        outputs = [args.target] + ([args.base] if args.base else [])
        reserved = [args.plan, args.source, args.validator, *args.others]
        require(len({p.resolve() for p in outputs + reserved}) ==
                len(outputs) + len({p.resolve() for p in reserved}), "unsafe_target")
    inputs = _inputs(args.others if writing else args.files)
    command = validator(args.validator)
    if writing:
        tool = tool_version(args.validator)
        positions = [location(p) for p in [*outputs, args.validator]]
    else:
        raw_files = [raw for _, raw in inputs]
        report["batch"] = validate(command, raw_files)
        report["file"] = "passed"
    if args.plan:
        report["contract"] = "pending"
        source = snapshot(args.source, 8 * 1024 * 1024)
        recipe = snapshot(args.plan)
        require(source is not None and recipe is not None, "file_unavailable")
        if writing:
            guards = [(args.plan, recipe), (args.source, source), *inputs]
            versions = [[location(path), revision(value)] for path, value in guards]
            raw = snapshot(args.base) if args.base else None
            prefix = digest([positions, report["revision"], versions, revision(raw), tool])
            # 在三方冲突等次生错误前指出确认已失效，随后仍须重新生成并复核最终字节。
            if args.write and args.confirm is not None:
                require(args.confirm.startswith(prefix + "."), "confirmation_changed")
        plan = parse(recipe)
        candidate, bindings = generate(plan, args.source, report, source)
    if writing:
        baseline = base = None
        current = None
        if original is not None:
            validate(command, [original], batch=False)
            current = parse(original)
        if args.base:
            require(original is not None or raw is None, "target_changed")
            before, saved = checkpoint(raw, args.target, plan, candidate, bindings,
                                       digest([revision(source), revision(recipe)]))
            baseline = before if raw is not None else None
            base = args.base, raw, saved
            report.update(baselineWritten=False, baselineChanged=raw != saved)
        merged = merge(current, baseline, candidate, report)
        data = original if same(merged, current) else encode(merged)
        require(len(data) <= 4 * 1024 * 1024, "file_too_large")
        raw_files = [data, *(raw for _, raw in inputs)]
        report["batch"] = validate(command, raw_files)
        report["file"] = "passed"
    if args.plan:
        files = [parse(raw) for raw in raw_files]
        review(files, bindings, report)
    if writing:
        report["changed"] = data != original
        token = prefix + "." + digest([prefix, revision(base[2]) if base else None, revision(data)])
        report.update(confirm=token, candidate=revision(data))
        if args.write:
            require(args.expect is not None, "revision_required")
            require(args.confirm is not None, "confirmation_required")
            require(args.confirm == token, "confirmation_changed")

            def check():
                """落盘前复核程序版本及解析后的文件位置。"""
                require([location(p) for p in [*outputs, args.validator]] == positions and
                        tool_version(args.validator) == tool and
                        [location(path) for path, _ in guards] == [v[0] for v in versions],
                        "input_changed")

            publish(args.target, original, data, guards, base=base, check=check, report=report)


def execute(args):
    """返回结构化摘要和退出码。未做设备操作时始终标为未导入。"""
    report = {"written": False, "issues": [], "file": "not_checked",
              "contract": "not_checked", "business": "not_checked", "device": "not_imported"}
    try:
        _run(args, report)
        return 0, report
    except Problem as error:
        problem = error.issue
    except (OSError, UnicodeError):
        problem = {"code": "file_unavailable"}
    except (KeyError, IndexError, ValueError, TypeError, AttributeError,
            OverflowError, RecursionError):
        problem = {"code": "invalid_input"}
    code = problem["code"]
    if code == "invalid_file":
        report["file"] = "failed"
    if report["contract"] == "pending":
        report["contract"] = "incomplete"
    report["issues"].append(problem)
    limits = {"batch_capacity", "batch_input_limit", "file_too_large", "invalid_rule_count"}
    if any(item.get("code") in limits for item in report["issues"] + problem.get("issues", [])):
        report["advice"] = "按模块拆分文件，并检查默认实例合计 100 条和 4 MiB 规则预算。"
    unavailable = code.startswith("validator_") or code in {
        "schema_missing", "schema_incompatible", "file_unavailable"}
    return (2 if unavailable else 1), report


def main():
    """标准输出只有脱敏后的检查结果，不输出文档、正文及本机路径。"""
    status, report = execute(arguments())
    print(json.dumps(report, ensure_ascii=False))
    return status


if __name__ == "__main__":
    raise SystemExit(main())
