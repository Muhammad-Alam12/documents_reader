"""Writes the sample files for the emulator smoke test.

  sample.pdf            3 plain pages
  sample-compressed.pdf object streams + xref stream (PDF 1.5 "compressed")
  sample.docx           two paragraphs
  sample.xlsx           two sheets ("Data", "Summary"), bold header, merged cells
  sample.csv            header + rows
  sample.xls            legacy Excel 97-2003 (xlwt), two sheets
  sample.pptx           two slides with text, the second with a picture
  sample.ppt            legacy PowerPoint 97-2003 (repo fixture)
  sample.doc            legacy Word 97-2003 (repo fixture)
  sample.txt            plain text

Each file carries a marker the smoke script looks for once it is open.
"""
import io, os, shutil, sys

out = sys.argv[1]
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.makedirs(out, exist_ok=True)

from reportlab.pdfgen import canvas

c = canvas.Canvas(os.path.join(out, "sample.pdf"))
for i in range(3):
    c.drawString(72, 720, f"DocuAI smoke test page {i + 1}")
    c.showPage()
c.save()

# Compressed PDF: re-save with object streams (pikepdf), else the repo fixture.
try:
    import pikepdf

    buf = io.BytesIO()
    c = canvas.Canvas(buf, pageCompression=1)
    for i in range(2):
        c.drawString(72, 720, f"Compressed PDF page {i + 1}")
        c.showPage()
    c.save()
    with pikepdf.open(io.BytesIO(buf.getvalue())) as pdf:
        pdf.save(
            os.path.join(out, "sample-compressed.pdf"),
            object_stream_mode=pikepdf.ObjectStreamMode.generate,
            compress_streams=True,
        )
except Exception as e:  # noqa: BLE001
    print("pikepdf unavailable, using fixture:", e)
    shutil.copy(os.path.join(root, "test/fixtures/objstm.pdf"), os.path.join(out, "sample-compressed.pdf"))

from openpyxl import Workbook
from openpyxl.styles import Font

wb = Workbook()
ws = wb.active
ws.title = "Data"
ws.append(["Name", "Qty", "Price"])
for cell in ws[1]:
    cell.font = Font(bold=True)
for i in range(20):
    ws.append([f"Item {i}", i, i * 1.5])
ws.merge_cells("E1:G2")
ws["E1"] = "Merged header"
s2 = wb.create_sheet("Summary")
s2["A1"] = "Total"
s2["B1"] = "=SUM(Data!B2:B21)"
wb.save(os.path.join(out, "sample.xlsx"))

with open(os.path.join(out, "sample.csv"), "w") as f:
    f.write("City,Population\nKarachi,20000000\nLahore,13000000\nIslamabad,1200000\n")

import xlwt

x = xlwt.Workbook()
a = x.add_sheet("Legacy")
a.write(0, 0, "Region")
a.write(0, 1, "Sales")
for i, (r, v) in enumerate([("North", 120), ("South", 95), ("East", 60)]):
    a.write(i + 1, 0, r)
    a.write(i + 1, 1, v)
a.write_merge(5, 5, 0, 2, "Merged legacy row")
b = x.add_sheet("Second")
b.write(0, 0, "Second sheet")
x.save(os.path.join(out, "sample.xls"))

from pptx import Presentation
from pptx.util import Inches
from PIL import Image

img = io.BytesIO()
Image.new("RGB", (320, 200), (40, 120, 220)).save(img, "PNG")
img.seek(0)
p = Presentation()
for i in range(2):
    s = p.slides.add_slide(p.slide_layouts[1])
    s.shapes.title.text = f"Smoke slide {i + 1}"
    s.placeholders[1].text = "DocuAI smoke test"
    if i == 1:
        s.shapes.add_picture(img, Inches(5), Inches(4), Inches(3), Inches(1.9))
p.save(os.path.join(out, "sample.pptx"))

shutil.copy(os.path.join(root, "test/fixtures/legacy.ppt"), os.path.join(out, "sample.ppt"))
# Legacy Word 97-2003 (Apache POI test-data SampleDoc.doc, Apache-2.0)
shutil.copy(os.path.join(root, "test/fixtures/legacy.doc"), os.path.join(out, "sample.doc"))

from docx import Document

d = Document()
d.add_heading("DocuAI Word sample", 1)
d.add_paragraph("This Word document is part of the smoke test.")
d.save(os.path.join(out, "sample.docx"))

with open(os.path.join(out, "sample.txt"), "w") as f:
    f.write("Plain text sample for DocuAI.\nSecond line.\n")

print(sorted(os.listdir(out)))
