#!/usr/bin/env python3
"""Renders the CHANGELOG section "## macOS <version>" as a small HTML fragment for the appcast's embedded <description>.
Usage: python3 -I scripts/render-appcast-notes.py <version> <CHANGELOG.md>
Everything is HTML-escaped first; the output never contains the CDATA terminator."""
import html, re, sys

version, path = sys.argv[1], sys.argv[2]
text = open(path, encoding="utf-8").read()
m = re.search(r"^## macOS %s\b[^\n]*\n(.*?)(?=^## |\Z)" % re.escape(version), text, re.S | re.M)
out, in_list = [], False
if m:
    for line in m.group(1).splitlines():
        line = line.rstrip()
        item = line.startswith("- ")
        if in_list and not item:
            out.append("</ul>")
            in_list = False
        if not line.strip():
            continue
        body = html.escape(line[2:] if item else line.lstrip("# "), quote=False)
        body = re.sub(r"`([^`]*)`", r"<code>\1</code>", body)
        if line.startswith("#"):
            out.append("<h3>%s</h3>" % body)
        elif item:
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append("<li>%s</li>" % body)
        else:
            out.append("<p>%s</p>" % body)
    if in_list:
        out.append("</ul>")
print("\n".join(out) if out else "<p>Version %s.</p>" % html.escape(version))
