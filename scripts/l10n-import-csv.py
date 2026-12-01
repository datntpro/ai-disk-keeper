#!/usr/bin/env python3
"""Applies an owner-edited review CSV (from l10n-export-csv.py) back into Localizable.xcstrings.

Usage: python3 -I scripts/l10n-import-csv.py review.csv [--dry-run] [--catalog PATH] [--vi-files DIR]

Per row (matched by key + form; the `en` column is read-only and ignored):
  * `vi` differs from the catalog  -> the value is updated; the state becomes needs_review unless the row says translated.
  * `state` is exactly `translated` -> that row (and only that row) is marked translated.
  * anything else leaves the state alone. Nothing is ever marked translated implicitly.
Errors (exit 1, nothing written): unknown key/form, empty vi, or format specifiers (%@, %lld, ...) that differ from en.
--dry-run prints the diff summary and writes nothing.
An edited value that also lives in scripts/l10n/*.vi.py is patched there too (so `l10n-regen.sh --verify` stays green);
pass --vi-files '' to skip. Excel may re-save with `;` or tab separators: the delimiter is auto-detected."""
import argparse, ast, csv, glob, io, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import l10n_csv_common as c


def read_rows(path):
    text = open(path, encoding="utf-8-sig", newline="").read()
    head = text.split("\n", 1)[0]
    delim = max(",;\t", key=head.count)
    r = csv.DictReader(io.StringIO(text, newline=""), delimiter=delim)
    missing = {"key", "vi", "state"} - set(r.fieldnames or [])
    if missing:
        sys.exit(f"error: CSV lacks column(s): {', '.join(sorted(missing))}")
    return list(r)


def target(entry, form):
    """The stringUnit dict for (entry, form), or None."""
    return c.units(entry.get("localizations", {}).get("vi")).get(form)


def plan(cat, rows):
    """Returns (changes, errors). change = dict(key, form, old, new, old_state, new_state)."""
    changes, errors, seen = [], [], set()
    for n, row in enumerate(rows, 2):
        key, form = row["key"], (row.get("form") or "").strip()
        where = f"row {n} ({key}{'#' + form if form else ''})"
        if (key, form) in seen:
            errors.append(f"{where}: duplicate row"); continue
        seen.add((key, form))
        entry = cat["strings"].get(key)
        unit = target(entry, form) if entry else None
        if unit is None:
            errors.append(f"{where}: not in the catalog"); continue
        new = row["vi"]
        if not new.strip():
            errors.append(f"{where}: empty vi"); continue
        en = c.units(entry["localizations"].get("en")).get(form, {}).get("value", "")
        if c.specs(new) != c.specs(en):
            errors.append(f"{where}: format specifiers {c.specs(new)} differ from en {c.specs(en)}"); continue
        old, old_state = unit["value"], unit["state"]
        want = (row["state"] or "").strip() == "translated"
        new_state = "translated" if want else ("needs_review" if new != old else old_state)
        if new != old or new_state != old_state:
            changes.append(dict(key=key, form=form, old=old, new=new, old_state=old_state, new_state=new_state))
    return changes, errors


def apply(cat, changes):
    for ch in changes:
        unit = target(cat["strings"][ch["key"]], ch["form"])
        unit["value"], unit["state"] = ch["new"], ch["new_state"]


def patch_vi_files(changes, vi_dir):
    """Rewrites edited values inside scripts/l10n/*.vi.py (VI / WHY / PLURALS[...]['vi'] literals). Returns patched keys."""
    wanted = {(ch["key"], ch["form"]): ch["new"] for ch in changes if ch["new"] != ch["old"]}
    done = set()
    for path in sorted(glob.glob(os.path.join(vi_dir, "*.vi.py"))):
        src = open(path, encoding="utf-8").read()
        lines = src.splitlines(keepends=True)
        offs = [0]
        for ln in lines:
            offs.append(offs[-1] + len(ln.encode("utf-8")))
        raw = src.encode("utf-8")
        edits = []

        def pos(node):
            return offs[node.lineno - 1] + node.col_offset, offs[node.end_lineno - 1] + node.end_col_offset
        for stmt in ast.parse(src).body:
            if not (isinstance(stmt, ast.Assign) and isinstance(stmt.value, ast.Dict)):
                continue
            name = getattr(stmt.targets[0], "id", "")
            for k, v in zip(stmt.value.keys, stmt.value.values):
                if not isinstance(k, ast.Constant):
                    continue
                if name in ("VI", "WHY"):
                    full = ("protected.why." if name == "WHY" else "") + k.value
                    if (full, "") in wanted and isinstance(v, ast.Constant):
                        edits.append((pos(v), wanted[(full, "")], (full, "")))
                elif name == "PLURALS" and isinstance(v, ast.Dict):
                    for lk, lv in zip(v.keys, v.values):
                        if getattr(lk, "value", None) == "vi" and isinstance(lv, ast.Dict):
                            for fk, fv in zip(lv.keys, lv.values):
                                if (k.value, fk.value) in wanted and isinstance(fv, ast.Constant):
                                    edits.append((pos(fv), wanted[(k.value, fk.value)], (k.value, fk.value)))
        if not edits:
            continue
        for (a, b), text, ident in sorted(edits, reverse=True):
            raw = raw[:a] + ('"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"').encode("utf-8") + raw[b:]
            done.add(ident)
        open(path, "w", encoding="utf-8").write(raw.decode("utf-8"))
    return done


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("csv")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--catalog", default=c.DEFAULT_CAT)
    ap.add_argument("--vi-files", default=os.path.join(c.ROOT, "scripts", "l10n"))
    a = ap.parse_args(argv)
    cat = c.load(a.catalog)
    changes, errors = plan(cat, read_rows(a.csv))
    edited = [x for x in changes if x["new"] != x["old"]]
    marked = [x for x in changes if x["new_state"] == "translated" and x["old_state"] != "translated"]
    demoted = [x for x in changes if x["old_state"] == "translated" and x["new_state"] != "translated"]
    print(f"{'DRY RUN: ' if a.dry_run else ''}{len(edited)} value edit(s), {len(marked)} row(s) -> translated, "
          f"{len(demoted)} translated row(s) back to needs_review, {len(errors)} error(s)")
    for x in edited[:50]:
        print(f"  ~ {x['key']}{'#' + x['form'] if x['form'] else ''}\n      - {x['old']}\n      + {x['new']}")
    if len(edited) > 50:
        print(f"  ... and {len(edited) - 50} more edit(s)")
    for e in errors:
        print(f"  ERROR {e}", file=sys.stderr)
    if errors:
        sys.exit(1)
    if a.dry_run:
        return
    apply(cat, changes)
    c.write(a.catalog, cat)
    patched = patch_vi_files(changes, a.vi_files) if a.vi_files else set()
    print(f"catalog updated; {len(patched)} edited value(s) also patched in scripts/l10n/*.vi.py")
    left = sum(1 for e in cat["strings"].values() for u in c.units(e.get("localizations", {}).get("vi")).values()
               if u["state"] == "needs_review")
    print(f"needs_review remaining: {left}")


if __name__ == "__main__":
    main(sys.argv[1:])
