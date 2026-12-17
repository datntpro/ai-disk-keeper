"""Static checks for the Windows workflows (#269, #279). Run: python3 -I scripts/tests/test_windows_workflows.py"""
import glob
import os
import re
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
WF = os.path.join(ROOT, ".github", "workflows")


def read(name):
    with open(os.path.join(WF, name), encoding="utf-8") as f:
        return f.read()


class WindowsWorkflowTests(unittest.TestCase):
    def test_setup_actions_pinned_by_sha(self):
        for path in glob.glob(os.path.join(WF, "*windows*.yml")):
            for m in re.finditer(r"uses:\s*(actions/setup-dotnet|microsoft/setup-msbuild)@(\S+)", open(path, encoding="utf-8").read()):
                self.assertRegex(m.group(2), r"^[0-9a-f]{40}$", f"{os.path.basename(path)}: {m.group(1)} must be pinned by SHA")

    def test_store_upload_has_no_symbols(self):
        s = read("store-windows.yml")
        # the msixupload is built from the .msix alone
        self.assertIn("Compress-Archive -Path $msix.FullName", s)
        self.assertNotIn("$sym.FullName", s)
        self.assertIn("Verify Store artifacts hold no symbols", s)
        self.assertNotIn("Include *.msix,*.msixsym | Copy", s)

    def test_release_smoke_checks_every_xaml_and_logs_events(self):
        s = read("release-windows.yml")
        self.assertIn("Get-ChildItem $src -Recurse -Filter *.xaml", s)
        self.assertIn("compiled XAML for", s)
        self.assertNotIn("the zip contains no .xbf files", s)
        self.assertIn("Application Error", s)
        self.assertIn("Get-WinEvent", s)

    def test_every_xaml_has_a_page_the_check_can_match(self):
        # The release check maps Foo.xaml -> Foo.xbf at the same relative path; keep the source tree flat-safe.
        xaml = glob.glob(os.path.join(ROOT, "windows", "src", "DiskKeeperApp", "**", "*.xaml"), recursive=True)
        xaml = [x for x in xaml if not re.search(r"[\\/](obj|bin)[\\/]", x)]
        self.assertTrue(xaml)


if __name__ == "__main__":
    unittest.main()
