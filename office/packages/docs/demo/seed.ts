/** Demo content: the offer from the mockup (office/mockup/web DocsCanvas). */
export const OFFER_MD = `# Angebot: Website-Relaunch

Für Muster GmbH · Stand 22.12.2026 · Version 3

## 1. Ausgangslage

Die aktuelle Website der Muster GmbH ist sieben Jahre alt, lädt langsam und ist auf dem Smartphone kaum bedienbar. Anfragen kommen fast nur noch per Telefon. Ziel ist ein schneller, klarer Auftritt, der Anfragen direkt online möglich macht.

## 2. Leistungen

- Konzept, Seitenstruktur und Texte für alle Hauptseiten
- Neues Design für Desktop und Smartphone
- Umsetzung mit Redaktionssystem und Kontaktformular
- Launch, Weiterleitungen und eine Schulung für Ihr Team

## 3. Preise

Alle Preise verstehen sich netto zuzüglich Umsatzsteuer. Die Abrechnung erfolgt monatlich nach tatsächlichem Aufwand auf Basis der vereinbarten Stundensätze.

| Leistung | Aufwand | Preis |
|---|---|---|
| Konzept und UX | 6 Tage | 5.400 € |
| Design | 8 Tage | 7.200 € |
| Entwicklung | 14 Tage | 12.600 € |
| Launch und Schulung | 2 Tage | 1.800 € |
| **Summe** | **30 Tage** | **27.000 €** |

## 4. Zeitplan

Start im Januar 2027, Launch Ende März 2027. Die genauen Termine stimmen wir im ersten Workshop ab.
`

/** A long document for performance tests: about `pages` A4 pages of mixed content. */
export function longMarkdown(pages: number): string {
  const words = 'Angebot Leistung Projekt Kunde Termin Budget Entwurf Abnahme Qualität Planung Umsetzung Bericht Ergebnis Analyse Konzept Design Entwicklung Schulung Betrieb Wartung'.split(' ')
  let seed = 7
  const rnd = () => ((seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648)
  const sentence = () => {
    const n = 8 + Math.floor(rnd() * 10)
    const w = Array.from({ length: n }, () => words[Math.floor(rnd() * words.length)].toLowerCase())
    w[0] = w[0][0].toUpperCase() + w[0].slice(1)
    return w.join(' ') + '.'
  }
  const para = () => Array.from({ length: 3 + Math.floor(rnd() * 4) }, sentence).join(' ')
  const out: string[] = ['# Langer Bericht', '']
  for (let p = 1; p <= pages; p++) {
    out.push(`## Kapitel ${p}`, '', para(), '', para(), '')
    if (p % 3 === 0) out.push('- ' + sentence(), '- ' + sentence(), '- ' + sentence(), '')
    if (p % 5 === 0) out.push('| A | B | C |', '|---|---|---|', ...Array.from({ length: 4 }, (_, i) => `| ${i} | ${words[i]} | ${i * 10} € |`), '')
    out.push(para(), '', para(), '')
  }
  return out.join('\n')
}
