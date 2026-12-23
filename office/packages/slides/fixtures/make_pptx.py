"""Fixtures made with python-pptx (MIT). Run: bash fixtures/make_fixtures.sh"""
import io
import sys

from PIL import Image, ImageDraw
from pptx import Presentation
from pptx.chart.data import CategoryChartData
from pptx.dml.color import RGBColor
from pptx.enum.chart import XL_CHART_TYPE
from pptx.enum.shapes import MSO_SHAPE, MSO_CONNECTOR
from pptx.enum.text import PP_ALIGN
from pptx.util import Emu, Pt

out = sys.argv[1]


def basic():
    prs = Presentation()
    prs.slide_width = Emu(12192000)  # 13.333 in = 960 pt
    prs.slide_height = Emu(6858000)  # 7.5 in = 540 pt
    # 1: title slide
    s = prs.slides.add_slide(prs.slide_layouts[0])
    s.shapes.title.text = "Quartalsbericht 2027"
    s.placeholders[1].text = "Vertrieb und Entwicklung"
    s.notes_slide.notes_text_frame.text = "Begrüßung und Agenda"
    # 2: bullets with formatting
    s = prs.slides.add_slide(prs.slide_layouts[1])
    s.shapes.title.text = "Ergebnisse"
    tf = s.placeholders[1].text_frame
    tf.text = "Umsatz plus 40 Prozent"
    p = tf.add_paragraph()
    r = p.add_run()
    r.text = "Fett und rot"
    r.font.bold = True
    r.font.color.rgb = RGBColor(0xDC, 0x26, 0x26)
    p = tf.add_paragraph()
    p.text = "Unterpunkt kursiv"
    p.level = 1
    p.runs[0].font.italic = True
    p = tf.add_paragraph()
    p.text = "Zentriert"
    p.alignment = PP_ALIGN.CENTER
    # 3: shapes
    s = prs.slides.add_slide(prs.slide_layouts[5])
    s.shapes.title.text = "Formen"
    kinds = [MSO_SHAPE.RECTANGLE, MSO_SHAPE.ROUNDED_RECTANGLE, MSO_SHAPE.OVAL, MSO_SHAPE.ISOSCELES_TRIANGLE,
             MSO_SHAPE.RIGHT_ARROW, MSO_SHAPE.STAR_5_POINT, MSO_SHAPE.RECTANGULAR_CALLOUT]
    for i, k in enumerate(kinds):
        sh = s.shapes.add_shape(k, Pt(40 + i * 130), Pt(200), Pt(110), Pt(90))
        sh.fill.solid()
        sh.fill.fore_color.rgb = RGBColor(0xEA, 0x58, 0x0C) if i % 2 == 0 else RGBColor(0x25, 0x63, 0xEB)
        sh.line.color.rgb = RGBColor(0x18, 0x18, 0x1B)
        if i == 0:
            sh.text = "Box"
        if i == 1:
            sh.rotation = 15
    ln = s.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Pt(40), Pt(400), Pt(900), Pt(400))
    ln.line.color.rgb = RGBColor(0x09, 0x09, 0x0B)
    ln.line.width = Pt(2)
    tb = s.shapes.add_textbox(Pt(40), Pt(430), Pt(600), Pt(50))
    tb.text_frame.text = "Freies Textfeld 24 pt"
    tb.text_frame.paragraphs[0].runs[0].font.size = Pt(24)
    prs.save(f"{out}/basic.pptx")


def png_bytes(w, h, color):
    im = Image.new("RGB", (w, h), color)
    d = ImageDraw.Draw(im)
    d.ellipse((w * 0.25, h * 0.2, w * 0.75, h * 0.8), fill=(255, 255, 255))
    d.rectangle((0, h - 30, w, h), fill=(9, 9, 11))
    b = io.BytesIO()
    im.save(b, "PNG")
    b.seek(0)
    return b


def images_tables():
    prs = Presentation()
    prs.slide_width = Emu(12192000)
    prs.slide_height = Emu(6858000)
    s = prs.slides.add_slide(prs.slide_layouts[5])
    s.shapes.title.text = "Bild und Tabelle"
    s.shapes.add_picture(png_bytes(640, 400, (234, 88, 12)), Pt(40), Pt(130), Pt(400), Pt(250))
    rows, cols = 4, 3
    tbl = s.shapes.add_table(rows, cols, Pt(480), Pt(130), Pt(440), Pt(200)).table
    data = [["Monat", "Umsatz", "Kosten"], ["Januar", "34.500", "21.000"], ["Februar", "36.200", "22.400"], ["März", "41.000", "23.900"]]
    for r in range(rows):
        for c in range(cols):
            tbl.cell(r, c).text = data[r][c]
    # Slide 2: chart
    s = prs.slides.add_slide(prs.slide_layouts[5])
    s.shapes.title.text = "Diagramm"
    cd = CategoryChartData()
    cd.categories = ["Q1", "Q2", "Q3", "Q4"]
    cd.add_series("Umsatz", (12, 19, 15, 24))
    cd.add_series("Kosten", (8, 11, 10, 13))
    s.shapes.add_chart(XL_CHART_TYPE.COLUMN_CLUSTERED, Pt(60), Pt(130), Pt(560), Pt(340), cd)
    cd2 = CategoryChartData()
    cd2.categories = ["A", "B", "C"]
    cd2.add_series("Anteil", (50, 30, 20))
    s.shapes.add_chart(XL_CHART_TYPE.PIE, Pt(640), Pt(160), Pt(280), Pt(280), cd2)
    # Slide 3: full-bleed image background-like
    s = prs.slides.add_slide(prs.slide_layouts[6])
    s.shapes.add_picture(png_bytes(960, 540, (37, 99, 235)), 0, 0, prs.slide_width, prs.slide_height)
    tb = s.shapes.add_textbox(Pt(60), Pt(60), Pt(500), Pt(80))
    tb.text_frame.text = "Text auf Bild"
    tb.text_frame.paragraphs[0].runs[0].font.size = Pt(40)
    tb.text_frame.paragraphs[0].runs[0].font.color.rgb = RGBColor(255, 255, 255)
    prs.save(f"{out}/images_tables.pptx")


basic()
images_tables()
print("ok")
