"""共享的限量读取、类型校验和可公开的诊断。"""

import json
import math
from pathlib import Path


class Problem(Exception):
    """只携带预定义分类和安全的数字位置，禁止向摘要转发文档内容。"""

    def __init__(self, code, **where):
        """将问题归类，保留文件或操作编号。"""
        super().__init__(code)
        #: 可直接交付给摘要的安全字段。
        self.issue = {"code": code, **where}


def require(condition, code, **where):
    """条件不满足时停止当前操作。"""
    if not condition:
        raise Problem(code, **where)


def read(path, limit=4 * 1024 * 1024):
    """读取用户明确给出的普通文件，最多多读一个字节。"""
    path = Path(path)
    require(path.is_file(), "file_unavailable")
    with path.open("rb") as stream:
        raw = stream.read(limit + 1)
    require(len(raw) <= limit, "file_too_large")
    return raw


def _object(pairs):
    """保留 JSON 解析器解码后的键唯一性。"""
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate_field")
        result[key] = value
    return result


def _finite(token):
    """拒绝非有限数，避免语义比较时丢失类型或数值。"""
    value = float(token)
    require(math.isfinite(value), "invalid_number")
    return value


def parse(raw):
    """严格读取 UTF-8 JSON，拒绝重复字段和非法浮点数。"""
    text = raw.decode("utf-8") if isinstance(raw, bytes) else raw
    return json.loads(text, object_pairs_hook=_object,
                      parse_constant=_finite, parse_float=_finite)


def encode(value):
    """逐段编码并给末尾换行留一个字节，防止多个场景复用大正文时先生成巨型字符串。"""
    output = bytearray()
    encoder = json.JSONEncoder(ensure_ascii=False, indent=2, allow_nan=False)
    for part in encoder.iterencode(value):
        chunk = part.encode("utf-8")
        require(len(output) + len(chunk) < 4 * 1024 * 1024, "file_too_large")
        output.extend(chunk)
    output.append(10)
    return bytes(output)


def same(left, right):
    """忽略对象顺序，保留数组顺序、布尔和数值词法类型差异。"""
    if type(left) is not type(right):
        return False
    if isinstance(left, dict):
        return left.keys() == right.keys() and all(same(v, right[k]) for k, v in left.items())
    if isinstance(left, list):
        return len(left) == len(right) and all(same(a, b) for a, b in zip(left, right))
    return left == right
