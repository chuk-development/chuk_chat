# Builds test fixtures with openpyxl: formulas, formats, merges, several
# sheets, a chart, a frozen pane, validation, conditional formatting.
import sys
from openpyxl import Workbook
from openpyxl.chart import BarChart, LineChart, Reference
from openpyxl.formatting.rule import ColorScaleRule
from openpyxl.styles import Alignment, Font, PatternFill, Border, Side
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.workbook.defined_name import DefinedName
import datetime

out = sys.argv[1]
wb = Workbook()
ws = wb.active
ws.title = 'Budget 2027'
ws.append(['Monat', 'Umsatz', 'Kosten', 'Gewinn', 'Marge'])
months = ['Jan', 'Feb', 'Mär', 'Apr', 'Mai', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dez']
rev = [28400, 30200, 31800, 33500, 34500, 35100, 33900, 32600, 36200, 37800, 38900, 39400]
cost = [24100, 25000, 26300, 27400, 28150, 28700, 27900, 26800, 29100, 30200, 31000, 31300]
for i, m in enumerate(months):
    r = i + 2
    ws.append([m, rev[i], cost[i], f'=B{r}-C{r}', f'=D{r}/B{r}'])
ws.append(['Summe', '=SUM(B2:B13)', '=SUM(C2:C13)', '=SUM(D2:D13)', '=D14/B14'])
for c in 'ABCDE':
    ws[f'{c}1'].font = Font(bold=True)
    ws[f'{c}14'].font = Font(bold=True)
for r in range(2, 15):
    for c in 'BCD':
        ws[f'{c}{r}'].number_format = '#,##0 "€"'
    ws[f'E{r}'].number_format = '0.0 %'
ws.column_dimensions['A'].width = 14
ws.freeze_panes = 'A2'
ws.conditional_formatting.add('E2:E13', ColorScaleRule(start_type='min', start_color='F8696B', end_type='max', end_color='63BE7B'))
for c in 'ABCDE':
    ws[f'{c}14'].border = Border(top=Side(style='thin', color='000000'))

k = wb.create_sheet('Kosten')
k.merge_cells('A1:C1')
k['A1'] = 'Kostenübersicht'
k['A1'].font = Font(bold=True, size=14, color='FFFFFF')
k['A1'].fill = PatternFill('solid', fgColor='16A34A')
k['A1'].alignment = Alignment(horizontal='center')
k.append(['Posten', 'Priorität', 'Betrag'])
rows = [('Miete', 'Hoch', 1200.5), ('Strom', 'Mittel', 180.25), ('Internet', 'Niedrig', 49.99), ('Software', 'Mittel', 310)]
for p, pr, b in rows:
    k.append([p, pr, b])
for r in range(3, 7):
    k[f'C{r}'].number_format = '#,##0.00 "€"'
k['A7'] = 'Summe'
k['C7'] = '=SUM(C3:C6)'
k['C7'].number_format = '#,##0.00 "€"'
k['A8'] = 'Anteil Jahreskosten'
k['C8'] = "=C7*12/'Budget 2027'!C14"
k['C8'].number_format = '0.00 %'
k['A9'] = 'Stichtag'
k['C9'] = datetime.date(2026, 12, 24)
k['C9'].number_format = 'DD.MM.YYYY'
k['A10'] = 'Fehler'
k['C10'] = '=C3/0'
k['A11'] = 'Umsatz gesamt'
k['C11'] = '=SUM(Umsatz)'
k['A12'] = 'Text'
k['C12'] = '=CONCATENATE(A3," & ",A4)'
k['A13'] = 'Wahr?'
k['C13'] = '=C7>1000'
dv = DataValidation(type='list', formula1='"Hoch,Mittel,Niedrig"', allow_blank=True)
k.add_data_validation(dv)
dv.add('B3:B6')
k.column_dimensions['A'].width = 22
k.column_dimensions['C'].width = 16
wb.defined_names['Umsatz'] = DefinedName('Umsatz', attr_text="'Budget 2027'!$B$2:$B$13")

d = wb.create_sheet('Diagramme')
d['A1'] = 'Umsatz und Kosten 2027'
chart = BarChart()
chart.type = 'col'
chart.title = 'Umsatz und Kosten'
data = Reference(ws, min_col=2, min_row=1, max_col=3, max_row=13)
cats = Reference(ws, min_col=1, min_row=2, max_row=13)
chart.add_data(data, titles_from_data=True)
chart.set_categories(cats)
d.add_chart(chart, 'B3')
line = LineChart()
line.title = 'Gewinn'
line.add_data(Reference(ws, min_col=4, min_row=1, max_row=13), titles_from_data=True)
line.set_categories(cats)
d.add_chart(line, 'B20')
wb.save(out)
print('wrote', out)
