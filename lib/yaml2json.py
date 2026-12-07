# YAML -> JSON for the YAML inputs (lib/yaml.nix, crd2nix), read the way
# kubectl reads them: sigs.k8s.io/yaml on top of its go-yaml v2 fork.
#
#   python3 -I yaml2json.py <file.yaml> <name for messages>
#
# Prints a JSON array of the file's non-empty documents. Plain (unquoted)
# scalars resolve as in go-yaml v2's resolve(): y/yes/on/true/n/no/off/false
# in their three spellings are booleans, 0644 and 0o644 are octal, 0x/0b are
# hex/binary, underscores are dropped from numbers, there are no base-60
# numbers, timestamps and `=` stay strings, and `<<` is a merge key (keys
# written in the mapping win, as the YAML merge spec says; go-yaml v2 lets a
# later `<<` override an earlier key). Quoted scalars are always strings. Map
# keys become strings the way sigs.k8s.io/yaml converts them, before keys are
# compared (1 and true stay two keys). Numbers are written as Go's
# encoding/json writes them (1.0 -> 1), except that an integral float of
# 1e20 or more keeps an exponent (1.5e+20): the same number. An integer
# outside the signed 64-bit range, NaN, infinity and a null map key are errors.
import json
import math
import re
import struct
import sys
import threading
from decimal import Decimal

import yaml
from yaml.cyaml import CParser as Parser  # libyaml: nixpkgs' pyyaml has it


NAME = sys.argv[2] if len(sys.argv) > 2 else sys.argv[1]
TAG = "tag:yaml.org,2002:"

BOOLS = {
    **dict.fromkeys(["y", "Y", "yes", "Yes", "YES", "true", "True", "TRUE", "on", "On", "ON"], True),
    **dict.fromkeys(["n", "N", "no", "No", "NO", "false", "False", "FALSE", "off", "Off", "OFF"], False),
}
NULLS = {"", "~", "null", "Null", "NULL"}
SPECIAL_FLOATS = {".nan", ".NaN", ".NAN", ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF", "-.inf", "-.Inf", "-.INF"}
# strconv.ParseInt(s, 0, 64) syntax, after go-yaml removed underscores.
GO_INT = re.compile(r"[-+]?(0[bB][01]+|0[oO][0-7]+|0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)")
GO_FLOAT = re.compile(r"[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?")
# strconv.ParseFloat on the raw text: underscores only between digits.
DOT_FLOAT = re.compile(r"\.[0-9](_?[0-9])*([eE][-+]?[0-9](_?[0-9])*)?")
INT64 = (-(2**63), 2**63 - 1)


class Error(Exception):
    pass


def fail(node, msg):
    raise Error("%s: line %d: %s" % (NAME, node.start_mark.line + 1, msg))


def go_int(s):
    sign, body = (-1, s[1:]) if s[0] == "-" else (1, s.lstrip("+"))
    if len(body) > 1 and body[0] == "0" and body[1] in "01234567":
        return sign * int(body, 8)
    return sign * int(body, 0)


def resolve_plain(v):
    """The tag go-yaml v2 gives a plain scalar."""
    if v in BOOLS:
        return TAG + "bool"
    if v in NULLS:
        return TAG + "null"
    if v in SPECIAL_FLOATS:
        return TAG + "float"
    if v == "<<":
        return TAG + "merge"
    c = v[0]
    if c == "." and DOT_FLOAT.fullmatch(v) and math.isfinite(float(v.replace("_", ""))):
        return TAG + "float"
    if c in "+-0123456789":
        p = v.replace("_", "")
        if GO_INT.fullmatch(p):
            return TAG + "int"
        if GO_FLOAT.fullmatch(p) and math.isfinite(float(p)):
            return TAG + "float"
    return TAG + "str"


class Resolver(yaml.resolver.BaseResolver):
    def resolve(self, kind, value, implicit):
        if kind is yaml.ScalarNode and implicit[0]:
            return resolve_plain(value)
        return super().resolve(kind, value, implicit)


class Constructor(yaml.constructor.SafeConstructor):
    # Keys become strings as they are inserted, so that keys Python finds
    # equal (1, 1.0, true) stay apart where kubectl keeps them apart. The
    # merged keys come first, so written keys win; a repeated key: last wins.
    def construct_mapping(self, node, deep=False):
        if not isinstance(node, yaml.MappingNode):
            fail(node, "expected a mapping, found %s" % node.id)
        self.flatten_mapping(node)
        mapping = {}
        for key_node, value_node in node.value:
            k = self.construct_object(key_node, deep=True)
            try:
                k = key(k)
            except ValueError as e:
                fail(key_node, str(e))
            mapping[k] = self.construct_object(value_node, deep=deep)
        return mapping

    def construct_go_null(self, node):
        v = self.construct_scalar(node)
        if v not in NULLS:
            fail(node, "cannot decode `%s' as null" % v)
        return None

    def construct_go_bool(self, node):
        v = self.construct_scalar(node)
        if v not in BOOLS:
            fail(node, "cannot decode `%s' as a boolean" % v)
        return BOOLS[v]

    def construct_go_int(self, node):
        v = self.construct_scalar(node)
        p = v.replace("_", "")
        if not GO_INT.fullmatch(p):
            fail(node, "cannot decode `%s' as an integer" % v)
        n = go_int(p)
        if not INT64[0] <= n <= INT64[1]:
            fail(node, "integer %s is outside the signed 64-bit range that Nix and Kubernetes support; quote it to keep it as a string" % v)
        return n

    def construct_go_float(self, node):
        v = self.construct_scalar(node)
        p = v.replace("_", "")
        if v in SPECIAL_FLOATS:
            return float(v.lower().replace(".", ""))
        if GO_INT.fullmatch(p):
            return float(self.construct_go_int(node))
        if not GO_FLOAT.fullmatch(p):
            fail(node, "cannot decode `%s' as a number" % v)
        return float(p)

    def construct_string(self, node):
        return self.construct_scalar(node)

    def construct_go_binary(self, node):
        return self.construct_yaml_binary(node).decode("utf-8", "replace")

    # Unknown tags (`!foo`): the value as if untagged, a scalar as a string.
    def construct_untagged(self, node):
        if isinstance(node, yaml.MappingNode):
            return self.construct_yaml_map(node)
        if isinstance(node, yaml.SequenceNode):
            return self.construct_yaml_seq(node)
        return self.construct_scalar(node)


Constructor.add_constructor(TAG + "null", Constructor.construct_go_null)
Constructor.add_constructor(TAG + "bool", Constructor.construct_go_bool)
Constructor.add_constructor(TAG + "int", Constructor.construct_go_int)
Constructor.add_constructor(TAG + "float", Constructor.construct_go_float)
Constructor.add_constructor(TAG + "timestamp", Constructor.construct_string)
Constructor.add_constructor(TAG + "binary", Constructor.construct_go_binary)
Constructor.add_constructor(None, Constructor.construct_untagged)
# go-yaml v2 has no ordered maps, pairs or sets: plain sequences and maps.
for t in ("omap", "pairs", "set"):
    Constructor.add_constructor(TAG + t, Constructor.construct_untagged)


class Loader(Parser, Constructor, Resolver):
    def __init__(self, stream):
        Parser.__init__(self, stream)
        Constructor.__init__(self)
        Resolver.__init__(self)


def float32_key(x):
    """strconv.FormatFloat(x, 'g', -1, 32), as sigs.k8s.io/yaml writes float keys."""
    if math.isnan(x):
        return ".nan"
    try:
        f = struct.unpack("f", struct.pack("f", x))[0]
    except OverflowError:
        f = math.inf if x > 0 else -math.inf
    if math.isinf(f):
        return ".inf" if f > 0 else "-.inf"
    if f == 0:
        return "-0" if math.copysign(1, f) < 0 else "0"
    for nd in range(1, 10):
        e = "%.*e" % (nd - 1, f)
        if struct.unpack("f", struct.pack("f", float(e)))[0] == f:
            break
    mant, exp = e.split("e")
    exp = int(exp)
    if exp < -4 or exp >= 6:
        return "%se%s%02d" % (mant, "-" if exp < 0 else "+", abs(exp))
    return "%.*f" % (max(nd - 1 - exp, 0), f)


def json_float(x):
    """encoding/json's float64 text (the same number, an exponent from 2^63 on)."""
    if not math.isfinite(x):
        raise Error("%s: %s cannot be written as JSON" % (NAME, x))
    a = abs(x)
    # Past 2^63 keep the exponent, so that readers that turn integral JSON
    # numbers into integers (crd2nix) still see a float, as Nix does.
    if a != 0 and (a < 1e-6 or a >= 2**63):
        return re.sub(r"e-0(\d)$", r"e-\1", repr(x))
    s = format(Decimal(repr(x)), "f")
    return s.rstrip("0").rstrip(".") if "." in s else s


def key(k):
    if isinstance(k, str):
        return k
    if isinstance(k, bool):
        return "true" if k else "false"
    if isinstance(k, int):
        return str(k)
    if isinstance(k, float):
        return float32_key(k)
    raise ValueError("unsupported map key %r (kubectl cannot read it either)" % (k,))


def emit(v, out):
    if isinstance(v, dict):
        out.append("{")
        for i, (k, x) in enumerate(v.items()):
            if i:
                out.append(",")
            out.append(json.dumps(key(k), ensure_ascii=False))
            out.append(":")
            emit(x, out)
        out.append("}")
    elif isinstance(v, list):
        out.append("[")
        for i, x in enumerate(v):
            if i:
                out.append(",")
            emit(x, out)
        out.append("]")
    elif isinstance(v, float):
        out.append(json_float(v))
    elif v is None or isinstance(v, (bool, int, str)):
        out.append(json.dumps(v, ensure_ascii=False))
    else:
        raise Error("%s: unsupported value %r" % (NAME, v))


def main():
    with open(sys.argv[1], "rb") as f:
        loader = Loader(f.read())
    out = ["["]
    try:
        while loader.check_data():
            doc = loader.get_data()
            if doc is None:
                continue
            if len(out) > 1:
                out.append(",")
            emit(doc, out)
    except yaml.YAMLError as e:
        raise Error("%s: %s" % (NAME, e))
    finally:
        loader.dispose()
    out.append("]\n")
    sys.stdout.buffer.write("".join(out).encode("utf-8"))


def run():
    global status
    try:
        main()
        status = 0
    except Error as e:
        print("nxube: YAML input " + str(e), file=sys.stderr)
    except RecursionError:
        print("nxube: YAML input %s: nesting too deep" % NAME, file=sys.stderr)


# Deeply nested documents recurse deeply: allow ~10000 levels.
status = 1
sys.setrecursionlimit(100000)
threading.stack_size(512 * 1024 * 1024)
t = threading.Thread(target=run)
t.start()
t.join()
sys.exit(status)
