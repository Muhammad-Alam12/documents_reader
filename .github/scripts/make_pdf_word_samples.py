"""PDFs for the PDF -> Word device check (.github/scripts/pdf_word_check.sh).

  pw-simple.pdf    one column: title, heading, paragraphs, a bordered table
  pw-columns.pdf   two-column article with a title, headings and a chart
  pw-scanned.pdf   pw-simple.pdf rendered to an image only (no text layer)
"""
import os, sys
from reportlab.lib.pagesizes import A4
from reportlab.pdfgen import canvas

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
W, H = A4
LOREM = ("Flutter apps convert documents on the phone. This paragraph has enough "
         "words to wrap over several lines so the converter must join them into "
         "one paragraph in Word instead of separate lines.")

def wrap(c, text, x, y, width, font="Times-Roman", size=11, lead=14):
    c.setFont(font, size)
    line = ""
    for w in text.split():
        t = (line + " " + w).strip()
        if c.stringWidth(t, font, size) > width:
            c.drawString(x, y, line); y -= lead; line = w
        else:
            line = t
    if line:
        c.drawString(x, y, line); y -= lead
    return y

# simple
c = canvas.Canvas(os.path.join(out, "pw-simple.pdf"), pagesize=A4)
c.setFont("Helvetica-Bold", 22); c.drawString(72, H - 80, "Quarterly Report")
c.setFont("Helvetica-Bold", 15); c.drawString(72, H - 120, "1. Summary")
y = wrap(c, LOREM + " " + LOREM, 72, H - 145, W - 144)
c.setFont("Helvetica-Bold", 15); c.drawString(72, y - 20, "2. Numbers")
y -= 50
rows = [["Item", "Q1", "Q2", "Change"], ["Users", "1,200", "1,450", "+21%"],
        ["Revenue", "$4,000", "$4,480", "+12%"], ["Churn", "4.1%", "3.6%", "-0.5"]]
for r, row in enumerate(rows):
    for col, cell in enumerate(row):
        x0, y0 = 72 + col * 110, y - r * 22
        c.rect(x0, y0 - 6, 110, 22)
        c.setFont("Helvetica-Bold" if r == 0 else "Helvetica", 11)
        c.drawString(x0 + 6, y0 + 2, cell)
y = wrap(c, "The table above lists the main numbers for the quarter.", 72, y - 110, W - 144)
c.showPage(); c.save()

# two columns
c = canvas.Canvas(os.path.join(out, "pw-columns.pdf"), pagesize=A4)
c.setFont("Helvetica-Bold", 20); c.drawCentredString(W / 2, H - 80, "A Two Column Article")
c.setFont("Helvetica", 10); c.drawCentredString(W / 2, H - 100, "Muhammad Alam, Rawalpindi")
colw = (W - 144 - 24) / 2
for k, x in enumerate([72, 72 + colw + 24]):
    c.setFont("Helvetica-Bold", 13); c.drawString(x, H - 140, f"{k + 1}. {'Introduction' if k == 0 else 'Method'}")
    y = wrap(c, (("Left" if k == 0 else "Right") + " column. " + LOREM + " ") * 3, x, H - 160, colw, size=10, lead=13)
    if k == 1:
        c.setFillColorRGB(0.2, 0.4, 0.8); c.rect(x, y - 130, colw, 110, fill=1, stroke=0)
        c.setFillColorRGB(0, 0, 0); c.setFont("Helvetica-Oblique", 9); c.drawString(x, y - 145, "Figure 1: A chart.")
c.showPage(); c.save()

# scanned
try:
    import pymupdf
    src = pymupdf.open(os.path.join(out, "pw-simple.pdf"))
    dst = pymupdf.open()
    pix = src[0].get_pixmap(dpi=200)
    p = dst.new_page(width=src[0].rect.width, height=src[0].rect.height)
    p.insert_image(p.rect, pixmap=pix)
    dst.save(os.path.join(out, "pw-scanned.pdf"), deflate=True)
except Exception as e:
    print("no scanned sample:", e)
print(sorted(os.listdir(out)))
