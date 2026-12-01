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
