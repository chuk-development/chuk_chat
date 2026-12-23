"""PowerPoint-like pptx corpus (python-pptx + raw XML). Usage: python gen_pptx.py <outdir> <image.png> <video.mp4|->

pptx_rich.pptx: one feature per slide (slide titles name the feature):
 1 title layout           2 bullets (3 levels, numbering)   3 autofit text boxes
 4 shapes (many presets)   5 picture with crop               6 table with merges
 7 chart bar               8 chart line/pie/doughnut         9 chart scatter/area/radar
10 notes + transition      11 animations                     12 hidden slide
13 group                   14 two content / comparison       15 section header
16 video placeholder       17 hyperlink + background colour  18 umlauts/emoji
Sections (p14:sectionLst): "Start" (1-6), "Diagramme" (7-9), "Rest" (10-18).
"""
import copy
import sys
from pathlib import Path

from lxml import etree
from pptx import Presentation
from pptx.chart.data import BubbleChartData, CategoryChartData, XyChartData
from pptx.dml.color import RGBColor
from pptx.enum.chart import XL_CHART_TYPE
from pptx.enum.shapes import MSO_SHAPE
from pptx.enum.text import MSO_AUTO_SIZE, PP_ALIGN
from pptx.oxml.ns import qn
from pptx.util import Emu, Pt

OUT = Path(sys.argv[1])
IMG = sys.argv[2]
VIDEO = sys.argv[3] if len(sys.argv) > 3 else '-'
OUT.mkdir(parents=True, exist_ok=True)

prs = Presentation()
prs.slide_width = Emu(12192000)
prs.slide_height = Emu(6858000)
L = {l.name: l for l in prs.slide_layouts}
P = lambda x: Emu(int(x * 12700))  # points -> EMU


def title_only(title):
    s = prs.slides.add_slide(L['Title Only'])
    s.shapes.title.text = title
    return s


# 1 title
s = prs.slides.add_slide(L['Title Slide'])
s.shapes.title.text = 'Quartalsbericht 2027'
s.placeholders[1].text = 'Folien-Testkorpus'

# 2 bullets
s = prs.slides.add_slide(L['Title and Content'])
s.shapes.title.text = 'Aufzählung'
tf = s.placeholders[1].text_frame
tf.text = 'Ebene eins'
for text, lvl in [('Ebene zwei', 1), ('Ebene drei', 2), ('Wieder eins', 0)]:
    p = tf.add_paragraph()
    p.text = text
    p.level = lvl
r = tf.paragraphs[0].runs[0]
r.font.bold = True
r.font.color.rgb = RGBColor(0xDC, 0x26, 0x26)
p = tf.add_paragraph()
p.text = 'Nummer eins'
pPr = p._p.get_or_add_pPr()
pPr.insert(0, etree.SubElement(pPr, qn('a:buAutoNum'), type='arabicPeriod'))
p = tf.add_paragraph()
p.text = 'Nummer zwei'
pPr = p._p.get_or_add_pPr()
pPr.insert(0, etree.SubElement(pPr, qn('a:buAutoNum'), type='arabicPeriod'))

# 3 autofit
s = title_only('Autofit')
tb = s.shapes.add_textbox(P(40), P(120), P(300), P(60))
tb.text_frame.text = 'Wächst mit dem Text ' * 6
tb.text_frame.word_wrap = True
tb.text_frame.auto_size = MSO_AUTO_SIZE.SHAPE_TO_FIT_TEXT
tb2 = s.shapes.add_textbox(P(400), P(120), P(300), P(80))
tb2.text_frame.text = 'Schrumpft auf die Box ' * 10
tb2.text_frame.word_wrap = True
bodyPr = tb2.text_frame._txBody.find(qn('a:bodyPr'))
for c in list(bodyPr):
    bodyPr.remove(c)
etree.SubElement(bodyPr, qn('a:normAutofit'), fontScale='62500', lnSpcReduction='20000')
tb3 = s.shapes.add_textbox(P(40), P(300), P(600), P(40))
tb3.text_frame.text = 'Feste Größe, linksbündig, 24 pt'
tb3.text_frame.paragraphs[0].runs[0].font.size = Pt(24)
tb3.text_frame.paragraphs[0].alignment = PP_ALIGN.CENTER

# 4 shapes
s = title_only('Formen')
kinds = [MSO_SHAPE.RECTANGLE, MSO_SHAPE.ROUNDED_RECTANGLE, MSO_SHAPE.OVAL, MSO_SHAPE.ISOSCELES_TRIANGLE, MSO_SHAPE.RIGHT_ARROW,
         MSO_SHAPE.STAR_5_POINT, MSO_SHAPE.RECTANGULAR_CALLOUT, MSO_SHAPE.DIAMOND, MSO_SHAPE.HEXAGON, MSO_SHAPE.CHEVRON,
         MSO_SHAPE.HEART, MSO_SHAPE.CLOUD, MSO_SHAPE.CAN, MSO_SHAPE.PENTAGON, MSO_SHAPE.DONUT, MSO_SHAPE.LIGHTNING_BOLT]
for i, k in enumerate(kinds):
    sh = s.shapes.add_shape(k, P(30 + (i % 8) * 115), P(120 + (i // 8) * 150), P(100), P(100))
    sh.fill.solid()
    sh.fill.fore_color.rgb = RGBColor(0x25, 0x63, 0xEB) if i % 2 else RGBColor(0xEA, 0x58, 0x0C)
    sh.line.color.rgb = RGBColor(0, 0, 0)
    sh.line.width = Pt(2)
    if i == 1:
        sh.rotation = 15
    sh.text_frame.text = f'F{i + 1}'
ln = s.shapes.add_connector(1, P(30), P(440), P(900), P(440))
ln.line.color.rgb = RGBColor(0x09, 0x09, 0x0B)
ln.line.width = Pt(3)

# 5 picture with crop
s = title_only('Bild mit Zuschnitt')
pic = s.shapes.add_picture(IMG, P(60), P(130), P(360), P(210))
pic.crop_left = 0.1
pic.crop_right = 0.2
pic2 = s.shapes.add_picture(IMG, P(500), P(130), P(360), P(210))

# 6 table with merges
s = title_only('Tabelle')
gt = s.shapes.add_table(4, 4, P(60), P(130), P(800), P(200)).table
data = [['Region', 'Q1', 'Q2', 'Summe'], ['Nord', '120', '130', '250'], ['', '121', '131', '252'], ['Süd und West', '', '', '999']]
for r, row in enumerate(data):
    for c, v in enumerate(row):
        gt.cell(r, c).text = v
gt.cell(1, 0).merge(gt.cell(2, 0))
gt.cell(3, 0).merge(gt.cell(3, 2))
gt.cell(0, 0).fill.solid()
gt.cell(0, 0).fill.fore_color.rgb = RGBColor(0x1F, 0x38, 0x64)
gt.cell(3, 3).fill.solid()
gt.cell(3, 3).fill.fore_color.rgb = RGBColor(0xFF, 0xF2, 0xCC)


def cat_data():
    d = CategoryChartData()
    d.categories = ['Q1', 'Q2', 'Q3', 'Q4']
    d.add_series('Umsatz', (120, 150, 170, 210))
    d.add_series('Kosten', (80, 90, 95, 110))
    return d


# 7 bar charts
s = title_only('Diagramm Säulen')
s.shapes.add_chart(XL_CHART_TYPE.COLUMN_CLUSTERED, P(20), P(110), P(300), P(250), cat_data())
s.shapes.add_chart(XL_CHART_TYPE.BAR_CLUSTERED, P(330), P(110), P(300), P(250), cat_data())
s.shapes.add_chart(XL_CHART_TYPE.COLUMN_STACKED, P(640), P(110), P(300), P(250), cat_data())
# 8 line / pie / doughnut
s = title_only('Diagramm Linie Kreis Ring')
s.shapes.add_chart(XL_CHART_TYPE.LINE_MARKERS, P(20), P(110), P(300), P(250), cat_data())
pd = CategoryChartData()
pd.categories = ['A', 'B', 'C']
pd.add_series('Anteil', (50, 30, 20))
s.shapes.add_chart(XL_CHART_TYPE.PIE, P(330), P(110), P(300), P(250), pd)
s.shapes.add_chart(XL_CHART_TYPE.DOUGHNUT, P(640), P(110), P(300), P(250), pd)
# 9 scatter / area / radar / bubble
s = title_only('Diagramm Punkte Fläche Netz')
xy = XyChartData()
se = xy.add_series('Messung')
for x, y in [(1, 2.5), (2, 3.1), (3, 4.8), (4, 4.2)]:
    se.add_data_point(x, y)
s.shapes.add_chart(XL_CHART_TYPE.XY_SCATTER, P(20), P(110), P(220), P(220), xy)
s.shapes.add_chart(XL_CHART_TYPE.AREA, P(250), P(110), P(220), P(220), cat_data())
s.shapes.add_chart(XL_CHART_TYPE.RADAR, P(480), P(110), P(220), P(220), cat_data())
bd = BubbleChartData()
bs = bd.add_series('Blasen')
for x, y, z in [(1, 2, 5), (2, 3, 8), (3, 1, 3)]:
    bs.add_data_point(x, y, z)
s.shapes.add_chart(XL_CHART_TYPE.BUBBLE, P(710), P(110), P(220), P(220), bd)

# 10 notes + transition
s = title_only('Notizen und Übergang')
s.shapes.add_textbox(P(60), P(150), P(600), P(50)).text_frame.text = 'Diese Folie hat Sprechernotizen.'
s.notes_slide.notes_text_frame.text = 'Begrüßung, dann Zahlen erklären. Äöü.'
TRANS = '<p:transition xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" spd="slow" advClick="1" advTm="3000"><p:push dir="u"/></p:transition>'


def add_after_csld(slide, xml):
    el = etree.fromstring(xml)
    sld = slide._element
    clr = sld.find(qn('p:clrMapOvr'))
    (clr if clr is not None else sld.find(qn('p:cSld'))).addnext(el)
    return el


add_after_csld(s, TRANS)

# 11 animations: fade-in (click) + fly-in from left (after previous)
s = title_only('Animationen')
a1 = s.shapes.add_shape(MSO_SHAPE.RECTANGLE, P(60), P(150), P(200), P(100))
a1.text_frame.text = 'Einblenden'
a2 = s.shapes.add_shape(MSO_SHAPE.OVAL, P(400), P(150), P(200), P(100))
a2.text_frame.text = 'Hereinfliegen'
id1, id2 = a1.shape_id, a2.shape_id
TIMING = f'''<p:timing xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst>
<p:seq concurrent="1" nextAc="seek"><p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst>
<p:par><p:cTn id="3" fill="hold"><p:stCondLst><p:cond delay="indefinite"/></p:stCondLst><p:childTnLst>
 <p:par><p:cTn id="4" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>
  <p:par><p:cTn id="5" presetID="10" presetClass="entr" presetSubtype="0" fill="hold" nodeType="clickEffect"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>
   <p:set><p:cBhvr><p:cTn id="6" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn><p:tgtEl><p:spTgt spid="{id1}"/></p:tgtEl><p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="visible"/></p:to></p:set>
   <p:animEffect transition="in" filter="fade"><p:cBhvr><p:cTn id="7" dur="500"/><p:tgtEl><p:spTgt spid="{id1}"/></p:tgtEl></p:cBhvr></p:animEffect>
  </p:childTnLst></p:cTn></p:par>
 </p:childTnLst></p:cTn></p:par>
 <p:par><p:cTn id="8" fill="hold"><p:stCondLst><p:cond delay="500"/></p:stCondLst><p:childTnLst>
  <p:par><p:cTn id="9" presetID="2" presetClass="entr" presetSubtype="8" fill="hold" nodeType="afterEffect"><p:stCondLst><p:cond delay="250"/></p:stCondLst><p:childTnLst>
   <p:set><p:cBhvr><p:cTn id="10" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn><p:tgtEl><p:spTgt spid="{id2}"/></p:tgtEl><p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="visible"/></p:to></p:set>
   <p:anim calcmode="lin" valueType="num"><p:cBhvr additive="base"><p:cTn id="11" dur="750" fill="hold"/><p:tgtEl><p:spTgt spid="{id2}"/></p:tgtEl><p:attrNameLst><p:attrName>ppt_x</p:attrName></p:attrNameLst></p:cBhvr><p:tavLst><p:tav tm="0"><p:val><p:strVal val="0-#ppt_w/2"/></p:val></p:tav><p:tav tm="100000"><p:val><p:strVal val="#ppt_x"/></p:val></p:tav></p:tavLst></p:anim>
  </p:childTnLst></p:cTn></p:par>
 </p:childTnLst></p:cTn></p:par>
</p:childTnLst></p:cTn></p:par>
</p:childTnLst></p:cTn><p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq>
</p:childTnLst></p:cTn></p:par></p:tnLst></p:timing>'''
add_after_csld(s, '<p:transition xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" spd="med"><p:fade/></p:transition>')
s._element.append(etree.fromstring(TIMING))

# 12 hidden slide
s = title_only('Versteckte Folie')
s._element.set('show', '0')

# 13 group
s = title_only('Gruppe')
g = s.shapes.add_group_shape()
g1 = g.shapes.add_shape(MSO_SHAPE.RECTANGLE, P(100), P(150), P(150), P(80))
g1.text_frame.text = 'Gruppe A'
g2 = g.shapes.add_shape(MSO_SHAPE.OVAL, P(300), P(150), P(150), P(80))
g2.text_frame.text = 'Gruppe B'

# 14 two content / comparison
s = prs.slides.add_slide(L['Comparison'])
s.shapes.title.text = 'Vergleich'
ph = [p for p in s.placeholders if p.placeholder_format.idx != 0]
for i, p in enumerate(ph):
    p.text = ['Links Kopf', 'Links Inhalt', 'Rechts Kopf', 'Rechts Inhalt'][i] if i < 4 else 'x'

# 15 section header
s = prs.slides.add_slide(L['Section Header'])
s.shapes.title.text = 'Abschnittsüberschrift'
s.placeholders[1].text = 'Untertitel des Abschnitts'

# 16 video
s = title_only('Video')
if VIDEO != '-':
    s.shapes.add_movie(VIDEO, P(100), P(130), P(480), P(270), poster_frame_image=IMG, mime_type='video/mp4')
else:
    s.shapes.add_textbox(P(100), P(130), P(400), P(40)).text_frame.text = 'kein Video verfügbar'

# 17 hyperlink + background colour
s = title_only('Link und Hintergrund')
tb = s.shapes.add_textbox(P(60), P(150), P(500), P(40))
r = tb.text_frame.paragraphs[0].add_run()
r.text = 'Zur Beispielseite'
r.hyperlink.address = 'https://example.org/folie'
s.background.fill.solid()
s.background.fill.fore_color.rgb = RGBColor(0xFA, 0xF7, 0xF2)

# 18 characters
s = title_only('Zeichen äöü ß')
s.shapes.add_textbox(P(60), P(150), P(800), P(40)).text_frame.text = 'Umlaute ÄÖÜ äöü ß € – „Zitat“ Emoji 😀 🚀'
s.shapes.add_textbox(P(60), P(220), P(800), P(40)).text_frame.text = 'مرحبا بالعالم שלום 中文'

# sections
pres = prs.part._element
ids = [sid.get('id') for sid in pres.find(qn('p:sldIdLst'))]
groups = [('Start', ids[0:6]), ('Diagramme', ids[6:9]), ('Rest', ids[9:])]
P14 = 'http://schemas.microsoft.com/office/powerpoint/2010/main'
sec = ''.join(f'<p14:section name="{n}" id="{{0000000{i}-0000-0000-0000-000000000000}}"><p14:sldIdLst>' + ''.join(f'<p14:sldId id="{x}"/>' for x in g) + '</p14:sldIdLst></p14:section>'
              for i, (n, g) in enumerate(groups))
ext = etree.fromstring(f'<p:extLst xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:p14="{P14}"><p:ext uri="{{521415D9-36F7-43E2-AB2F-B90AF26B5E84}}"><p14:sectionLst>{sec}</p14:sectionLst></p:ext></p:extLst>')
old = pres.find(qn('p:extLst'))
if old is not None:
    pres.remove(old)
pres.append(ext)

prs.save(OUT / 'pptx_rich.pptx')

# 4:3 deck with a few slides (size handling)
p43 = Presentation()
for t in ['Format 4:3', 'Zweite Folie']:
    sl = p43.slides.add_slide(p43.slide_layouts[1])
    sl.shapes.title.text = t
    sl.placeholders[1].text = 'Inhalt der Folie'
p43.save(OUT / 'pptx_4x3.pptx')
print('pptx corpus: 2 files')
