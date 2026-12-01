#!/usr/bin/env python3
"""Applies an owner-edited review CSV (from l10n-export-csv.py) back into Localizable.xcstrings.

Usage: python3 -I scripts/l10n-import-csv.py review.csv [--dry-run] [--from-prereview] [--catalog PATH] [--vi-files DIR]

Per row (matched by key + form; the `en` column is read-only and ignored):
  * `vi` differs from the catalog  -> the value is updated; the state becomes needs_review unless the row says translated.
  * `state` is exactly `translated` -> that row (and only that row) is marked translated.
  * anything else leaves the state alone. Nothing is ever marked translated implicitly.
Errors (exit 1, nothing written): unknown key/form, empty vi, or format specifiers (%@, %lld, ...) that differ from en.
--dry-run prints the diff summary and writes nothing.
An edited value that also lives in scripts/l10n/*.vi.py is patched there too (so `l10n-regen.sh --verify` stays green);
pass --vi-files '' to skip. Excel may re-save with `;` or tab separators: the delimiter is auto-detected."""
import argparse, csv, io, os, sys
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


def read_prereview(path):
    """Maps the pre-review CSV onto import rows: vi = vi_suggested (else vi_current), `key/plural.X` -> key + form X,
    state = translated only where the `approved` column says yes (y/yes/true/1/x)."""
    text = open(path, encoding="utf-8-sig", newline="").read()
    r = csv.DictReader(io.StringIO(text, newline=""), delimiter=max(",;\t", key=text.split("\n", 1)[0].count))
    missing = {"key", "vi_suggested"} - set(r.fieldnames or [])
    if missing:
        sys.exit(f"error: pre-review CSV lacks column(s): {', '.join(sorted(missing))}")
    out = []
    for row in r:
        key, _, form = row["key"].partition("/plural.")
        yes = (row.get("approved") or "").strip().lower() in ("y", "yes", "true", "1", "x")
        out.append({"key": key, "form": form, "vi": row["vi_suggested"] or row.get("vi_current", ""),
                    "state": "translated" if yes else ""})
    return out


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


def check_locatable(changes, vi_dir):
    """Errors for edited values whose vi-file source is missing or ambiguous (we refuse rather than desync --verify)."""
    if not vi_dir:
        return []
    where, owned = c.locate_all(vi_dir), c.vi_file_keys(vi_dir)
    errs = []
    for ch in changes:
        if ch["new"] == ch["old"] or ch["key"] not in owned:   # keys in no vi file (pre-vi-file baseline) are catalog-only
            continue
        n = len(where.get((ch["key"], ch["form"]), []))
        if n != 1:
            errs.append(f"{ch['key']}{'#' + ch['form'] if ch['form'] else ''}: "
                        f"{'no' if n == 0 else n} editable source location(s) in scripts/l10n/*.vi.py; refusing to update only the catalog")
    return errs


def patch_vi_files(changes, vi_dir):
    """Rewrites edited values inside scripts/l10n/*.vi.py. Returns the set of patched (key, form)."""
    wanted = {(ch["key"], ch["form"]): ch["new"] for ch in changes if ch["new"] != ch["old"]}
    where = c.locate_all(vi_dir)
    wanted = {i: t for i, t in wanted.items() if i in where}
    per_file = {}
    for ident, text in wanted.items():
        (path, a, b), = where[ident]
        per_file.setdefault(path, []).append((a, b, text))
    for path, edits in per_file.items():
        src = open(path, encoding="utf-8").read()
        open(path, "w", encoding="utf-8").write(c.patch_text(src, edits))
    return set(wanted)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("csv")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--catalog", default=c.DEFAULT_CAT)
    ap.add_argument("--from-prereview", action="store_true",
                    help="CSV is reports/ADK-vi-prereview/review.csv (key,en,vi_current,vi_suggested,class,reason,approved)")
    ap.add_argument("--vi-files", default=os.path.join(c.ROOT, "scripts", "l10n"))
    a = ap.parse_args(argv)
    cat = c.load(a.catalog)
    rows = read_prereview(a.csv) if a.from_prereview else read_rows(a.csv)
    changes, errors = plan(cat, rows)
    errors += check_locatable(changes, a.vi_files)
    edited = [x for x in changes if x["new"] != x["old"]]
    marked = [x for x in changes if x["new_state"] == "translated" and x["old_state"] != "translated"]
    demoted = [x for x in changes if x["old_state"] == "translated" and x["new_state"] != "translated"]
    print(f"{'DRY RUN: ' if a.dry_run else ''}{len(edited)} value edit(s), {len(marked)} row(s) -> translated, "
          f"{len(demoted)} translated row(s) back to needs_review, {len(errors)} error(s)")
    for x in edited[:50]:
        print(f"  ~ {x['key']}{'#' + x['form'] if x['form'] else ''}\n      - {x['old']!r}\n      + {x['new']!r}")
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
