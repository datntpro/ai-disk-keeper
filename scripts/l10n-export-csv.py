#!/usr/bin/env python3
"""Exports Localizable.xcstrings to a CSV the owner can review in Numbers/Excel (UTF-8 with BOM).

Usage: python3 -I scripts/l10n-export-csv.py [-o out.csv] [--catalog PATH] [--sources DIR] [--only-state needs_review]

Columns: key, form (plural category, blank for plain strings), en, vi, state (vi state), context (xcstrings comment),
source (first loc("key") call, file:line). Edit `vi`, and set `state` to `translated` only on rows you approved;
then apply with scripts/l10n-import-csv.py. Rows are sorted by key; plural rows follow the vi forms (Vietnamese only has `other`). Nothing in the catalog changes."""
import argparse, csv, sys
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
import l10n_csv_common as c


def rows(cat, src, only_state=None):
    for key in sorted(cat["strings"]):
        entry = cat["strings"][key]
        locs = entry.get("localizations", {})
        en, vi = c.units(locs.get("en")), c.units(locs.get("vi"))
        forms = sorted(set(vi) or set(en), key=lambda f: (f != "", f != "one", f))
        for form in forms:
            state = vi.get(form, {}).get("state", "")
            if only_state and state != only_state:
                continue
            yield {"key": key, "form": form, "en": en.get(form, {}).get("value", key if not en else ""),
                   "vi": vi.get(form, {}).get("value", ""), "state": state,
                   "context": entry.get("comment", ""), "source": src.get(key, "")}


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("-o", "--output", default="-")
    ap.add_argument("--catalog", default=c.DEFAULT_CAT)
    ap.add_argument("--sources", default=c.DEFAULT_SRC)
    ap.add_argument("--only-state", help="export only rows whose vi state equals this (e.g. needs_review)")
    a = ap.parse_args(argv)
    data = list(rows(c.load(a.catalog), c.source_index(a.sources), a.only_state))
    out = sys.stdout if a.output == "-" else open(a.output, "w", encoding="utf-8-sig", newline="")
    w = csv.DictWriter(out, fieldnames=c.COLUMNS, lineterminator="\r\n")
    w.writeheader()
    w.writerows(data)
    if out is not sys.stdout:
        out.close()
    print(f"exported {len(data)} row(s)", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1:])
