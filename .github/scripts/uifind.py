"""uifind.py <ui.xml> <regex> [--all]

Prints "x y" (centre) of the first uiautomator node whose text or
content-desc matches <regex> (case-insensitive); exit 1 when none does.
With --all, prints every matching label instead (one per line).
"""
import html
import re
import sys

xml_path, pattern = sys.argv[1], sys.argv[2]
show_all = "--all" in sys.argv[3:]
pat = re.compile(pattern, re.I | re.S)  # labels can span lines ("Home\nTab 1 of 5")
try:
    xml = open(xml_path, encoding="utf-8", errors="ignore").read()
except OSError:
    sys.exit(1)
found = False
for m in re.finditer(r"<node [^>]*>", xml):
    n = m.group(0)
    t = re.search(r'text="([^"]*)"', n)
    d = re.search(r'content-desc="([^"]*)"', n)
    label = html.unescape(((t.group(1) if t else "") + " " + (d.group(1) if d else "")).strip())
    if not label or not pat.search(label):
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    if x2 <= x1 or y2 <= y1:
        continue
    found = True
    if show_all:
        print(label.replace("\n", " | "))
    else:
        print((x1 + x2) // 2, (y1 + y2) // 2)
        break
sys.exit(0 if found else 1)
