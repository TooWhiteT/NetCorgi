"""A02 到 A04 的真实文件差异、失败保护、跨文件关系与独立校验。"""

import shutil
import subprocess
import sys
from unittest.mock import patch

from support import ASSETS, FIXTURES, SKILL, VALIDATOR, Case, load, save

sys.path.insert(0, str(SKILL / "scripts"))
from common import Problem
from delivery import publish, validator


class Delivery(Case):
    """以文件实际内容和权威工具报告判断交付结果。"""

    def test_dry_run_and_idempotence(self):
        """预览不创建目录，重跑不改变字节、修改时间或文件顺序。"""
        self.target = self.folder / "mocks" / "orders.json"
        preview = self.generate(write=False)
        self.assertEqual(preview["revision"], "absent")
        self.assertFalse(self.target.parent.exists())
        self.generate("--expect", "absent")
        self.assertEqual(self.target.read_bytes(), (ASSETS / "orders.netcorgi.json").read_bytes())
        stamp = self.target.stat().st_mtime_ns
        again = self.generate()
        self.assertFalse(again["written"])
        self.assertFalse(again["changed"])
        self.assertEqual(self.target.stat().st_mtime_ns, stamp)

    def test_single_field_and_manual_order(self):
        """新增一个详情字段仅变更两个详情，保留本地列表名、异模块、人工顺序及 ID。"""
        base = self.baseline()
        local = load(self.target)
        rows = local["rules"]
        rows[0]["name"] = "人工订单列表"
        other = load(self.target)["rules"][1]
        other["key"] = "warehouse.products"
        other["match"]["path"] = "/api/other"
        rows.insert(0, other)
        rows[2], rows[3] = rows[3], rows[2]
        save(self.target, local)

        doc = load(self.input)
        response = doc["paths"]["/orders/{id}"]["get"]["responses"]["200"]
        detail = load(self.input)["components"]["schemas"]["Order"]
        detail["required"].append("archived")
        detail["properties"]["archived"] = {"type": "boolean"}
        response["content"]["application/json"]["schema"] = detail
        self.input = save(self.folder / "v2.json", doc)
        report = self.generate("--base", base)
        self.assertEqual(report["diff"]["update"], [1, 2])
        self.assertEqual(report["diff"]["keep"], [0])
        self.assertEqual([r["action"]["body"]["id"] for r in rows[2:4]], [10002, 10001])
        for row in rows[2:4]:
            row["action"]["body"]["archived"] = False
        self.assertEqual(load(self.target), local)

    def test_price_change_and_conflict(self):
        """双改冲突期间原件不变，恢复输入后只更新列表和第一条详情。"""
        base = self.baseline()
        self.plan = load(FIXTURES / "orders.updated.plan.json")
        self.assertIn("missing_baseline", self.codes())
        local = load(self.target)
        local["rules"][1]["name"] = "人工名称"
        save(self.target, local)
        failure = self.generate("--base", base, status=1)
        self.assertEqual(failure["diff"]["conflict"], [1])
        self.assertEqual(failure["issues"][-1]["code"], "manual_conflict")
        self.target.write_bytes((ASSETS / "orders.netcorgi.json").read_bytes())
        result = self.generate("--base", base)
        self.assertEqual(result["diff"]["update"], [0, 1])
        self.assertEqual(self.target.read_bytes(),
                         (FIXTURES / "orders.updated.netcorgi.json").read_bytes())

    def test_revision_and_write_window(self):
        """预览后编辑、最后一次校验后编辑、并发新建和写失败都不覆盖原件。"""
        base = self.baseline()
        self.plan = load(FIXTURES / "orders.updated.plan.json")
        old = self.generate("--base", base, write=False)
        no_revision = self.command("generate", "--source", self.input, "--plan",
                                   self.folder / "plan.json", "--target", self.target,
                                   "--base", base, "--write", status=1)
        self.assertEqual(no_revision["issues"][0]["code"], "revision_required")
        original = self.target.read_bytes()
        changed = original + b"\n"
        self.target.write_bytes(changed)
        self.assertIn("target_changed", self.codes("--base", base, "--expect", old["revision"]))
        with self.assertRaises(Problem):
            publish(self.target, original, b"candidate", [])
        with self.assertRaises(Problem):
            publish(self.target, None, b"candidate", [])
        with patch("delivery.os.replace", side_effect=OSError()):
            with self.assertRaises(OSError):
                publish(self.target, changed, b"candidate", [])
        self.assertEqual(self.target.read_bytes(), changed)
        self.assertEqual(list(self.folder.glob(".*")), [])

    def test_invalid_candidate_and_bad_baseline(self):
        """拒绝非法候选、重复对象键和非法基准，保留现场且不输出原文。"""
        base = self.baseline()
        self.plan["operations"][0]["query"] = {"Authorization": ["synthetic-secret"]}
        result = self.generate("--base", base, status=1)
        self.assertEqual(result["file"], "failed")
        self.assertEqual(result["issues"][0]["issues"][0]["code"], "sensitive_query")
        base.write_text('{"version":1,"version":1}', encoding="utf-8")
        self.assertIn("invalid_file", self.codes("--base", base))
        self.target.write_bytes(base.read_bytes())
        self.assertIn("invalid_file", self.codes())

    def test_no_tool_or_bad_version(self):
        """缺少校验器、不可解析输出、工具或 Schema 版本不兼容都不发布。"""
        base = self.baseline()
        self.plan = load(FIXTURES / "orders.updated.plan.json")
        missing = self.generate("--base", base, status=2, validator=self.folder / "missing")
        self.assertEqual(missing["file"], "not_checked")
        self.assertEqual(missing["issues"][0]["code"], "validator_unavailable")
        copy = self.folder / "netcorgi-mock"
        shutil.copytree(SKILL, copy)
        schema = copy / "references/netcorgi.mock.v1.schema.json"
        wrong = load(schema)
        for version in (2, True):
            wrong["properties"]["version"]["const"] = version
            save(schema, wrong)
            self.assertIn("schema_incompatible", self.codes("--base", base, status=2, skill=copy))
        for output in [b"invalid", b'{"format":"netcorgi.mock","version":2}']:
            with patch("delivery.subprocess.run", return_value=subprocess.CompletedProcess(
                    [], 0, stdout=output)):
                with self.assertRaises(Problem) as problem:
                    validator(VALIDATOR)
                self.assertTrue(problem.exception.issue["code"].startswith("validator_"))

    def test_peer_files_and_business_link(self):
        """文件全部合法仍需核对实际业务 ID、金额、列表总数和实际目标。"""
        self.generate()
        current = load(self.target)
        details = self.folder / "details.json"
        save(details, {**current, "rules": current["rules"][1:3]})
        self.plan["operations"][1]["emit"] = False
        self.target = self.folder / "lists.json"
        result = self.generate("--with", details)
        self.assertEqual(result["batch"]["fileRuleCounts"], [3, 2])
        self.assertEqual(result["business"], "passed")
        self.assertIn("missing_rule", self.codes())
        for field, value, code in [("amount", 99, "entity_mismatch"), ("id", 99, "detail_id_mismatch")]:
            changed = {**current, "rules": load(ASSETS / "orders.netcorgi.json")["rules"][1:3]}
            changed["rules"][0]["action"]["body"][field] = value
            save(details, changed)
            failure = self.generate("--with", details, status=1)
            self.assertEqual(failure["file"], "passed")
            self.assertEqual(failure["contract"], "passed")
            self.assertEqual(failure["business"], "failed")
            self.assertIn(code, [issue["code"] for issue in failure["issues"]])
        save(details, {**current, "rules": current["rules"][1:2]})
        self.assertIn("missing_rule", self.codes("--with", details))

    def test_validate_no_write(self):
        """单独校验不更改文件，有无契约依据的结论分开。"""
        self.generate()
        raw = self.target.read_bytes()
        report = self.command("validate", self.target)
        self.assertEqual(report["file"], "passed")
        self.assertEqual(report["contract"], "not_checked")
        self.assertEqual(report["business"], "not_checked")
        result = self.command("validate", self.target, "--plan", ASSETS / "orders.plan.json",
                              "--source", self.input)
        self.assertEqual(result["contract"], "passed")
        self.assertEqual(result["business"], "passed")
        self.assertEqual(self.target.read_bytes(), raw)
        self.command("validate", self.target, self.target, status=1)

    def test_local_deletion_and_target_safety(self):
        """本地单独删除项不能无声恢复。链接和文档原件不能成为写入目标。"""
        base = self.baseline()
        local = load(self.target)
        local["rules"].pop()
        save(self.target, local)
        self.assertIn("missing_rule", self.codes("--base", base))
        link = self.folder / "link.json"
        link.symlink_to(self.target)
        self.target = link
        self.assertIn("unsafe_target", self.codes())
        self.input = self.target = save(self.folder / "source.json", load(self.input))
        self.assertIn("unsafe_target", self.codes())

    def test_oversized_generation(self):
        """多个详情复用较大的外层字段时，逐段编码在文件预算处停止。"""
        self.plan["entities"]["orders"] = [{"id": n, "amount": 1} for n in range(1, 30)]
        op = self.plan["operations"][1]
        op.update(wrap="data", fields={"padding": "x" * 150000})
        self.plan["operations"] = [op]
        doc = load(self.input)
        response = doc["paths"]["/orders/{id}"]["get"]["responses"]["200"]
        response["content"]["application/json"]["schema"] = {
            "type": "object", "required": ["data"],
            "properties": {"data": {"$ref": "#/components/schemas/Order"}}}
        self.input = save(self.folder / "large.json", doc)
        result = self.generate(status=1)
        self.assertEqual(result["issues"][0]["code"], "file_too_large")
        self.assertIn("4 MiB", result["advice"])

    def test_over_budget_and_collision(self):
        """超限有拆分与合计预算提示，启用项交集会阻止文件发布。"""
        self.plan["entities"]["orders"] = [{"id": n, "amount": 1} for n in range(1, 101)]
        capacity = self.generate(status=1)
        self.assertIn("batch_capacity", [item["code"] for item in capacity["issues"]])
        self.assertIn("100", capacity["advice"])
        self.plan = load(ASSETS / "orders.plan.json")
        self.plan["operations"].append({**self.plan["operations"][0], "key": "shop.conflict"})
        result = self.generate(status=1)
        self.assertEqual(result["issues"][0]["issues"][0]["code"], "enabled_overlap")
