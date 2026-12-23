"""Real docx/odt fixtures for the import tests.

python-docx writes one file like Word does; LibreOffice converts an HTML and a
flat ODT file (footnotes, comments) to docx and odt. Run: bash scripts/make-fixtures.sh
"""
import struct, sys, zlib
from pathlib import Path

from docx import Document
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_BREAK, WD_COLOR_INDEX
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Pt, RGBColor, Cm

OUT = Path(sys.argv[1])


def png(w, h, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


img = OUT / "blue.png"
img.write_bytes(png(120, 60, (37, 99, 235)))


def add_link(paragraph, url, text):
    part = paragraph.part
    r_id = part.relate_to(url, "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink", is_external=True)
    h = OxmlElement("w:hyperlink")
    h.set(qn("r:id"), r_id)
    r = OxmlElement("w:r")
    rpr = OxmlElement("w:rPr")
    u = OxmlElement("w:u"); u.set(qn("w:val"), "single"); rpr.append(u)
    r.append(rpr)
    t = OxmlElement("w:t"); t.text = text; r.append(t)
    h.append(r)
    paragraph._p.append(h)


d = Document()
d.add_heading("Projektbericht 2027", level=0)  # Title style
d.add_heading("1. Einleitung", level=1)
p = d.add_paragraph("Dieser Bericht enthält ")
p.add_run("fetten").bold = True
p.add_run(", ")
p.add_run("kursiven").italic = True
p.add_run(" und ")
p.add_run("unterstrichenen").underline = True
p.add_run(" Text. ")
red = p.add_run("Rot markiert")
red.font.color.rgb = RGBColor(0xDC, 0x26, 0x26)
p.add_run(" und ")
hl = p.add_run("gelb hinterlegt")
hl.font.highlight_color = WD_COLOR_INDEX.YELLOW
p.add_run(". Mehr unter ")
add_link(p, "https://example.org/bericht", "example.org")
p.add_run(".")
c = d.add_paragraph("Dieser Absatz ist zentriert.")
c.alignment = WD_ALIGN_PARAGRAPH.CENTER
big = d.add_paragraph().add_run("Großer Text in 16 pt")
big.font.size = Pt(16)
d.add_heading("2. Aufgaben", level=2)
for t in ["Konzept schreiben", "Design abstimmen", "Termine planen"]:
    d.add_paragraph(t, style="List Bullet")
d.add_heading("3. Ablauf", level=3)
for t in ["Start", "Umsetzung", "Abnahme"]:
    d.add_paragraph(t, style="List Number")
table = d.add_table(rows=3, cols=3)
table.style = "Table Grid"
for i, row in enumerate([["Posten", "Tage", "Preis"], ["Design", "8", "7.200 €"], ["Entwicklung", "14", "12.600 €"]]):
    for j, v in enumerate(row):
        table.cell(i, j).text = v
d.add_paragraph("Ein Bild:")
d.add_picture(str(img), width=Cm(4))
q = d.add_paragraph("Ein Zitat aus dem Vertrag.", style="Quote")
cp = d.add_paragraph("Dieser Satz hat einen Kommentar.")
d.add_comment(cp.runs, text="Bitte prüfen.", author="Anna Berg", initials="AB")
br = d.add_paragraph().add_run()
br.add_break(WD_BREAK.PAGE)
d.add_heading("4. Anhang", level=1)
d.add_paragraph("Text auf der zweiten Seite.")
d.save(OUT / "pydocx_full.docx")
print("ok pydocx_full.docx")
