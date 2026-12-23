"""Word-like docx corpus, written as raw OOXML (full control over every part).

One file per feature (docx_<feature>.docx) plus a kitchen-sink file that holds
all features in one document. Usage: python gen_docx.py <outdir>
"""
import io
import sys
import zipfile
from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

NS = (
    'xmlns:wpc="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas" '
    'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" '
    'xmlns:o="urn:schemas-microsoft-com:office:office" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" '
    'xmlns:v="urn:schemas-microsoft-com:vml" '
    'xmlns:wp14="http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
    'xmlns:w10="urn:schemas-microsoft-com:office:word" '
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" '
    'xmlns:w15="http://schemas.microsoft.com/office/word/2012/wordml" '
    'xmlns:wpg="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup" '
    'xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
    'mc:Ignorable="w14 w15 wp14"'
)


def png(w=240, h=140, color=(37, 99, 235)):
    im = Image.new('RGB', (w, h), (250, 247, 242))
    d = ImageDraw.Draw(im)
    d.rectangle([10, 10, w // 2, h - 10], fill=color)
    d.ellipse([w // 2 + 10, 20, w - 10, h - 20], fill=(234, 88, 12))
    b = io.BytesIO()
    im.save(b, 'PNG')
    return b.getvalue()


def esc(s):
    return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;').replace('"', '&quot;')


def run(text, rpr=''):
    sp = ' xml:space="preserve"' if text[:1] == ' ' or text[-1:] == ' ' else ''
    return f'<w:r>{f"<w:rPr>{rpr}</w:rPr>" if rpr else ""}<w:t{sp}>{esc(text)}</w:t></w:r>'


def para(content, style=None, ppr=''):
    s = f'<w:pStyle w:val="{style}"/>' if style else ''
    pp = f'<w:pPr>{s}{ppr}</w:pPr>' if (s or ppr) else ''
    if not content.startswith('<'):
        content = run(content)
    return f'<w:p>{pp}{content}</w:p>'


def li(text, num, lvl=0, style='ListParagraph'):
    return para(run(text), style, f'<w:numPr><w:ilvl w:val="{lvl}"/><w:numId w:val="{num}"/></w:numPr>')


# ---------------------------------------------------------------- parts

STYLES = f'''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles {NS}>
<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Calibri" w:cs="Arial"/><w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="de-DE"/></w:rPr></w:rPrDefault>
<w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>
<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>
<w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:rPr><w:sz w:val="56"/><w:color w:val="1F3864"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:basedOn w:val="Normal"/><w:qFormat/><w:rPr><w:i/><w:color w:val="5A5A5A"/></w:rPr></w:style>
''' + ''.join(
    f'<w:style w:type="paragraph" w:styleId="Heading{i}"><w:name w:val="heading {i}"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
    f'<w:pPr><w:keepNext/><w:spacing w:before="240" w:after="60"/><w:outlineLvl w:val="{i - 1}"/></w:pPr><w:rPr><w:b/><w:sz w:val="{36 - i * 4}"/><w:color w:val="2F5496"/></w:rPr></w:style>\n'
    for i in range(1, 7)
) + '''<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/><w:rPr><w:i/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:pPr><w:ind w:left="720"/></w:pPr></w:style>
<w:style w:type="paragraph" w:styleId="Caption"><w:name w:val="caption"/><w:basedOn w:val="Normal"/><w:rPr><w:i/><w:sz w:val="18"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="TOC1"><w:name w:val="toc 1"/><w:basedOn w:val="Normal"/></w:style>
<w:style w:type="paragraph" w:styleId="TOC2"><w:name w:val="toc 2"/><w:basedOn w:val="Normal"/><w:pPr><w:ind w:left="220"/></w:pPr></w:style>
<w:style w:type="paragraph" w:styleId="TOCHeading"><w:name w:val="TOC Heading"/><w:basedOn w:val="Heading1"/></w:style>
<w:style w:type="paragraph" w:styleId="FootnoteText"><w:name w:val="footnote text"/><w:basedOn w:val="Normal"/><w:rPr><w:sz w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="EndnoteText"><w:name w:val="endnote text"/><w:basedOn w:val="Normal"/><w:rPr><w:sz w:val="20"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="CommentText"><w:name w:val="annotation text"/><w:basedOn w:val="Normal"/></w:style>
<w:style w:type="paragraph" w:styleId="Header"><w:name w:val="header"/><w:basedOn w:val="Normal"/></w:style>
<w:style w:type="paragraph" w:styleId="Footer"><w:name w:val="footer"/><w:basedOn w:val="Normal"/></w:style>
<w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>
<w:style w:type="character" w:styleId="FootnoteReference"><w:name w:val="footnote reference"/><w:rPr><w:vertAlign w:val="superscript"/></w:rPr></w:style>
<w:style w:type="character" w:styleId="EndnoteReference"><w:name w:val="endnote reference"/><w:rPr><w:vertAlign w:val="superscript"/></w:rPr></w:style>
<w:style w:type="character" w:styleId="Strong"><w:name w:val="Strong"/><w:qFormat/><w:rPr><w:b/></w:rPr></w:style>
<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:color="auto"/><w:left w:val="single" w:sz="4" w:color="auto"/><w:bottom w:val="single" w:sz="4" w:color="auto"/><w:right w:val="single" w:sz="4" w:color="auto"/><w:insideH w:val="single" w:sz="4" w:color="auto"/><w:insideV w:val="single" w:sz="4" w:color="auto"/></w:tblBorders></w:tblPr></w:style>
</w:styles>'''


def lvl(i, fmt, text, ind):
    return (f'<w:lvl w:ilvl="{i}"><w:start w:val="1"/><w:numFmt w:val="{fmt}"/><w:lvlText w:val="{text}"/><w:lvlJc w:val="left"/>'
            f'<w:pPr><w:ind w:left="{ind}" w:hanging="360"/></w:pPr>'
            + '</w:lvl>')


NUMBERING = f'''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:numbering {NS}>
<w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>{lvl(0, 'bullet', '•', 720)}{lvl(1, 'bullet', 'o', 1440)}{lvl(2, 'bullet', '▪', 2160)}</w:abstractNum>
<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="hybridMultilevel"/>{lvl(0, 'decimal', '%1.', 720)}{lvl(1, 'lowerLetter', '%2)', 1440)}{lvl(2, 'lowerRoman', '%3.', 2160)}</w:abstractNum>
<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
<w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>
<w:num w:numId="3"><w:abstractNumId w:val="1"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>
<w:num w:numId="4"><w:abstractNumId w:val="1"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="5"/></w:lvlOverride></w:num>
</w:numbering>'''

SETTINGS = f'''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings {NS}><w:defaultTabStop w:val="708"/><w:characterSpacingControl w:val="doNotCompress"/><w:compat><w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>'''


def sect(w=11906, h=16838, orient=None, margins=(1417, 1417, 1134, 1417), cols=None, header=False, title_pg=False, type_=None):
    o = f' w:orient="{orient}"' if orient else ''
    hf = ''
    if header:
        hf = ('<w:headerReference w:type="default" r:id="rIdHeader1"/><w:footerReference w:type="default" r:id="rIdFooter1"/>'
              + ('<w:headerReference w:type="first" r:id="rIdHeader2"/><w:footerReference w:type="first" r:id="rIdFooter2"/>' if title_pg else ''))
    c = f'<w:cols w:num="{cols}" w:space="708"/>' if cols else '<w:cols w:space="708"/>'
    t = f'<w:type w:val="{type_}"/>' if type_ else ''
    top, right, bottom, left = margins
    return (f'<w:sectPr>{hf}{t}<w:pgSz w:w="{w}" w:h="{h}"{o}/><w:pgMar w:top="{top}" w:right="{right}" w:bottom="{bottom}" w:left="{left}" '
            f'w:header="708" w:footer="708" w:gutter="0"/>{c}{"<w:titlePg/>" if title_pg else ""}</w:sectPr>')


def fld_complex(instr, cached):
    return (f'<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> {instr} </w:instrText></w:r>'
            f'<w:r><w:fldChar w:fldCharType="separate"/></w:r>{run(cached)}<w:r><w:fldChar w:fldCharType="end"/></w:r>')


def header_xml(text):
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:hdr {NS}>{para(run(text), "Header", "<w:jc w:val=\"center\"/>")}</w:hdr>'


def footer_xml(prefix='Seite '):
    body = run(prefix) + fld_complex('PAGE', '1') + run(' von ') + f'<w:fldSimple w:instr=" NUMPAGES "><w:r><w:t>3</w:t></w:r></w:fldSimple>'
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:ftr {NS}>{para(body, "Footer", "<w:jc w:val=\"right\"/>")}</w:ftr>'


def notes_xml(kind, notes):
    tag = 'footnote' if kind == 'footnotes' else 'endnote'
    style = 'FootnoteText' if tag == 'footnote' else 'EndnoteText'
    ref = 'FootnoteReference' if tag == 'footnote' else 'EndnoteReference'
    refEl = 'footnoteRef' if tag == 'footnote' else 'endnoteRef'
    body = (f'<w:{tag} w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:{tag}>'
            f'<w:{tag} w:type="continuationSeparator" w:id="0"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:{tag}>')
    for i, t in notes:
        body += (f'<w:{tag} w:id="{i}"><w:p><w:pPr><w:pStyle w:val="{style}"/></w:pPr><w:r><w:rPr><w:rStyle w:val="{ref}"/></w:rPr><w:{refEl}/></w:r>'
                 f'{run(" " + t)}</w:p></w:{tag}>')
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:{kind} {NS}>{body}</w:{kind}>'


COMMENTS = [
    # id, author, initials, text, paraId, parent paraId, done
    (1, 'Anna Berg', 'AB', 'Bitte Zahl prüfen.', '10000001', None, False),
    (2, 'Jonas Keller', 'JK', 'Geprüft, stimmt.', '10000002', '10000001', False),
    (3, 'Anna Berg', 'AB', 'Erledigter Hinweis.', '10000003', None, True),
]


def comments_xml():
    body = ''
    for cid, a, ini, t, pid, _parent, _done in COMMENTS:
        body += (f'<w:comment w:id="{cid}" w:author="{a}" w:date="2026-12-01T10:00:00Z" w:initials="{ini}">'
                 f'<w:p w14:paraId="{pid}" w14:textId="77777777"><w:pPr><w:pStyle w:val="CommentText"/></w:pPr>{run(t)}</w:p></w:comment>')
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:comments {NS}>{body}</w:comments>'


def comments_ext_xml():
    body = ''
    for _cid, _a, _i, _t, pid, parent, done in COMMENTS:
        p = f' w15:paraIdParent="{parent}"' if parent else ''
        body += f'<w15:commentEx w15:paraId="{pid}"{p} w15:done="{1 if done else 0}"/>'
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w15:commentsEx {NS}>{body}</w15:commentsEx>'


def drawing_inline(rid='rIdImg1', cx=2286000, cy=1333500, pid=1, name='Bild 1', descr='Blaues Rechteck und oranger Kreis'):
    return (f'<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="{cx}" cy="{cy}"/><wp:docPr id="{pid}" name="{name}" descr="{descr}"/>'
            f'<wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>'
            f'<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="{pid}" name="{name}" descr="{descr}"/><pic:cNvPicPr/></pic:nvPicPr>'
            f'<pic:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
            f'</a:graphicData></a:graphic></wp:inline></w:drawing></w:r>')


def drawing_anchor(rid='rIdImg2', cx=1714500, cy=1000125, pid=2):
    return (f'<w:r><w:drawing><wp:anchor distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="251659264" behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1">'
            f'<wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="margin"><wp:align>right</wp:align></wp:positionH><wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV>'
            f'<wp:extent cx="{cx}" cy="{cy}"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:wrapSquare wrapText="bothSides"/><wp:docPr id="{pid}" name="Schwebend" descr="Schwebendes Bild"/>'
            f'<wp:cNvGraphicFramePr/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="{pid}" name="Schwebend"/><pic:cNvPicPr/></pic:nvPicPr>'
            f'<pic:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
            f'</a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>')


def text_box(text='Text im Kasten'):
    inner = para(run(text))
    return (f'<w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing><wp:anchor distT="45720" distB="45720" distL="114300" distR="114300" simplePos="0" relativeHeight="251660288" behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1">'
            f'<wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="column"><wp:posOffset>0</wp:posOffset></wp:positionH><wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV>'
            f'<wp:extent cx="2360930" cy="600075"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:wrapTopAndBottom/><wp:docPr id="7" name="Textfeld 1"/><wp:cNvGraphicFramePr/>'
            f'<a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp><wps:cNvSpPr txBox="1"/><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="2360930" cy="600075"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="FFF2CC"/></a:solidFill><a:ln w="9525"><a:solidFill><a:srgbClr val="000000"/></a:solidFill></a:ln></wps:spPr>'
            f'<wps:txbx><w:txbxContent>{inner}</w:txbxContent></wps:txbx><wps:bodyPr rot="0" vert="horz" wrap="square" anchor="t"/></wps:wsp></a:graphicData></a:graphic></wp:anchor></w:drawing></mc:Choice>'
            f'<mc:Fallback><w:pict><v:shape id="Textfeld1" type="#_x0000_t202" style="width:185.9pt;height:47.25pt" fillcolor="#fff2cc"><v:textbox><w:txbxContent>{inner}</w:txbxContent></v:textbox></v:shape></w:pict></mc:Fallback></mc:AlternateContent></w:r>')


def cell(text, w=2254, span=None, vmerge=None, shade=None, borders=None, bold=False):
    tc = f'<w:tcW w:w="{w}" w:type="dxa"/>'
    if span:
        tc += f'<w:gridSpan w:val="{span}"/>'
    if vmerge is not None:
        tc += '<w:vMerge w:val="restart"/>' if vmerge == 'restart' else '<w:vMerge/>'
    if borders:
        tc += f'<w:tcBorders>{borders}</w:tcBorders>'
    if shade:
        tc += f'<w:shd w:val="clear" w:color="auto" w:fill="{shade}"/>'
    return f'<w:tc><w:tcPr>{tc}</w:tcPr>{para(run(text, "<w:b/>" if bold else ""))}</w:tc>'


def table_merges():
    red = '<w:top w:val="single" w:sz="12" w:color="DC2626"/><w:bottom w:val="single" w:sz="12" w:color="DC2626"/>'
    rows = [
        '<w:tr><w:trPr><w:tblHeader/></w:trPr>' + cell('Region', shade='D9E2F3', bold=True) + cell('Q1', shade='D9E2F3', bold=True) + cell('Q2', shade='D9E2F3', bold=True) + cell('Summe', shade='D9E2F3', bold=True) + '</w:tr>',
        '<w:tr>' + cell('Nord', vmerge='restart') + cell('120') + cell('130') + cell('250') + '</w:tr>',
        '<w:tr>' + cell('', vmerge='cont') + cell('121') + cell('131') + cell('252', borders=red) + '</w:tr>',
        '<w:tr>' + cell('Süd und West zusammen', span=3, w=6762) + cell('999', shade='FFF2CC') + '</w:tr>',
    ]
    grid = '<w:tblGrid>' + '<w:gridCol w:w="2254"/>' * 4 + '</w:tblGrid>'
    return (f'<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="9016" w:type="dxa"/><w:tblLook w:val="04A0" w:firstRow="1"/></w:tblPr>{grid}{"".join(rows)}</w:tbl>')


def omml():
    frac = ('<m:oMathPara><m:oMath><m:r><m:t>E</m:t></m:r><m:r><m:t>=</m:t></m:r><m:r><m:t>m</m:t></m:r>'
            '<m:sSup><m:e><m:r><m:t>c</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup></m:oMath></m:oMathPara>')
    frac2 = ('<m:oMath><m:f><m:num><m:r><m:t>a</m:t></m:r></m:num><m:den><m:r><m:t>b</m:t></m:r></m:den></m:f><m:r><m:t>+</m:t></m:r>'
             '<m:rad><m:radPr><m:degHide m:val="1"/></m:radPr><m:deg/><m:e><m:r><m:t>x</m:t></m:r></m:e></m:rad></m:oMath>')
    return para(frac) + para(run('Inline: ') + frac2 + run(' Ende.'))


# ---------------------------------------------------------------- features

F = {}
F['headings'] = (para('Jahresbericht 2027', 'Title') + para('Untertitel des Berichts', 'Subtitle') + para('Einleitung', 'Heading1')
                 + para('Ein normaler Absatz unter der ersten Überschrift.') + para('Hintergrund', 'Heading2') + para('Details', 'Heading3')
                 + para('Tiefer', 'Heading4') + para('Ein Zitat steht hier.', 'Quote'))
F['styles_fonts'] = (
    para('Zeichenformate', 'Heading1')
    + para(run('Fett', '<w:b/>') + run(' ') + run('Kursiv', '<w:i/>') + run(' ') + run('Unterstrichen', '<w:u w:val="single"/>') + run(' ')
           + run('Durchgestrichen', '<w:strike/>') + run(' H') + run('2', '<w:vertAlign w:val="subscript"/>') + run('O x') + run('2', '<w:vertAlign w:val="superscript"/>'))
    + para(run('Arial 14', '<w:rFonts w:ascii="Arial" w:hAnsi="Arial"/><w:sz w:val="28"/>') + run(' ') + run('Times 10', '<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman"/><w:sz w:val="20"/>')
           + run(' ') + run('Courier', '<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New"/>'))
    + para(run('Rot', '<w:color w:val="FF0000"/>') + run(' ') + run('Blau', '<w:color w:val="2563EB"/>') + run(' ') + run('Gelb markiert', '<w:highlight w:val="yellow"/>')
           + run(' ') + run('Kapitälchen', '<w:smallCaps/>') + run(' ') + run('Großbuchstaben', '<w:caps/>'))
    + para('Zentrierter Absatz', None, '<w:jc w:val="center"/>') + para('Rechtsbündig', None, '<w:jc w:val="right"/>')
    + para('Blocksatz ' * 20, None, '<w:jc w:val="both"/>')
    + para('Eingerückt mit hängendem Einzug und doppeltem Zeilenabstand.', None, '<w:spacing w:line="480" w:lineRule="auto" w:before="240" w:after="240"/><w:ind w:left="1134" w:hanging="567"/>')
    + para('Absatz mit Schattierung', None, '<w:shd w:val="clear" w:color="auto" w:fill="E2EFDA"/>')
)
F['lists_nested'] = (
    para('Listen', 'Heading1') + li('Punkt eins', 1) + li('Unterpunkt eins a', 1, 1) + li('Unter-unterpunkt', 1, 2) + li('Unterpunkt eins b', 1, 1) + li('Punkt zwei', 1)
    + para('Nummeriert:') + li('Erstens', 2) + li('Erstens a', 2, 1) + li('Erstens a i', 2, 2) + li('Zweitens', 2) + li('Drittens', 2)
)
F['numbering_restart'] = (
    para('Nummerierung neu beginnen', 'Heading1') + li('Liste A eins', 2) + li('Liste A zwei', 2) + li('Liste A drei', 2) + para('Zwischentext.')
    + li('Liste B eins (Neustart)', 3) + li('Liste B zwei', 3) + para('Noch ein Zwischentext.') + li('Liste C fünf', 4) + li('Liste C sechs', 4)
)
F['table_merges'] = para('Tabelle', 'Heading1') + table_merges() + para('Tabelle 1: Umsatz je Region', 'Caption')
F['image_inline'] = para('Bild', 'Heading1') + para(run('Vor dem Bild ') + drawing_inline() + run(' nach dem Bild.')) + para('Abbildung 1: Testbild', 'Caption')
F['image_floating'] = para('Schwebendes Bild', 'Heading1') + para(drawing_anchor() + run('Text fließt um das Bild herum. ' * 12))
F['header_footer'] = para('Kopf- und Fußzeile', 'Heading1') + para('Seite eins.') + para(run('') + '<w:r><w:br w:type="page"/></w:r>') + para('Seite zwei.') + para('<w:r><w:br w:type="page"/></w:r>') + para('Seite drei.')
F['footnotes_endnotes'] = (para('Fußnoten', 'Heading1')
                           + para(run('Ein Satz mit Fußnote') + '<w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr><w:footnoteReference w:id="1"/></w:r>' + run(' und noch einer')
                                  + '<w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr><w:footnoteReference w:id="2"/></w:r>' + run('.'))
                           + para(run('Mit Endnote') + '<w:r><w:rPr><w:rStyle w:val="EndnoteReference"/></w:rPr><w:endnoteReference w:id="1"/></w:r>' + run('.')))
F['comments_replies'] = (para('Kommentare', 'Heading1')
                         + para('<w:commentRangeStart w:id="1"/><w:commentRangeStart w:id="2"/>' + run('Umsatz 412.300 €') + '<w:commentRangeEnd w:id="1"/><w:commentRangeEnd w:id="2"/>'
                                + '<w:r><w:commentReference w:id="1"/></w:r><w:r><w:commentReference w:id="2"/></w:r>' + run(' im Jahr.'))
                         + para('<w:commentRangeStart w:id="3"/>' + run('Erledigte Stelle') + '<w:commentRangeEnd w:id="3"/><w:r><w:commentReference w:id="3"/></w:r>'))
F['tracked_changes'] = (para('Änderungen', 'Heading1')
                        + para(run('Der Vertrag beginnt ') + '<w:del w:id="101" w:author="Jonas Keller" w:date="2026-12-01T10:00:00Z"><w:r><w:delText>am Montag</w:delText></w:r></w:del>'
                               + '<w:ins w:id="102" w:author="Jonas Keller" w:date="2026-12-01T10:00:00Z">' + run('am Dienstag') + '</w:ins>' + run(' um neun.'))
                        + para(run('Format geändert', '<w:b/><w:rPrChange w:id="103" w:author="Anna Berg" w:date="2026-12-01T10:00:00Z"><w:rPr/></w:rPrChange>')))
_toc_entries = ''.join(
    para(f'<w:hyperlink w:anchor="_Toc{i}" w:history="1">{run(t)}<w:r><w:tab/></w:r>{run(str(p))}</w:hyperlink>', 'TOC1' if lv == 1 else 'TOC2',
         '<w:tabs><w:tab w:val="right" w:leader="dot" w:pos="9016"/></w:tabs>')
    for i, (t, lv, p) in enumerate([('Kapitel Eins', 1, 1), ('Abschnitt 1.1', 2, 1), ('Kapitel Zwei', 1, 2)]))
F['toc_field'] = (para('Inhaltsverzeichnis', 'TOCHeading')
                  + '<w:p><w:pPr><w:pStyle w:val="TOC1"/></w:pPr><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h \\z \\u </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r></w:p>'
                  + _toc_entries + '<w:p><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>'
                  + para('<w:bookmarkStart w:id="10" w:name="_Toc0"/>' + run('Kapitel Eins') + '<w:bookmarkEnd w:id="10"/>', 'Heading1') + para('Text eins.')
                  + para('<w:bookmarkStart w:id="11" w:name="_Toc1"/>' + run('Abschnitt 1.1') + '<w:bookmarkEnd w:id="11"/>', 'Heading2')
                  + para('<w:r><w:br w:type="page"/></w:r>')
                  + para('<w:bookmarkStart w:id="12" w:name="_Toc2"/>' + run('Kapitel Zwei') + '<w:bookmarkEnd w:id="12"/>', 'Heading1') + para('Text zwei.'))
F['page_setup'] = para('Seite einrichten: US Letter, 1 Zoll Ränder', 'Heading1') + para('Inhalt.')
F['sections_orientation'] = (para('Hochformat-Abschnitt', 'Heading1') + para('Erste Seite im Hochformat.')
                             + para('Ende Abschnitt 1', None, sect(type_='nextPage'))
                             + para('Querformat-Abschnitt', 'Heading1') + para('Diese Seite ist quer.')
                             + para('Ende Abschnitt 2', None, sect(w=16838, h=11906, orient='landscape', type_='nextPage'))
                             + para('Wieder hoch', 'Heading1') + para('Letzte Seite.'))
F['columns'] = (para('Zweispaltig', 'Heading1') + para('Vor den Spalten.', None, sect(type_='continuous'))
                + ''.join(para(f'Spaltentext Absatz {i}. ' + 'Lorem ipsum dolor sit amet, consectetur adipiscing elit. ' * 3) for i in range(1, 7))
                + para('Ende der Spalten.', None, sect(cols=2, type_='continuous')) + para('Wieder einspaltig.'))
F['hyperlinks_bookmarks'] = (para('Links', 'Heading1')
                             + para(run('Siehe ') + '<w:hyperlink r:id="rIdLink1" w:history="1">' + run('Beispielseite', '<w:rStyle w:val="Hyperlink"/>') + '</w:hyperlink>'
                                    + run(' und ') + '<w:hyperlink w:anchor="Ziel" w:history="1">' + run('Sprungmarke', '<w:rStyle w:val="Hyperlink"/>') + '</w:hyperlink>' + run('.'))
                             + para(run('Mail: ') + '<w:hyperlink r:id="rIdLink2">' + run('info@example.org', '<w:rStyle w:val="Hyperlink"/>') + '</w:hyperlink>')
                             + para('<w:r><w:br w:type="page"/></w:r>')
                             + para('<w:bookmarkStart w:id="20" w:name="Ziel"/>' + run('Ziel der Sprungmarke') + '<w:bookmarkEnd w:id="20"/>', 'Heading2'))
F['equations'] = para('Formeln', 'Heading1') + omml()
F['text_box'] = para('Textfeld', 'Heading1') + para(run('Anker ') + text_box()) + para('Text nach dem Kasten.')
F['emoji_rtl'] = (para('Zeichen', 'Heading1') + para('Umlaute: ÄÖÜ äöü ß – „Anführung“ ‚einfach‘ … € ©')
                  + para('Emoji: 😀 🚀 👍🏽 👨‍👩‍👧 🇩🇪')
                  + para(run('مرحبا بالعالم، هذا نص عربي.', '<w:rtl/>'), None, '<w:bidi/>')
                  + para(run('שלום עולם', '<w:rtl/>'), None, '<w:bidi/><w:jc w:val="right"/>')
                  + para('中文 日本語 한국어 Ελληνικά Русский'))
F['page_breaks'] = ''.join(para(f'Seite {i}', 'Heading1') + para('Text ' * 30) + (para('<w:r><w:br w:type="page"/></w:r>') if i < 5 else '') for i in range(1, 6))
F['long_doc'] = para('Langes Dokument', 'Title') + ''.join(
    (para(f'Kapitel {i // 10 + 1}', 'Heading1') if i % 10 == 0 else '') + para(f'Absatz {i}. ' + 'Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. ' * 3)
    for i in range(150))

SPECIAL_SECT = {
    'header_footer': dict(header=True, title_pg=True),
    'page_setup': dict(w=12240, h=15840, margins=(1440, 1440, 1440, 1440)),
    'sections_orientation': dict(),
}


def build(name, body, final_sect=None, all_parts=True):
    img1, img2 = png(), png(180, 105, (22, 163, 74))
    rels = ['<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
            '<Relationship Id="rIdNum" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>',
            '<Relationship Id="rIdSettings" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>',
            '<Relationship Id="rIdFn" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes" Target="footnotes.xml"/>',
            '<Relationship Id="rIdEn" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/endnotes" Target="endnotes.xml"/>',
            '<Relationship Id="rIdCm" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments" Target="comments.xml"/>',
            '<Relationship Id="rIdCmEx" Type="http://schemas.microsoft.com/office/2011/relationships/commentsExtended" Target="commentsExtended.xml"/>',
            '<Relationship Id="rIdHeader1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>',
            '<Relationship Id="rIdFooter1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>',
            '<Relationship Id="rIdHeader2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header2.xml"/>',
            '<Relationship Id="rIdFooter2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer2.xml"/>',
            '<Relationship Id="rIdImg1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.png"/>',
            '<Relationship Id="rIdImg2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image2.png"/>',
            '<Relationship Id="rIdLink1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.org/seite?a=1&amp;b=2" TargetMode="External"/>',
            '<Relationship Id="rIdLink2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="mailto:info@example.org" TargetMode="External"/>']
    doc = f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document {NS}><w:body>{body}{final_sect or sect()}</w:body></w:document>'
    ct = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>'
          '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
          '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
          '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
          '<Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>'
          '<Override PartName="/word/footnotes.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml"/>'
          '<Override PartName="/word/endnotes.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.endnotes+xml"/>'
          '<Override PartName="/word/comments.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml"/>'
          '<Override PartName="/word/commentsExtended.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.commentsExtended+xml"/>'
          + ''.join(f'<Override PartName="/word/{p}{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.{p}+xml"/>' for p in ('header', 'footer') for i in (1, 2))
          + '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>')
    root_rels = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                 '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
                 '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>')
    core = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
            'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
            f'<dc:title>{name}</dc:title><dc:creator>QA</dc:creator></cp:coreProperties>')
    with zipfile.ZipFile(OUT / f'{name}.docx', 'w', zipfile.ZIP_DEFLATED) as z:
        z.writestr('[Content_Types].xml', ct)
        z.writestr('_rels/.rels', root_rels)
        z.writestr('docProps/core.xml', core)
        z.writestr('word/document.xml', doc)
        z.writestr('word/_rels/document.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' + ''.join(rels) + '</Relationships>')
        z.writestr('word/styles.xml', STYLES)
        z.writestr('word/numbering.xml', NUMBERING)
        z.writestr('word/settings.xml', SETTINGS)
        z.writestr('word/footnotes.xml', notes_xml('footnotes', [(1, 'Erste Fußnote mit Quelle.'), (2, 'Zweite Fußnote.')]))
        z.writestr('word/endnotes.xml', notes_xml('endnotes', [(1, 'Endnote am Schluss.')]))
        z.writestr('word/comments.xml', comments_xml())
        z.writestr('word/commentsExtended.xml', comments_ext_xml())
        z.writestr('word/header1.xml', header_xml('Kopfzeile Bericht'))
        z.writestr('word/footer1.xml', footer_xml())
        z.writestr('word/header2.xml', header_xml('Titelseite Kopf'))
        z.writestr('word/footer2.xml', footer_xml('Erste Seite '))
        z.writestr('word/media/image1.png', img1)
        z.writestr('word/media/image2.png', img2)


for name, body in F.items():
    build(f'docx_{name}', body, sect(**SPECIAL_SECT[name]) if name in SPECIAL_SECT else None)

# Kitchen sink: every feature but the long one, header/footer on.
sink = ''.join(b for k, b in F.items() if k not in ('long_doc', 'sections_orientation', 'columns'))
build('docx_kitchen_sink', sink, sect(header=True))
print('docx corpus:', len(F) + 1, 'files')
