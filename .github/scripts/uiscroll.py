"""uiscroll.py <ui.xml> -> prints "x1 y1 x2 y2" for a swipe that scrolls the
largest vertically scrollable node up by most of its height. Exit 1 when the
dump has no scrollable node. Starting the swipe inside the scrollable area
matters: a swipe that starts on the bottom bar or banner ad does nothing."""
import re, sys
try:
    xml = open(sys.argv[1], encoding="utf-8", errors="ignore").read()
except OSError:
    sys.exit(1)
best = None
for m in re.finditer(r"<node [^>]*>", xml):
    n = m.group(0)
    if 'scrollable="true"' not in n:
        continue
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n)
    if not b:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    h = y2 - y1
    if h < 80 or (x2 - x1) < 100:
        continue
    if best is None or h > best[3] - best[1]:
        best = (x1, y1, x2, y2)
if not best:
    sys.exit(1)
x1, y1, x2, y2 = best
h = y2 - y1
x = (x1 + x2) // 4  # left quarter: away from floating buttons on the right
print(x, y2 - h // 8, x, y1 + h // 8)
