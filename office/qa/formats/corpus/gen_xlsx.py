"""Excel-like xlsx corpus (openpyxl). Usage: python gen_xlsx.py <outdir> <image.png>

xlsx_rich.xlsx        many sheets, formulas (cross-sheet, named, errors), German number
                      formats, merges, styles, conditional formats, validation, notes,
                      hyperlinks, image, frozen panes, hidden rows/cols/sheet, protection
xlsx_charts.xlsx      one chart of each kind
xlsx_arrays.xlsx      legacy CSE and dynamic-array formulas (FILTER, SORT, UNIQUE, SEQUENCE)
xlsx_big.xlsx         a wide (300 columns) and a long (20 000 rows) sheet
"""
import datetime as dt
import sys
from pathlib import Path

from openpyxl import Workbook
from openpyxl.chart import (AreaChart, BarChart, BubbleChart, DoughnutChart, LineChart, PieChart, RadarChart, Reference,
                            ScatterChart, Series)
from openpyxl.comments import Comment
from openpyxl.drawing.image import Image as XLImage
from openpyxl.formatting.rule import (CellIsRule, ColorScaleRule, DataBarRule, FormulaRule, IconSetRule)
from openpyxl.styles import Alignment, Border, Font, PatternFill, Protection, Side
from openpyxl.utils import get_column_letter
from openpyxl.workbook.defined_name import DefinedName
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.worksheet.formula import ArrayFormula

OUT = Path(sys.argv[1])
IMG = sys.argv[2]
OUT.mkdir(parents=True, exist_ok=True)

MONTHS = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember']
REV = [34500, 36200, 41000, 29800, 30500, 33900, 38700, 35100, 31200, 36800, 31900, 32700]
COST = [21000, 22400, 23900, 20100, 22800, 24000, 24600, 23800, 22200, 25900, 25100, 26400]
EUR = '#,##0.00 [$€-407]'
thin = Side(style='thin', color='000000')
medium = Side(style='medium', color='1F3864')


def rich():
    wb = Workbook()
    ws = wb.active
    ws.title = 'Umsatz'
    ws.append(['Monat', 'Umsatz', 'Kosten', 'Gewinn', 'Marge', 'Priorität', 'Punkte', 'Datum', 'Link'])
    for i, (m, r, c) in enumerate(zip(MONTHS, REV, COST), start=2):
        ws.append([m, r, c, f'=B{i}-C{i}', f'=D{i}/B{i}', None, (i % 10) + 1, dt.date(2027, i - 1, 15)])
    ws['A14'] = 'Summe'
    ws['B14'] = '=SUM(B2:B13)'
    ws['C14'] = '=SUM(C2:C13)'
    ws['D14'] = '=SUM(D2:D13)'
    ws['E14'] = '=D14/B14'
    ws['A15'] = 'Mittel'
    ws['B15'] = '=AVERAGE(B2:B13)'
    ws['A16'] = 'Max Monat'
    ws['B16'] = '=INDEX(A2:A13,MATCH(MAX(B2:B13),B2:B13,0))'
    for r in range(2, 16):
        for col in 'BCD':
            ws[f'{col}{r}'].number_format = EUR
        ws[f'E{r}'].number_format = '0.0%'
        ws[f'H{r}'].number_format = 'DD.MM.YYYY'
    for c in ws[1]:
        c.font = Font(bold=True, color='FFFFFF')
        c.fill = PatternFill('solid', fgColor='1F3864')
        c.alignment = Alignment(horizontal='center')
        c.border = Border(bottom=medium)
    ws['A14'].font = Font(bold=True)
    ws.column_dimensions['A'].width = 16
    ws.column_dimensions['B'].width = 14
    ws.freeze_panes = 'B2'
    ws.auto_filter.ref = 'A1:E13'
    # conditional formats
    ws.conditional_formatting.add('E2:E13', ColorScaleRule(start_type='min', start_color='F8696B', mid_type='percentile', mid_value=50, mid_color='FFEB84', end_type='max', end_color='63BE7B'))
    ws.conditional_formatting.add('B2:B13', CellIsRule(operator='greaterThan', formula=['36000'], fill=PatternFill('solid', bgColor='FEF3C7'), font=Font(bold=True)))
    ws.conditional_formatting.add('C2:C13', DataBarRule(start_type='min', end_type='max', color='638EC6'))
    ws.conditional_formatting.add('D2:D13', IconSetRule('3Arrows', 'percent', [0, 33, 67]))
    ws.conditional_formatting.add('A2:A13', FormulaRule(formula=['$D2<10000'], fill=PatternFill('solid', bgColor='FECACA')))
    # validation
    dv = DataValidation(type='list', formula1='"Hoch,Mittel,Niedrig"', allow_blank=True, showErrorMessage=True, error='Bitte aus der Liste wählen')
    ws.add_data_validation(dv)
    dv.add('F2:F13')
    dv2 = DataValidation(type='whole', operator='between', formula1='1', formula2='10', showErrorMessage=True)
    ws.add_data_validation(dv2)
    dv2.add('G2:G13')
    dv3 = DataValidation(type='date', operator='greaterThan', formula1='DATE(2027,1,1)')
    ws.add_data_validation(dv3)
    dv3.add('H2:H13')
    dv4 = DataValidation(type='textLength', operator='lessThanOrEqual', formula1='20', prompt='Max 20 Zeichen', showInputMessage=True)
    ws.add_data_validation(dv4)
    dv4.add('A20:A25')
    dv5 = DataValidation(type='custom', formula1='MOD(B20,2)=0')
    ws.add_data_validation(dv5)
    dv5.add('B20:B25')
    for r, p in zip(range(2, 14), ['Hoch', 'Mittel', 'Niedrig'] * 4):
        ws[f'F{r}'] = p
    # notes
    ws['B2'].comment = Comment('Januar ist geschätzt.', 'Anna Berg')
    ws['D14'].comment = Comment('Summe aller Monate.', 'Jonas Keller')
    # hyperlinks
    ws['I2'] = 'Webseite'
    ws['I2'].hyperlink = 'https://example.org/umsatz'
    ws['I3'] = 'Mail'
    ws['I3'].hyperlink = 'mailto:info@example.org'
    ws['I4'] = 'Zu Kosten'
    ws['I4'].hyperlink = '#Kosten!A1'
    # hidden row and column
    ws.row_dimensions[13].hidden = True
    ws.column_dimensions['G'].hidden = True
    ws.sheet_properties.tabColor = '16A34A'

    k = wb.create_sheet('Kosten')
    k.merge_cells('A1:C1')
    k['A1'] = 'Kostenübersicht 2027'
    k['A1'].font = Font(bold=True, size=14, color='C00000', name='Arial')
    k['A1'].alignment = Alignment(horizontal='center', vertical='center')
    k.row_dimensions[1].height = 30
    rows = [
        ('Personal', 12000), ('Miete', 3500), ('Strom', 450.5), ('Marketing', 2200), ('Sonstiges', 999.99),
    ]
    for i, (n, v) in enumerate(rows, start=3):
        k[f'A{i}'] = n
        k[f'B{i}'] = v
        k[f'B{i}'].number_format = EUR
        for col in 'AB':
            k[f'{col}{i}'].border = Border(left=thin, right=thin, top=thin, bottom=thin)
    k['A8'] = 'Summe'
    k['B8'] = '=SUM(B3:B7)'
    k['B8'].number_format = EUR
    k['A9'] = 'Anteil am Umsatz'
    k['B9'] = '=B8/Umsatz!B14'
    k['B9'].number_format = '0.00%'
    k['A10'] = 'Umsatz gesamt (Name)'
    k['B10'] = '=SUM(UmsatzWerte)'
    k['A11'] = 'SVERWEIS'
    k['B11'] = '=VLOOKUP("Miete",A3:B7,2,FALSE)'
    k['A12'] = 'WENN'
    k['B12'] = '=IF(B8>15000,"teuer","ok")'
    k['A13'] = 'Fehler'
    k['B13'] = '=1/0'
    k['A14'] = 'Text'
    k['B14'] = '=CONCATENATE(A4," & ",A5)'
    k['A15'] = 'TEXT()'
    k['B15'] = '=TEXT(B8,"#,##0.00")'
    k['A16'] = 'Datum'
    k['B16'] = '=DATE(2026,12,24)'
    k['B16'].number_format = 'DD.MM.YYYY'
    k['A17'] = 'Wahr'
    k['B17'] = '=B8>0'
    k['A18'] = 'XVERWEIS'
    k['B18'] = '=_xlfn.XLOOKUP("Strom",A3:A7,B3:B7)'
    k['A19'] = 'Runden'
    k['B19'] = '=ROUND(B5*1.19,2)'
    k['A20'] = 'Zählen'
    k['B20'] = '=COUNTIF(Umsatz!B2:B13,">35000")'
    k['A21'] = 'Prozent'
    k['B21'] = 0.125
    k['B21'].number_format = '0.0%'
    k['A22'] = 'Gedreht'
    k['B22'] = 'Schräg'
    k['B22'].alignment = Alignment(textRotation=45)
    k['A23'] = 'Umbruch'
    k['B23'] = 'Ein langer Text der umbricht'
    k['B23'].alignment = Alignment(wrap_text=True)
    k['A24'] = 'Wahr/Falsch'
    k['B24'] = True
    k['C3'] = 'Kursiv grün'
    k['C3'].font = Font(italic=True, color='16A34A')
    k['C4'].fill = PatternFill('solid', fgColor='FFF2CC')
    k['C4'] = 'gefüllt'
    k.column_dimensions['A'].width = 24
    wb.defined_names['UmsatzWerte'] = DefinedName('UmsatzWerte', attr_text='Umsatz!$B$2:$B$13')
    wb.defined_names['Steuersatz'] = DefinedName('Steuersatz', attr_text='0.19')

    b = wb.create_sheet('Bilder')
    b['A1'] = 'Ein Bild ab B2'
    img = XLImage(IMG)
    img.anchor = 'B2'
    b.add_image(img)

    h = wb.create_sheet('Versteckt')
    h['A1'] = 'Geheim'
    h['A2'] = 42
    h.sheet_state = 'hidden'

    p = wb.create_sheet('Geschützt')
    p['A1'] = 'Gesperrt'
    p['A2'] = 'Frei'
    p['A2'].protection = Protection(locked=False)
    p.protection.sheet = True

    wb.save(OUT / 'xlsx_rich.xlsx')
    # Same workbook without notes: openpyxl writes the comments relationship with an
    # absolute target, which some readers trip over; this copy tests the rest.
    for w in wb.worksheets:
        for row in w.iter_rows():
            for c in row:
                if getattr(c, 'comment', None) is not None:
                    c.comment = None
    wb.save(OUT / 'xlsx_rich_nonotes.xlsx')


def charts():
    wb = Workbook()
    ws = wb.active
    ws.title = 'Daten'
    ws.append(['Quartal', 'Umsatz', 'Kosten', 'Größe'])
    for row in [('Q1', 120, 80, 5), ('Q2', 150, 90, 8), ('Q3', 170, 95, 12), ('Q4', 210, 110, 7)]:
        ws.append(row)
    data = Reference(ws, min_col=2, max_col=3, min_row=1, max_row=5)
    cats = Reference(ws, min_col=1, min_row=2, max_row=5)
    anchors = iter(f'{c}{r}' for r in (7, 24, 41, 58) for c in ('F', 'O'))

    def place(ch, title):
        ch.title = title
        ws.add_chart(ch, next(anchors))

    for kind, title, extra in [('col', 'Säulen', {}), ('bar', 'Balken', {}), ('col', 'Gestapelt', {'grouping': 'stacked', 'overlap': 100})]:
        ch = BarChart()
        ch.type = kind
        for k_, v in extra.items():
            setattr(ch, k_, v)
        ch.add_data(data, titles_from_data=True)
        ch.set_categories(cats)
        place(ch, title)
    ch = LineChart()
    ch.add_data(data, titles_from_data=True)
    ch.set_categories(cats)
    place(ch, 'Linie')
    ch = AreaChart()
    ch.add_data(data, titles_from_data=True)
    ch.set_categories(cats)
    place(ch, 'Fläche')
    for cls, title in [(PieChart, 'Kreis'), (DoughnutChart, 'Ring')]:
        ch = cls()
        ch.add_data(Reference(ws, min_col=2, min_row=1, max_row=5), titles_from_data=True)
        ch.set_categories(cats)
        place(ch, title)
    ch = ScatterChart()
    ch.style = 13
    xs = Reference(ws, min_col=2, min_row=2, max_row=5)
    ys = Reference(ws, min_col=3, min_row=2, max_row=5)
    s = Series(ys, xs, title='Kosten zu Umsatz')
    s.marker.symbol = 'circle'
    ch.series.append(s)
    ws.add_chart(ch, 'F75')
    ch.title = 'Punkte'
    ch = RadarChart()
    ch.add_data(data, titles_from_data=True)
    ch.set_categories(cats)
    ch.title = 'Netz'
    ws.add_chart(ch, 'O75')
    ch = BubbleChart()
    ch.series.append(Series(values=ys, xvalues=xs, zvalues=Reference(ws, min_col=4, min_row=2, max_row=5), title='Blasen'))
    ch.title = 'Blasen'
    ws.add_chart(ch, 'F92')
    wb.save(OUT / 'xlsx_charts.xlsx')


def arrays():
    wb = Workbook()
    ws = wb.active
    ws.title = 'Arrays'
    ws.append(['Name', 'Wert', 'Gruppe'])
    for row in [('Anna', 5, 'A'), ('Ben', 12, 'B'), ('Cem', 7, 'A'), ('Dora', 20, 'C'), ('Emil', 3, 'B')]:
        ws.append(row)
    ws['E1'] = 'Summe Produkt (CSE)'
    ws['E2'] = ArrayFormula('E2', '=SUM(B2:B6*B2:B6)')
    ws['G1'] = 'FILTER > 6'
    ws['G2'] = ArrayFormula('G2:G4', '=_xlfn._xlws.FILTER(A2:A6,B2:B6>6)')
    ws['H1'] = 'SORT'
    ws['H2'] = ArrayFormula('H2:H6', '=_xlfn._xlws.SORT(B2:B6)')
    ws['I1'] = 'UNIQUE'
    ws['I2'] = ArrayFormula('I2:I4', '=_xlfn.UNIQUE(C2:C6)')
    ws['J1'] = 'SEQUENCE'
    ws['J2'] = ArrayFormula('J2:J5', '=_xlfn.SEQUENCE(4)')
    ws['K1'] = 'Summe FILTER'
    ws['K2'] = '=SUM(_xlfn._xlws.FILTER(B2:B6,C2:C6="A"))'
    wb.save(OUT / 'xlsx_arrays.xlsx')


def big():
    wb = Workbook(write_only=True)
    w = wb.create_sheet('Breit')
    w.append([f'Spalte {i}' for i in range(1, 301)])
    for r in range(2, 51):
        w.append([r * 1000 + c for c in range(1, 301)])
    w.append([f'=SUM({get_column_letter(c)}2:{get_column_letter(c)}50)' for c in range(1, 301)])
    lng = wb.create_sheet('Lang')
    lng.append(['ID', 'Name', 'Betrag', 'Datum', 'Doppelt'])
    base = dt.date(2026, 1, 1)
    for r in range(2, 20002):
        lng.append([r - 1, f'Eintrag {r - 1}', round((r * 37 % 1000) / 7, 2), base + dt.timedelta(days=r % 365), f'=C{r}*2'])
    lng.append([None, 'Summe', '=SUM(C2:C20001)', None, '=SUM(E2:E20001)'])
    wb.save(OUT / 'xlsx_big.xlsx')


rich()
charts()
arrays()
big()
print('xlsx corpus: 4 files')
