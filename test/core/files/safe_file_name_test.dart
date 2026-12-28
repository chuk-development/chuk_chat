// SEC-10: a file name from a document title never leaves the folder.
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/files/file_save_service.dart';

void main() {
  test('keeps a plain name', () {
    expect(safeFileName('Angebot 2027.docx'), 'Angebot 2027.docx');
    expect(safeFileName('Größe & Preis.xlsx'), 'Größe & Preis.xlsx');
  });

  test('takes the base name of any path', () {
    expect(
      safeFileName('../../.local/share/applications/x.desktop'),
      'x.desktop',
    );
    expect(
      safeFileName(
        r'..\..\AppData\Roaming\Microsoft\Windows\Start Menu\x.html',
      ),
      'x.html',
    );
    expect(safeFileName('/etc/passwd'), 'passwd');
  });

  test('no leading dots, no control or reserved characters', () {
    expect(safeFileName('.bashrc'), 'bashrc');
    expect(safeFileName('...'), 'Datei');
    expect(safeFileName('a\u0000b\nc:d*e?.md'), 'a_b_c_d_e_.md');
    expect(safeFileName('Bericht. '), 'Bericht');
    expect(safeFileName('CON.txt'), '_CON.txt');
    expect(safeFileName(''), 'Datei');
    expect(safeFileName('', fallback: 'export'), 'export');
  });

  test('caps the length and keeps the extension', () {
    final String long = '${'x' * 300}.pdf';
    final String safe = safeFileName(long);
    expect(safe.length, kMaxSafeFileNameLength);
    expect(safe, endsWith('.pdf'));
  });
}
