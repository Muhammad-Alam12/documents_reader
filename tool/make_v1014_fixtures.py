#!/usr/bin/env python3
"""Builds the formatting fixtures used by test/v1014_test.dart.

    pip install python-docx openpyxl python-pptx reportlab pillow
    python3 tool/make_v1014_fixtures.py

Writes test/fixtures/v1014/{styled.docx, styled.xlsx, styled.pptx,
styled.pdf, photo_rot.jpg}. Each file holds headings, bold / italic /
underline / strikethrough, colours, highlight, several fonts, tables with
merged cells and shading, lists, a picture and a non-default page setup.
"""
import io
import os

from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(__file__), '..', 'test', 'fixtures', 'v1014')
os.makedirs(OUT, exist_ok=True)


def picture(w=240, h=150, colour=(30, 120, 200)):
    im = Image.new('RGB', (w, h), (250, 250, 250))
    d = ImageDraw.Draw(im)
    d.rectangle([10, 10, w - 10, h - 10], fill=colour)
    d.ellipse([w // 3, h // 4, w // 3 + h // 2, h // 4 + h // 2], fill=(250, 200, 40))
    b = io.BytesIO()
    im.save(b, 'PNG')
    return b.getvalue()


# ------------------------------------------------------------------ DOCX
def make_docx():
    from docx import Document
    from docx.enum.section import WD_ORIENT
    from docx.enum.table import WD_TABLE_ALIGNMENT
    from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK, WD_COLOR_INDEX
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn
    from docx.shared import Cm, Pt, RGBColor

    doc = Document()
    sec = doc.sections[0]
    sec.page_width = Cm(21.59)   # US Letter
    sec.page_height = Cm(27.94)
    sec.left_margin = sec.right_margin = Cm(2.0)
    sec.top_margin = sec.bottom_margin = Cm(2.5)

    # Header and footer with a page number field.
    hp = sec.header.paragraphs[0]
    hp.text = 'DocuAI fixture header'
    hp.alignment = WD_ALIGN_PARAGRAPH.RIGHT
    hp.runs[0].font.color.rgb = RGBColor(0x80, 0x80, 0x80)
    fp = sec.footer.paragraphs[0]
    fp.alignment = WD_ALIGN_PARAGRAPH.CENTER
    fp.add_run('Page ')
    r = fp.add_run()
    for kind, text in (('begin', None), (None, 'PAGE'), ('separate', None), (None, None), ('end', None)):
        if kind:
            el = OxmlElement('w:fldChar')
            el.set(qn('w:fldCharType'), kind)
            r._r.append(el)
        elif text:
            it = OxmlElement('w:instrText')
            it.text = text
            r._r.append(it)
        else:
            t = OxmlElement('w:t')
            t.text = '1'
            r._r.append(t)

    doc.add_heading('Quarterly Report', level=0)  # Title style
    doc.add_heading('1. Introduction', level=1)
    p = doc.add_paragraph()
    p.add_run('This paragraph has ')
    p.add_run('bold').bold = True
    p.add_run(', ')
    p.add_run('italic').italic = True
    p.add_run(', ')
    p.add_run('underlined').underline = True
    p.add_run(', ')
    s = p.add_run('struck')
    s.font.strike = True
    p.add_run(' and ')
    c = p.add_run('red coloured')
    c.font.color.rgb = RGBColor(0xC0, 0x00, 0x00)
    p.add_run(' text, plus a ')
    h = p.add_run('highlighted phrase')
    h.font.highlight_color = WD_COLOR_INDEX.YELLOW
    p.add_run('. The paragraph is justified so that both edges line up neatly '
              'across the width of the page, which is typical for reports.')
    p.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY

    for font, size in (('Arial', 12), ('Times New Roman', 13), ('Courier New', 10), ('Georgia', 11)):
        q = doc.add_paragraph()
        rr = q.add_run(f'{font} {size}pt sample text.')
        rr.font.name = font
        rr.font.size = Pt(size)

    c = doc.add_paragraph('Centred paragraph')
    c.alignment = WD_ALIGN_PARAGRAPH.CENTER
    rgt = doc.add_paragraph('Right aligned paragraph')
    rgt.alignment = WD_ALIGN_PARAGRAPH.RIGHT
    ind = doc.add_paragraph('Indented paragraph with a first-line indent that wraps onto a second '
                            'line so the indent is visible in the output document.')
    ind.paragraph_format.left_indent = Cm(1.5)
    ind.paragraph_format.first_line_indent = Cm(1.0)

    doc.add_heading('1.1 Lists', level=2)
    for t in ('First bullet', 'Second bullet', 'Third bullet'):
        doc.add_paragraph(t, style='List Bullet')
    for t in ('Step one', 'Step two', 'Step three'):
        doc.add_paragraph(t, style='List Number')

    doc.add_heading('2. Figures', level=1)
    doc.add_picture(io.BytesIO(picture()), width=Cm(6))
    doc.add_paragraph('Figure 1: a picture at 6 cm wide.').runs[0].italic = True

    doc.add_heading('3. Table', level=1)
    t = doc.add_table(rows=4, cols=3)
    t.style = 'Table Grid'
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    hdr = t.rows[0].cells
    hdr[0].text = 'Region'
    hdr[1].text = 'Q1'
    hdr[2].text = 'Q2'
    for cell in hdr:
        cell.paragraphs[0].runs[0].bold = True
        tcPr = cell._tc.get_or_add_tcPr()
        shd = OxmlElement('w:shd')
        shd.set(qn('w:val'), 'clear')
        shd.set(qn('w:fill'), 'D9E2F3')
        tcPr.append(shd)
    rows = [('North', '120', '135'), ('South', '98', '110')]
    for i, row in enumerate(rows, start=1):
        for j, v in enumerate(row):
            t.rows[i].cells[j].text = v
    merged = t.rows[3].cells[0].merge(t.rows[3].cells[2])
    merged.text = 'Merged total row across three columns'
    for i, w in enumerate((Cm(5), Cm(3), Cm(3))):
        for row in t.rows:
            row.cells[i].width = w

    # Landscape section.
    new = doc.add_section()
    new.orientation = WD_ORIENT.LANDSCAPE
    new.page_width, new.page_height = sec.page_height, sec.page_width
    doc.add_heading('4. Landscape page', level=1)
    doc.add_paragraph('This section is landscape.')
    pb = doc.add_paragraph('Text before a page break.')
    pb.add_run().add_break(WD_BREAK.PAGE)
    doc.add_paragraph('Text after the page break.')
    doc.save(os.path.join(OUT, 'styled.docx'))


# ------------------------------------------------------------------ XLSX
def make_xlsx():
    from openpyxl import Workbook
    from openpyxl.drawing.image import Image as XImage
    from openpyxl.styles import Alignment, Border, Font, PatternFill, Side

    wb = Workbook()
    ws = wb.active
    ws.title = 'Sales'
    ws.page_setup.orientation = 'landscape'
    ws.page_setup.fitToWidth = 1
    ws.sheet_properties.pageSetUpPr.fitToPage = True
    ws.merge_cells('A1:D1')
    ws['A1'] = 'Sales Summary 2026'
    ws['A1'].font = Font(name='Arial', size=16, bold=True, color='1F4E79')
    ws['A1'].alignment = Alignment(horizontal='center')
    thin = Side(style='thin', color='000000')
    head = ['Product', 'Units', 'Price', 'Total']
    for i, h in enumerate(head, start=1):
        c = ws.cell(row=2, column=i, value=h)
        c.font = Font(bold=True, color='FFFFFF')
        c.fill = PatternFill('solid', fgColor='4472C4')
        c.border = Border(top=thin, bottom=thin, left=thin, right=thin)
        c.alignment = Alignment(horizontal='center')
    data = [('Widget', 10, 2.5), ('Gadget', 4, 12.75), ('Doohickey with a long name that wraps', 7, 1.2)]
    for r, (n, u, p) in enumerate(data, start=3):
        ws.cell(row=r, column=1, value=n).alignment = Alignment(wrap_text=True)
        ws.cell(row=r, column=2, value=u)
        c = ws.cell(row=r, column=3, value=p)
        c.number_format = '"$"#,##0.00'
        t = ws.cell(row=r, column=4, value=u * p)
        t.number_format = '#,##0.00'
        for col in range(1, 5):
            ws.cell(row=r, column=col).border = Border(top=thin, bottom=thin, left=thin, right=thin)
    ws['A6'] = 'Total'
    ws['A6'].font = Font(bold=True, italic=True, underline='single')
    ws['D6'] = '=SUM(D3:D5)'
    ws['D6'].font = Font(bold=True, color='C00000')
    ws['A7'] = 'Struck note'
    ws['A7'].font = Font(strike=True, name='Times New Roman', size=12)
    ws['B7'] = 0.256
    ws['B7'].number_format = '0.0%'
    ws.column_dimensions['A'].width = 24
    ws.column_dimensions['B'].width = 9
    ws.column_dimensions['C'].width = 11
    ws.column_dimensions['D'].width = 13
    ws.row_dimensions[1].height = 28
    img = XImage(io.BytesIO(picture(160, 100, (200, 60, 60))))
    ws.add_image(img, 'F2')
    ws2 = wb.create_sheet('Notes')
    ws2['A1'] = 'Second sheet'
    ws2['A1'].font = Font(size=14, italic=True)
    wb.save(os.path.join(OUT, 'styled.xlsx'))


# ------------------------------------------------------------------ PPTX
def make_pptx():
    from pptx import Presentation
    from pptx.dml.color import RGBColor
    from pptx.enum.shapes import MSO_SHAPE
    from pptx.enum.text import PP_ALIGN
    from pptx.util import Inches, Pt

    prs = Presentation()
    prs.slide_width = Inches(13.333)
    prs.slide_height = Inches(7.5)
    s = prs.slides.add_slide(prs.slide_layouts[0])
    s.shapes.title.text = 'Product Launch'
    s.placeholders[1].text = 'Subtitle in the theme font'
    s2 = prs.slides.add_slide(prs.slide_layouts[5])  # title only
    s2.shapes.title.text = 'Shapes, text and a table'
    box = s2.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(0.6), Inches(1.6), Inches(4), Inches(2))
    box.fill.solid()
    box.fill.fore_color.rgb = RGBColor(0x44, 0x72, 0xC4)
    box.line.color.rgb = RGBColor(0x1F, 0x3A, 0x6E)
    tf = box.text_frame
    tf.text = 'Blue rounded box'
    tf.paragraphs[0].runs[0].font.bold = True
    tf.paragraphs[0].runs[0].font.size = Pt(24)
    tf.paragraphs[0].runs[0].font.color.rgb = RGBColor(0xFF, 0xFF, 0xFF)
    tb = s2.shapes.add_textbox(Inches(5), Inches(1.6), Inches(4), Inches(2))
    tf = tb.text_frame
    tf.text = 'Bullet one'
    for t in ('Bullet two', 'Bullet three'):
        p = tf.add_paragraph()
        p.text = t
    r = tf.paragraphs[0].runs[0]
    r.font.name = 'Georgia'
    r.font.italic = True
    r.font.size = Pt(20)
    r.font.color.rgb = RGBColor(0xC0, 0x00, 0x00)
    p = tf.paragraphs[2]
    p.alignment = PP_ALIGN.RIGHT
    s2.shapes.add_picture(io.BytesIO(picture()), Inches(9.5), Inches(1.6), Inches(3))
    rows, cols = 3, 3
    tbl = s2.shapes.add_table(rows, cols, Inches(0.6), Inches(4.2), Inches(8), Inches(1.5)).table
    for i in range(rows):
        for j in range(cols):
            tbl.cell(i, j).text = f'R{i}C{j}'
    tbl.cell(1, 1).fill.solid()
    tbl.cell(1, 1).fill.fore_color.rgb = RGBColor(0xFF, 0xC0, 0x00)
    el = s2.shapes.add_shape(MSO_SHAPE.OVAL, Inches(9.5), Inches(4.2), Inches(2), Inches(1.5))
    el.fill.solid()
    el.fill.fore_color.rgb = RGBColor(0x70, 0xAD, 0x47)
    prs.save(os.path.join(OUT, 'styled.pptx'))


# ------------------------------------------------------------------ PDF
def make_pdf():
    from reportlab.lib.colors import HexColor, black
    from reportlab.lib.pagesizes import A4
    from reportlab.lib.utils import ImageReader
    from reportlab.pdfgen import canvas

    path = os.path.join(OUT, 'styled.pdf')
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    c.setFont('Helvetica-Bold', 22)
    c.setFillColor(HexColor('#1F4E79'))
    c.drawString(72, h - 90, 'Annual Summary')
    c.setFont('Helvetica-Bold', 15)
    c.setFillColor(black)
    c.drawString(72, h - 125, 'Overview')
    c.setFont('Times-Roman', 11)
    y = h - 150
    for line in ('The company grew steadily this year across all regions and',
                 'products, and the outlook for next year remains positive.'):
        c.drawString(72, y, line)
        y -= 15
    # Underlined and struck words.
    c.drawString(72, y, 'An underlined phrase')
    tw = c.stringWidth('An underlined phrase', 'Times-Roman', 11)
    c.setLineWidth(0.7)
    c.line(72, y - 2, 72 + tw, y - 2)
    c.drawString(250, y, 'struck words')
    sw = c.stringWidth('struck words', 'Times-Roman', 11)
    c.line(250, y + 3.5, 250 + sw, y + 3.5)
    y -= 18
    c.setFillColor(HexColor('#FFFF00'))
    hw = c.stringWidth('highlighted text', 'Times-Roman', 11)
    c.rect(72, y - 3, hw, 13, fill=1, stroke=0)
    c.setFillColor(black)
    c.drawString(72, y, 'highlighted text')
    y -= 24
    c.setFont('Helvetica', 11)
    for i, t in enumerate(('First point', 'Second point', 'Third point')):
        c.drawString(80, y, '\u2022')
        c.drawString(95, y, t)
        y -= 15
    y -= 10
    c.setFont('Helvetica-Bold', 15)
    c.drawString(72, y, 'Figures')
    y -= 25
    # Table
    c.setFont('Helvetica-Bold', 10)
    cols = [72, 200, 290, 380]
    head = ['Region', 'Units', 'Revenue', 'Growth']
    for x, t in zip(cols, head):
        c.drawString(x + 4, y, t)
    c.setLineWidth(0.5)
    top = y + 12
    rows = [('North', '1,200', '$45,000', '4.5%'), ('South', '980', '$38,200', '3.1%'),
            ('East', '1,430', '$52,900', '6.0%')]
    c.setFont('Helvetica', 10)
    for r in rows:
        y -= 16
        for x, t in zip(cols, r):
            c.drawString(x + 4, y, t)
    bottom = y - 5
    for x in cols + [470]:
        c.line(x, top, x, bottom)
    yy = top
    for _ in range(len(rows) + 2):
        c.line(72, yy, 470, yy)
        yy -= 16
    y = bottom - 30
    c.drawImage(ImageReader(io.BytesIO(picture())), 72, y - 120, width=192, height=120)
    c.showPage()
    c.setFont('Courier', 12)
    c.drawString(72, h - 90, 'Page two in Courier.')
    c.save()


def make_rotated_jpeg():
    from PIL import Image as PImage
    im = PImage.new('RGB', (300, 150), (255, 255, 255))
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, 150, 150], fill=(220, 30, 30))  # red left half
    exif = im.getexif()
    exif[0x0112] = 6  # rotate 90 CW when shown
    im.save(os.path.join(OUT, 'photo_rot.jpg'), exif=exif.tobytes())


if __name__ == '__main__':
    make_docx()
    make_xlsx()
    make_pptx()
    make_pdf()
    make_rotated_jpeg()
    print('fixtures written to', os.path.abspath(OUT))
