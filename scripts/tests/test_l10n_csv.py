"""Run: python3 -I scripts/tests/test_l10n_csv.py   (stdlib only; no build needed)"""
import csv, importlib.util, json, os, shutil, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.dirname(HERE)
FIX = os.path.join(HERE, "fixtures")
EXPORT, IMPORT = (os.path.join(SCRIPTS, n) for n in ("l10n-export-csv.py", "l10n-import-csv.py"))


def run(*args, ok=True):
    p = subprocess.run([sys.executable, "-I", *args], capture_output=True, text=True)
    if ok and p.returncode:
        raise AssertionError(p.stderr + p.stdout)
    return p


def states(cat):
    out = {}
    for k, e in cat["strings"].items():
        v = e["localizations"]["vi"]
        if "variations" in v:
            for f, u in v["variations"]["plural"].items():
                out[f"{k}#{f}"] = (u["stringUnit"]["value"], u["stringUnit"]["state"])
        else:
            out[k] = (v["stringUnit"]["value"], v["stringUnit"]["state"])
    return out


class CsvTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.cat = os.path.join(self.tmp, "Localizable.xcstrings")
        shutil.copy(os.path.join(FIX, "mini.xcstrings"), self.cat)
        self.vi_dir = os.path.join(self.tmp, "l10n")
        os.mkdir(self.vi_dir)
        shutil.copy(os.path.join(FIX, "mini.vi.py"), os.path.join(self.vi_dir, "mini.vi.py"))
        self.csv = os.path.join(self.tmp, "r.csv")
        run(EXPORT, "--catalog", self.cat, "--sources", os.path.join(FIX, "Sources"), "-o", self.csv)

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def rows(self):
        with open(self.csv, encoding="utf-8-sig", newline="") as f:
            return list(csv.DictReader(f))

    def save(self, rows):
        with open(self.csv, "w", encoding="utf-8-sig", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]))
            w.writeheader(); w.writerows(rows)

    def imp(self, *extra, ok=True):
        return run(IMPORT, self.csv, "--catalog", self.cat, "--vi-files", self.vi_dir, *extra, ok=ok)

    def test_export_shape(self):
        self.assertTrue(open(self.csv, "rb").read().startswith(b"\xef\xbb\xbf"))
        rows = {(r["key"], r["form"]): r for r in self.rows()}
        self.assertEqual(len(rows), 11)  # 4 originals (items has only `other`) + 7 added
        h = rows[("a.hello", "")]
        self.assertEqual(h["en"], 'Hello, "world"\nline two')
        self.assertEqual(h["context"], "Greeting, shown on first launch")
        self.assertEqual(h["source"], "Sources/View.swift:4")
        self.assertEqual(rows[("a.done", "")]["state"], "translated")
        self.assertEqual(rows[("a.items", "other")]["en"], "%lld items")

    def test_only_state(self):
        run(EXPORT, "--catalog", self.cat, "--sources", FIX, "-o", self.csv, "--only-state", "needs_review")
        self.assertNotIn("a.done", {r["key"] for r in self.rows()})
        self.assertIn("a.items", {r["key"] for r in self.rows()})

    def test_unedited_import_changes_nothing(self):
        before = open(self.cat, encoding="utf-8").read()
        self.imp()
        self.assertEqual(states(json.load(open(self.cat))), states(json.loads(before)))

    def test_only_translated_rows_are_marked(self):
        rows = self.rows()
        for r in rows:
            if r["key"] == "a.hello":
                r["vi"], r["state"] = "Chào bạn", "translated"
            if r["key"] == "a.count":
                r["vi"] = "đã kiểm tra %@/%lld"      # edited, but not approved
            if r["key"] == "a.items" and r["form"] == "other":
                r["state"] = "translated"            # approved as is
        self.save(rows)
        self.imp()
        s = states(json.load(open(self.cat, encoding="utf-8")))
        self.assertEqual(s["a.hello"], ("Chào bạn", "translated"))
        self.assertEqual(s["a.count"], ("đã kiểm tra %@/%lld", "needs_review"))
        self.assertEqual(s["a.items#other"], ("%lld mục", "translated"))
        self.assertEqual(s["a.done"], ("Xong", "translated"))
        # edited value is mirrored into the vi file so `l10n-regen.sh --verify` keeps passing
        text = open(os.path.join(self.vi_dir, "mini.vi.py"), encoding="utf-8").read()
        self.assertIn('"a.hello": "Chào bạn"', text)
        self.assertIn('"a.count": "đã kiểm tra %@/%lld"', text)
        self.assertIn('"vi": {"other": "%lld mục"}', text)

    def test_translated_row_edited_without_state_reverts_to_needs_review(self):
        rows = self.rows()
        for r in rows:
            if r["key"] == "a.done":
                r["vi"], r["state"] = "Hoàn tất", "needs_review"
        self.save(rows)
        self.imp()
        self.assertEqual(states(json.load(open(self.cat, encoding="utf-8")))["a.done"], ("Hoàn tất", "needs_review"))

    def test_dry_run_writes_nothing(self):
        rows = self.rows()
        h = next(r for r in rows if r["key"] == "a.hello")
        h["vi"], h["state"] = "Khác", "translated"
        self.save(rows)
        before = open(self.cat, "rb").read()
        p = self.imp("--dry-run")
        self.assertIn("DRY RUN: 1 value edit(s), 1 row(s) -> translated", p.stdout)
        self.assertEqual(open(self.cat, "rb").read(), before)

    def test_errors_block_everything(self):
        rows = self.rows()
        for r in rows:
            if r["key"] == "a.hello":
                r["vi"], r["state"] = "Chào", "translated"
            if r["key"] == "a.count":
                r["vi"] = "%@ đã kiểm tra"           # lost %lld
        rows.append(dict(rows[0], key="nope"))
        self.save(rows)
        before = open(self.cat, "rb").read()
        p = self.imp(ok=False)
        self.assertEqual(p.returncode, 1)
        self.assertIn("format specifiers", p.stderr)
        self.assertIn("not in the catalog", p.stderr)
        self.assertEqual(open(self.cat, "rb").read(), before)

    def test_every_assignment_form_is_patched(self):
        new = {"b.update": "Cập nhật mới", "b.subscript": "Chỉ mục mới", "protected.why.b.why": "Lý do mới",
               "protected.why.b.whyUp": "Lý do 2 mới", "b.pl.sub": "%lld mục a mới", "b.pl.upd": "%lld mục b mới"}
        rows = self.rows()
        for r in rows:
            if r["key"] in new:
                r["vi"] = new[r["key"]]
            if r["key"] == "c.orphan":
                r["vi"] = "Mồ côi mới"          # not in any vi file: catalog-only, allowed
        self.save(rows)
        self.imp()
        text = open(os.path.join(self.vi_dir, "mini.vi.py"), encoding="utf-8").read()
        for v in new.values():
            self.assertIn(v, text)
        s = states(json.load(open(self.cat, encoding="utf-8")))
        self.assertEqual(s["c.orphan"], ("Mồ côi mới", "needs_review"))
        # the patched vi file must still evaluate to exactly the catalog values (what `l10n-regen.sh --verify` checks)
        import runpy
        ns = runpy.run_path(os.path.join(self.vi_dir, "mini.vi.py"))
        self.assertEqual(ns["VI"]["b.update"], "Cập nhật mới")
        self.assertEqual(ns["VI"]["b.subscript"], "Chỉ mục mới")
        self.assertEqual(ns["WHY"]["b.whyUp"], "Lý do 2 mới")
        self.assertEqual(ns["PLURALS"]["b.pl.sub"]["vi"]["other"], "%lld mục a mới")
        self.assertEqual(ns["PLURALS"]["b.pl.upd"]["vi"]["other"], "%lld mục b mới")

    def test_unlocatable_source_is_refused_not_silently_desynced(self):
        path = os.path.join(self.vi_dir, "mini.vi.py")
        text = open(path, encoding="utf-8").read().replace('VI["b.subscript"] = "Chỉ mục"', 'VI["b.sub" + "script"] = "Chỉ mục"')
        open(path, "w", encoding="utf-8").write(text)         # computed key: defined, but the patcher cannot find it
        rows = self.rows()
        next(r for r in rows if r["key"] == "b.subscript")["vi"] = "Khác"
        self.save(rows)
        before = open(self.cat, "rb").read()
        p = self.imp(ok=False)
        self.assertEqual(p.returncode, 1)
        self.assertIn("b.subscript", p.stderr)
        self.assertIn("refusing to update only the catalog", p.stderr)
        self.assertEqual(open(self.cat, "rb").read(), before)

    def test_prereview_mapping(self):
        pre = os.path.join(self.tmp, "pre.csv")
        with open(pre, "w", encoding="utf-8", newline="") as f:
            w = csv.writer(f)
            w.writerow(["key", "en", "vi_current", "vi_suggested", "class", "reason", "approved"])
            w.writerow(["a.hello", "x", "Xin chào", "Chào bạn", "FIX", "", "yes"])
            w.writerow(["a.count", "x", "%@/%lld đã kiểm tra", "%@ / %lld xong", "FIX", "", ""])
            w.writerow(["a.items/plural.other", "x", "%lld mục", "%lld mục", "OK", "", "y"])
        run(IMPORT, pre, "--from-prereview", "--catalog", self.cat, "--vi-files", self.vi_dir)
        s = states(json.load(open(self.cat, encoding="utf-8")))
        self.assertEqual(s["a.hello"], ("Chào bạn", "translated"))
        self.assertEqual(s["a.count"], ("%@ / %lld xong", "needs_review"))   # not approved
        self.assertEqual(s["a.items#other"], ("%lld mục", "translated"))

    def test_repo_catalog_every_vi_file_key_has_exactly_one_source(self):
        sys.path.insert(0, SCRIPTS)
        import l10n_csv_common as c
        vi_dir = os.path.join(SCRIPTS, "l10n")
        cat, where, owned = c.load(c.DEFAULT_CAT), c.locate_all(vi_dir), c.vi_file_keys(vi_dir)
        self.assertGreater(len(owned), 500)
        bad = [(k, f) for k in sorted(owned) for f in c.units(cat["strings"][k]["localizations"]["vi"])
               if len(where.get((k, f), [])) != 1]
        self.assertEqual(bad, [], "keys the CSV importer could not patch in scripts/l10n/*.vi.py")

    def test_semicolon_delimited_excel_resave(self):
        text = open(self.csv, encoding="utf-8-sig", newline="").read()
        rows = self.rows()
        with open(self.csv, "w", encoding="utf-8-sig", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]), delimiter=";")
            w.writeheader(); w.writerows(rows)
        self.imp("--dry-run")


if __name__ == "__main__":
    unittest.main()
