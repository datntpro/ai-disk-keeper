"""Shared helpers for l10n-export-csv.py / l10n-import-csv.py (owner review of vi strings via CSV)."""
import json, os, re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_CAT = os.path.join(ROOT, "Sources", "AIDiskKeeperUI", "Resources", "Localizable.xcstrings")
DEFAULT_SRC = os.path.join(ROOT, "Sources")
COLUMNS = ["key", "form", "en", "vi", "state", "context", "source"]
SPEC = re.compile(r"%(?:\d+\$)?[-+0]*\d*(?:\.\d+)?(?:lld|ld|lf|[@dDsSfFuUxXcC])")
LOC = re.compile(r'\bloc\(\s*"((?:[^"\\]|\\.)+)"')


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def write(path, cat):
    # Same serialisation as scripts/l10n-apply.py so the diff stays minimal.
    with open(path, "w", encoding="utf-8") as f:
        f.write(json.dumps(cat, indent=2, sort_keys=True, ensure_ascii=False, separators=(",", " : ")) + "\n")


def units(loc):
    """{form: stringUnit dict} for a language localization; form is '' for a plain string."""
    if not loc:
        return {}
    if "variations" in loc:
        return {c: u["stringUnit"] for c, u in loc["variations"]["plural"].items()}
    return {"": loc["stringUnit"]} if "stringUnit" in loc else {}


def specs(text):
    """Sorted argument types, ignoring `n$` positions (vi may reorder args with %1$@ ...)."""
    return sorted(re.sub(r"%\d+\$", "%", s) for s in SPEC.findall(text or ""))


def source_index(src_root):
    """{key: 'relative/path.swift:line'} for the first `loc("key"` call found under src_root."""
    out = {}
    base = os.path.dirname(src_root.rstrip(os.sep))
    for dp, dns, fns in os.walk(src_root):
        dns.sort()
        for fn in sorted(fns):
            if not fn.endswith(".swift"):
                continue
            p = os.path.join(dp, fn)
            with open(p, encoding="utf-8", errors="replace") as f:
                for n, line in enumerate(f, 1):
                    for m in LOC.finditer(line):
                        out.setdefault(m.group(1), f"{os.path.relpath(p, base)}:{n}")
    return out


# ---- locating catalog values inside scripts/l10n/*.vi.py -------------------------------------------------------------
import ast, glob


def _const(node):
    return isinstance(node, ast.Constant) and isinstance(node.value, str)


def _dict_items(node):
    """Yields (key node, value node) for an ast.Dict (skips ** splats)."""
    if isinstance(node, ast.Dict):
        for k, v in zip(node.keys, node.values):
            if k is not None:
                yield k, v


def _plural_vi(key, pvalue, out, loc):
    """PLURALS value {"en": {...}, "vi": {"other": "..."}} -> out[(key, form)] gets the vi literal."""
    for lk, lv in _dict_items(pvalue):
        if _const(lk) and lk.value == "vi":
            for fk, fv in _dict_items(lv):
                if _const(fk) and _const(fv):
                    out.setdefault((key, fk.value), []).append(loc(fv))


def locate_in(src, path="<src>"):
    """{(catalog key, form): [(path, start_byte, end_byte)]} for every vi literal the file defines.
    Handles: VI/WHY = {..}; VI/WHY.update({..}); VI/WHY["k"] = ".."; PLURALS = {..}; PLURALS.update({..}); PLURALS["k"] = {..}."""
    offs = [0]
    for ln in src.splitlines(keepends=True):
        offs.append(offs[-1] + len(ln.encode("utf-8")))

    def loc(n):
        return (path, offs[n.lineno - 1] + n.col_offset, offs[n.end_lineno - 1] + n.end_col_offset)
    out = {}

    def plain(name, key, vnode):
        if _const(vnode):
            out.setdefault((("protected.why." if name == "WHY" else "") + key, ""), []).append(loc(vnode))

    for st in ast.parse(src).body:
        if isinstance(st, ast.Assign) and len(st.targets) == 1:
            t = st.targets[0]
            if isinstance(t, ast.Name):                                   # NAME = {...}
                for k, v in _dict_items(st.value):
                    if not _const(k):
                        continue
                    if t.id in ("VI", "WHY"):
                        plain(t.id, k.value, v)
                    elif t.id == "PLURALS":
                        _plural_vi(k.value, v, out, loc)
            elif isinstance(t, ast.Subscript) and isinstance(t.value, ast.Name) and _const(t.slice):   # NAME["k"] = ...
                if t.value.id in ("VI", "WHY"):
                    plain(t.value.id, t.slice.value, st.value)
                elif t.value.id == "PLURALS":
                    _plural_vi(t.slice.value, st.value, out, loc)
        elif isinstance(st, ast.Expr) and isinstance(st.value, ast.Call):   # NAME.update({...})
            f = st.value.func
            if isinstance(f, ast.Attribute) and f.attr == "update" and isinstance(f.value, ast.Name) and st.value.args:
                for k, v in _dict_items(st.value.args[0]):
                    if not _const(k):
                        continue
                    if f.value.id in ("VI", "WHY"):
                        plain(f.value.id, k.value, v)
                    elif f.value.id == "PLURALS":
                        _plural_vi(k.value, v, out, loc)
    return out


def locate_all(vi_dir):
    out = {}
    for path in sorted(glob.glob(os.path.join(vi_dir, "*.vi.py"))):
        with open(path, encoding="utf-8") as f:
            for ident, locs in locate_in(f.read(), path).items():
                out.setdefault(ident, []).extend(locs)
    return out


def literal(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def patch_text(src, edits):
    """edits: [(start_byte, end_byte, new_text)] applied to src (str); returns new str."""
    raw = src.encode("utf-8")
    for a, b, text in sorted(edits, reverse=True):
        raw = raw[:a] + literal(text).encode("utf-8") + raw[b:]
    return raw.decode("utf-8")


def vi_file_keys(vi_dir):
    """Ground truth: full catalog keys defined by scripts/l10n/*.vi.py, evaluated exactly as l10n-apply.py does."""
    import runpy
    keys = set()
    for path in sorted(glob.glob(os.path.join(vi_dir, "*.vi.py"))):
        ns = runpy.run_path(path)
        keys.update(ns.get("VI", {}))
        keys.update("protected.why." + k for k in ns.get("WHY", {}))
        keys.update(ns.get("PLURALS", {}))
    return keys
