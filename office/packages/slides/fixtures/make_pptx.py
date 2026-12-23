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


def round2():
    """Hidden slide, merged and coloured cells, cropped picture, art on the layout (master), sections, timed animations."""
    from lxml import etree
    from pptx.oxml.ns import qn

    prs = Presentation()
    prs.slide_width = Emu(12192000)
    prs.slide_height = Emu(6858000)
    layout = prs.slide_layouts[5]  # "Title Only"
    # 1: table with merges and fills
    s = prs.slides.add_slide(layout)
    # Master graphics on the layout (made on the slide, then moved into the layout): an orange bar and a dark circle.
    bar = s.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, prs.slide_width, Pt(10))
    bar.fill.solid()
    bar.fill.fore_color.rgb = RGBColor(0xEA, 0x58, 0x0C)
    bar.line.fill.background()
    logo = s.shapes.add_shape(MSO_SHAPE.OVAL, Pt(900), Pt(490), Pt(36), Pt(36))
    logo.fill.solid()
    logo.fill.fore_color.rgb = RGBColor(0x18, 0x18, 0x1B)
    for sh in (bar, logo):
        layout.shapes._spTree.append(sh._element)
    s.shapes.title.text = "Tabelle"
    tbl = s.shapes.add_table(3, 3, Pt(60), Pt(130), Pt(600), Pt(180)).table
    for r in range(3):
        for c in range(3):
            tbl.cell(r, c).text = f"Z{r}{c}"
    tbl.cell(1, 0).merge(tbl.cell(2, 1))
    tbl.cell(1, 0).text = "Verbunden"
    tbl.cell(0, 2).fill.solid()
    tbl.cell(0, 2).fill.fore_color.rgb = RGBColor(0x16, 0xA3, 0x4A)
    # 2: cropped picture, hidden
    s = prs.slides.add_slide(layout)
    s.shapes.title.text = "Bild zugeschnitten"
    pic = s.shapes.add_picture(png_bytes(800, 400, (37, 99, 235)), Pt(60), Pt(130), Pt(400), Pt(200))
    pic.crop_left = 0.25
    pic.crop_right = 0.1
    s._element.set("show", "0")
    # 3: two shapes with timed animations (fly in from left on click, fade after previous 0.3 s delay)
    s = prs.slides.add_slide(layout)
    s.shapes.title.text = "Animationen"
    a = s.shapes.add_shape(MSO_SHAPE.RECTANGLE, Pt(60), Pt(200), Pt(200), Pt(100))
    b = s.shapes.add_shape(MSO_SHAPE.OVAL, Pt(400), Pt(200), Pt(200), Pt(100))
    ida = a.shape_id
    idb = b.shape_id
    timing = f"""<p:timing xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst><p:seq concurrent="1" nextAc="seek"><p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst>
<p:par><p:cTn id="3" fill="hold"><p:stCondLst><p:cond delay="indefinite"/></p:stCondLst><p:childTnLst>
<p:par><p:cTn id="4" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>
<p:par><p:cTn id="5" presetID="2" presetClass="entr" presetSubtype="8" fill="hold" nodeType="clickEffect"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst><p:set><p:cBhvr><p:cTn id="6" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn><p:tgtEl><p:spTgt spid="{ida}"/></p:tgtEl><p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="visible"/></p:to></p:set><p:anim calcmode="lin" valueType="num"><p:cBhvr additive="base"><p:cTn id="7" dur="750" fill="hold"/><p:tgtEl><p:spTgt spid="{ida}"/></p:tgtEl><p:attrNameLst><p:attrName>ppt_x</p:attrName></p:attrNameLst></p:cBhvr><p:tavLst><p:tav tm="0"><p:val><p:strVal val="0-#ppt_w/2"/></p:val></p:tav><p:tav tm="100000"><p:val><p:strVal val="#ppt_x"/></p:val></p:tav></p:tavLst></p:anim></p:childTnLst></p:cTn></p:par>
</p:childTnLst></p:cTn></p:par>
<p:par><p:cTn id="8" fill="hold"><p:stCondLst><p:cond delay="750"/></p:stCondLst><p:childTnLst>
<p:par><p:cTn id="9" presetID="10" presetClass="entr" presetSubtype="0" fill="hold" nodeType="afterEffect"><p:stCondLst><p:cond delay="300"/></p:stCondLst><p:childTnLst><p:set><p:cBhvr><p:cTn id="10" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn><p:tgtEl><p:spTgt spid="{idb}"/></p:tgtEl><p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="visible"/></p:to></p:set><p:animEffect transition="in" filter="fade"><p:cBhvr><p:cTn id="11" dur="500"/><p:tgtEl><p:spTgt spid="{idb}"/></p:tgtEl></p:cBhvr></p:animEffect></p:childTnLst></p:cTn></p:par>
</p:childTnLst></p:cTn></p:par>
</p:childTnLst></p:cTn></p:par>
</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing>"""
    s._element.append(etree.fromstring(timing))
    tr = etree.fromstring('<p:transition xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" spd="slow" advClick="0" advTm="4000"><p:wipe dir="r"/></p:transition>')
    s._element.insert(s._element.index(s._element.find(qn("p:timing"))), tr)
    # Sections: "Einleitung" (slides 1-2), "Hauptteil" (slide 3)
    ids = [e.get("id") for e in prs.slides._sldIdLst]
    ext = f"""<p:extLst xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:ext uri="{{521415D9-36F7-43E2-AB2F-B90AF26B5E84}}"><p14:sectionLst xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main"><p14:section name="Einleitung" id="{{11111111-0000-4000-8000-000000000001}}"><p14:sldIdLst><p14:sldId id="{ids[0]}"/><p14:sldId id="{ids[1]}"/></p14:sldIdLst></p14:section><p14:section name="Hauptteil" id="{{11111111-0000-4000-8000-000000000002}}"><p14:sldIdLst><p14:sldId id="{ids[2]}"/></p14:sldIdLst></p14:section></p14:sectionLst></p:ext></p:extLst>"""
    prs.part._element.append(etree.fromstring(ext))
    prs.save(f"{out}/round2.pptx")


basic()
images_tables()
round2()
print("ok")
