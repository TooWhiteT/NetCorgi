"""M6 的多轮生成、确认、契约和地址比较回归。"""

import json
import sys
from unittest.mock import patch

from support import ASSETS, FIXTURES, SKILL, Case, load, save

sys.path.insert(0, str(SKILL / "scripts"))
import delivery
from common import Problem


class Review(Case):
    """验证实际写入的字节和基准，不依赖生成摘要的自然语言。"""

    def test_three_rounds(self):
        """R01 和 R10 的手工改名在多个更新周期内都不能丢失。"""
        base = self.baseline()
        local = load(self.target)
        local["rules"][2]["name"] = "手改 10002"
        save(self.target, local)
        self.plan = load(FIXTURES / "orders.updated.plan.json")
        change = self.generate("--base", base)
        self.assertEqual(change["diff"]["update"], [0, 1])
        self.assertEqual(load(self.target)["rules"][2], local["rules"][2])
        before = [(p.read_bytes(), p.stat().st_mtime_ns) for p in (base, self.target)]
        repeat = self.generate("--base", base)
        self.assertEqual(repeat["diff"]["keep"], [2])
        self.assertFalse(repeat["written"] or repeat["baselineWritten"])
        self.assertEqual(before, [(p.read_bytes(), p.stat().st_mtime_ns)
                                  for p in (base, self.target)])
        self.assertNotIn("手改", base.read_text())

    def test_checkpoint_scope(self):
        """R01 局部更新保留未选操作，同改不冲突，旧副本、错误归属与被改基准均拒绝。"""
        base = self.baseline()
        prior = load(base)
        self.plan["operations"] = self.plan["operations"][:1]
        self.plan["operations"][0]["name"] = "改名"
        self.generate("--base", base)
        saved = load(base)
        self.assertEqual(len(saved["entries"]), 5)
        self.assertEqual(sum(v == saved["entries"][k] for k, v in prior["entries"].items()), 2)
        self.assertIn("untrusted_baseline", self.codes("--base", ASSETS / "orders.netcorgi.json"))
        other = self.folder / "other.json"
        other.write_bytes(self.target.read_bytes())
        self.target = other
        self.assertIn("untrusted_baseline", self.codes("--base", base))
        saved["entries"].clear()
        self.assertIn("untrusted_baseline", self.codes("--base", save(base, saved)))

    def test_recover(self):
        """R01 目标落地而登记失败时保留上次基准，再预览可完成独立恢复。"""
        base = self.baseline()
        old = base.read_bytes()
        original = self.target.read_bytes()
        updated = (FIXTURES / "orders.updated.netcorgi.json").read_bytes()
        install = delivery._install

        def interrupt(temp, dest, previous):
            """仅中断对基准文件的替换。"""
            if dest == base:
                raise OSError()
            install(temp, dest, previous)

        with patch.object(delivery, "_install", interrupt), self.assertRaises(Problem) as error:
            delivery.publish(self.target, original, updated, [], base=(base, old, b"pending"))
        self.assertEqual(error.exception.issue["code"], "baseline_pending")
        self.assertEqual(base.read_bytes(), old)
        self.assertEqual(self.target.read_bytes(), updated)
        self.assertFalse(list(self.folder.glob(".*")))
        self.plan = load(FIXTURES / "orders.updated.plan.json")
        report = self.generate("--base", base)
        self.assertFalse(report["written"])
        self.assertTrue(report["baselineWritten"])

    def test_confirm_new(self):
        """R03 首次创建也绑定环境、路径、来源与原计划，不能只传 absent。"""
        preview = self.generate(write=False)
        self.assertIn("confirmation_required", self.codes())
        token = ("--confirm", preview["confirm"])
        original = self.target
        self.target = self.folder / "other.json"
        self.assertIn("confirmation_changed", self.codes(*token))
        self.target = original
        self.plan["baseUrl"] = "https://stage.example.test:9443/api"
        self.assertIn("confirmation_changed", self.codes(*token))
        self.plan = load(ASSETS / "orders.plan.json")
        self.input = save(self.folder / "doc.json", load(self.input))
        self.assertIn("confirmation_changed", self.codes(*token))
        result = self.generate()
        self.assertEqual(delivery.revision(self.target.read_bytes()), result["candidate"])

    def test_confirm_update(self):
        """R03 修改基准排版、来源原始字节和关联文件顺序均须重新确认。"""
        base = self.baseline()
        self.input = save(self.folder / "local.json", load(self.input))
        peers = []
        for i in range(2):
            doc = load(self.target)
            doc["rules"] = doc["rules"][:1]
            row = doc["rules"][0]
            row["key"] = f"other.item{i}"
            row["match"]["path"] = f"/other/{i}"
            peers.append(save(self.folder / f"peer{i}", doc))
        args = ("--base", base, "--with", peers[0], "--with", peers[1])
        preview = self.generate(*args, write=False)
        token = ("--confirm", preview["confirm"])
        self.assertIn("confirmation_changed", self.codes(*args[:2], *args[4:], *args[2:4], *token))
        for path in (base, self.input, *peers):
            old = path.read_bytes()
            path.write_bytes(old + b" ")
            self.assertIn("confirmation_changed", self.codes(*args, *token))
            path.write_bytes(old)
        before = self.target.read_bytes()
        with self.assertRaises(Problem):
            delivery.publish(self.target, before, b"candidate", [(peers[0], b"changed")])
        self.assertEqual(self.target.read_bytes(), before)
        self.assertFalse(list(self.folder.glob(".*")))

    def test_parameters(self):
        """R06 检查路径级引用、覆盖、标量类型、枚举、边界和重复查询。"""
        doc = load(self.input)
        group = doc["paths"]["/orders"]
        group["parameters"] = [{"$ref": "#/components/parameters/Page"}]
        declaration = group["get"]["parameters"][0]
        doc["components"]["parameters"] = {"Page": {**declaration, "required": True}}
        declaration["schema"].update(minimum=1, maximum=3, enum=[0, 1, 3])
        self.input = save(self.folder / "typed.json", doc)
        self.generate(write=False)
        op = self.plan["operations"][0]
        for values in (["invalid"], ["0"], ["2"], ["4"], ["1", "1"]):
            op["query"] = {"page": values}
            result = self.generate(status=1)
            self.assertEqual(result["contract"], "failed")
            self.assertEqual(result["issues"][0]["location"], "query")
        op["query"] = {"page": ["1"]}
        self.generate(write=False)
        group["get"]["parameters"] = []
        del op["query"]
        save(self.input, doc)
        self.assertIn("missing_query", self.codes())
        op["query"] = {"page": ["invalid"]}
        report = self.command("validate", ASSETS / "orders.netcorgi.json",
                              "--source", self.input, "--plan", save(self.folder / "p", self.plan),
                              status=1)
        self.assertEqual((report["contract"], report["file"]), ("failed", "passed"))

    def test_arrays_and_path(self):
        """R06 只对声明支持的序列化求值，路径 ID 按具体地址检查。"""
        doc = load(self.input)
        param = doc["paths"]["/orders"]["get"]["parameters"][0]
        param["schema"] = {"type": "array", "items": {"type": "boolean"}}
        op = self.plan["operations"][0]
        op["query"] = {"page": ["true", "false"]}
        self.input = save(self.folder / "bool.json", doc)
        self.generate(write=False)
        op["query"]["page"].append("0")
        self.assertIn("invalid_parameter", self.codes())
        param["explode"] = False
        save(self.input, doc)
        self.assertIn("unsupported_parameter", self.codes())
        param["explode"] = True
        param["schema"]["items"] = {"type": "number"}
        op["query"]["page"] = ["1.5", "2"]
        doc["paths"]["/orders/{id}"]["get"]["parameters"][0]["schema"]["maximum"] = 10001
        save(self.input, doc)
        self.assertIn("number_bounds", self.codes())

    def test_dependent_required(self):
        """R06 依赖缺失明确失败，未知约束不能作为通过交付。"""
        doc = load(self.input)
        doc["openapi"] = "3.1.0"
        del doc["paths"]["/orders"]["get"]["responses"]["200"]["content"]["application/json"]["example"]
        schema = doc["components"]["schemas"]["Order"]
        schema["dependentRequired"] = {"amount": ["currency"]}
        self.input = save(self.folder / "dependent.json", doc)
        self.assertIn("missing_dependency", self.codes())
        for row in self.plan["entities"]["orders"]:
            row["currency"] = "CNY"
        self.generate()
        actual = load(self.target)
        del actual["rules"][1]["action"]["body"]["currency"]
        report = self.command("validate", save(self.target, actual), "--source", self.input,
                              "--plan", self.folder / "plan.json", status=1)
        self.assertEqual((report["file"], report["contract"]), ("passed", "failed"))
        schema["unevaluatedProperties"] = False
        save(self.input, doc)
        self.assertEqual(self.generate(status=1)["contract"], "incomplete")

    def test_equivalent_address(self):
        """R08 只改写等价地址不产生差异，端口、斜杠和客户端变化不能误判。"""
        base = self.baseline()
        doc = load(self.target)
        for row in doc["rules"]:
            match = row["match"]
            match.update(scheme="HTTPS", method="get", host=match["host"].upper())
            del match["port"]
        save(self.target, doc)
        before = self.target.read_bytes()
        report = self.generate("--base", base)
        self.assertFalse(report["written"])
        self.assertEqual(before, self.target.read_bytes())
        for field, value in (("port", 8443), ("client", "other"), ("path", "/api%2Forders"),
                             ("path", "/api/orders/"), ("path", "/api/Orders")):
            changed = json.loads(before)
            changed["rules"][0]["match"][field] = value
            save(self.target, changed)
            self.assertIn("scope_mismatch", self.codes("--base", base))
        del doc["rules"][0]["match"]["client"]
        save(self.target, doc)
        self.assertIn("scope_mismatch", self.codes("--base", base))
        doc["rules"][0]["match"]["path"] = "/bad%xx"
        save(self.target, doc)
        self.assertIn("invalid_file", self.codes("--base", base))

        # IPv6 方括号只属于地址语法，重复值的顺序和数量则改变实际匹配范围。
        self.target = self.folder / "ipv6.json"
        self.plan["baseUrl"] = "https://[2001:db8::a]/api"
        self.plan["operations"][0]["query"] = {"sort": ["a", "b"]}
        base = self.folder / "ipv6.base"
        self.generate("--base", base)
        v6 = load(self.target)
        match = v6["rules"][0]["match"]
        match["host"] = "[2001:DB8::A]"
        save(self.target, v6)
        self.assertFalse(self.generate("--base", base)["written"])
        for values in (["b", "a"], ["a", "b", "b"]):
            match["query"]["sort"] = values
            save(self.target, v6)
            self.assertIn("scope_mismatch", self.codes("--base", base))
