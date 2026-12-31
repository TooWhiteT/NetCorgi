"""在临时目录中用真实校验器和合成输入做端到端断言。"""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

#: 当前工作区根路径。
ROOT = Path(__file__).resolve().parents[2]
#: 待分发的 Skill 目录。
SKILL = ROOT / "skills/netcorgi-mock"
#: 随 Skill 分发的合成订单文件。
ASSETS = SKILL / "assets"
#: 只供开发机回归的文档变体。
FIXTURES = Path(__file__).with_name("fixtures")
#: 默认运行工作区源码，也可传入本机预编译的同版校验工具。
VALIDATOR = Path(os.environ.get("NETCORGI_VALIDATOR", ROOT / "packages/net_corgi_core/bin/netcorgi_validate.dart"))


def load(path):
    """读取测试明确提供的合成文件。"""
    return json.loads(path.read_text(encoding="utf-8"))


def save(path, data):
    """创建可修改的本地文档变体。"""
    path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    return path


class Case(unittest.TestCase):
    """每个测试独占一个空目录和一套计划，真实运行脚本并解析唯一一行输出。"""

    def setUp(self):
        """从已提交的输入重新生成，避免相邻用例共享产物。"""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        #: 仅当前用例持有的临时目录。
        self.folder = Path(folder.name)
        #: 当前读取的合成文档。
        self.input = ASSETS / "orders.openapi.json"
        #: 每次重新读取，调用方可独立修改。
        self.plan = load(ASSETS / "orders.plan.json")
        #: 当前用例唯一允许替换的文件。
        self.target = self.folder / "orders.netcorgi.json"

    def command(self, *args, status=0, validator=VALIDATOR, skill=SKILL):
        """核对退出码和输出独立性，同时确保不泄漏底层文件路径和敏感内容。"""
        result = subprocess.run([sys.executable, "-B", str(skill / "scripts/netcorgi.py"),
                                 "--validator", str(validator), *map(str, args)],
                                cwd=self.folder, capture_output=True, text=True, timeout=65)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.assertEqual(result.stderr, "")
        self.assertEqual(len(result.stdout.splitlines()), 1)
        self.assertNotIn("synthetic-secret", result.stdout)
        self.assertNotIn(str(self.folder), result.stdout)
        report = json.loads(result.stdout)
        self.assertEqual(report["device"], "not_imported")
        return report

    def generate(self, *args, status=0, write=True, **options):
        """用真实 CLI 执行一次生成，失败或只读时核对原件字节不变。"""
        original = self.target.read_bytes() if self.target.exists() else None
        if write and "--expect" not in args:
            expected = "absent" if original is None else hashlib.sha256(original).hexdigest()
            args = (*args, "--expect", expected)
        plan = save(self.folder / "plan.json", self.plan)
        if write and not status and "--confirm" not in args:
            preview = self.generate(*args, write=False, **options)
            args = (*args, "--confirm", preview["confirm"])
        report = self.command("generate", "--plan", plan, "--source", self.input,
                              "--target", self.target, *args, *(["--write"] if write else []),
                              status=status, **options)
        if status or not write:
            self.assertFalse(report["written"])
            self.assertEqual(self.target.read_bytes() if self.target.exists() else None, original)
        return report

    def codes(self, *args, status=1, **options):
        """按原因码检查停止条件，不依赖自然语言措辞。"""
        return {item["code"] for item in self.generate(*args, status=status, **options)["issues"]}

    def baseline(self):
        """独立保存可信上次结果，便于模拟人工改动。"""
        base = self.folder / "before.json"
        self.generate("--base", base)
        return base
