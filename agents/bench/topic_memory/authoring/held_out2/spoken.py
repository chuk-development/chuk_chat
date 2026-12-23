"""Spoken forms of numbers and dates, German and English, for the matchers."""

from __future__ import annotations

_DE = ("null eins zwei drei vier fünf sechs sieben acht neun zehn elf zwölf dreizehn vierzehn fünfzehn sechzehn "
       "siebzehn achtzehn neunzehn").split()
_EN = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen "
       "seventeen eighteen nineteen").split()
_DE10 = ["", "", *"zwanzig dreißig vierzig fünfzig sechzig siebzig achtzig neunzig".split()]
_EN10 = ["", "", *"twenty thirty forty fifty sixty seventy eighty ninety".split()]
_DE_MONTH = "Januar Februar März April Mai Juni Juli August September Oktober November Dezember".split()
_EN_MONTH = "January February March April May June July August September October November December".split()
_EN_ORD = {1: "first", 2: "second", 3: "third", 5: "fifth", 8: "eighth", 9: "ninth", 12: "twelfth", 20: "twentieth", 30: "thirtieth"}


def month_names(month: int) -> tuple[str, str]:
    return _DE_MONTH[month - 1], _EN_MONTH[month - 1]


def de(n: int) -> str:
    if n < 20:
        return _DE[n]
    if n < 100:
        one = {1: "ein"}.get(n % 10, _DE[n % 10])
        return (one + "und" if n % 10 else "") + _DE10[n // 10]
    if n < 1000:
        head = "" if n < 200 else _DE[n // 100]
        return f"{head}hundert" + (de(n % 100) if n % 100 else "")
    head = "" if n < 2000 else de(n // 1000)
    return f"{head}tausend" + (de(n % 1000) if n % 1000 else "")


def en(n: int) -> str:
    if n < 20:
        return _EN[n]
    if n < 100:
        return _EN10[n // 10] + (f"-{_EN[n % 10]}" if n % 10 else "")
    if n < 1000:
        return f"{_EN[n // 100]} hundred" + (f" and {en(n % 100)}" if n % 100 else "")
    return f"{en(n // 1000)} thousand" + (f" {en(n % 1000)}" if n % 1000 else "")


def spoken(number: str) -> list[str]:
    """Other forms of ``47116`` or ``4.8``. Numbers up to 12 are done by the matcher itself."""
    if "." in number:
        a, b = number.split(".")
        out = [f"{de(int(a))} komma {' '.join(_DE[int(c)] for c in b)}", f"{en(int(a))} point {' '.join(_EN[int(c)] for c in b)}"]
        if len(b) == 2:
            out += [f"{a} euro {b}", f"{de(int(a))} {de(int(b))}", f"{de(int(a))} euro {de(int(b))}"]
        return out
    n = int(number)
    if n < 13 or n > 999_999:
        return []
    out = [f"={de(n)}", f"={en(n)}"]
    if len(number) >= 3:
        out += [" ".join(number), " ".join(_DE[int(c)] for c in number), " ".join(_EN[int(c)] for c in number)]
        if 1100 <= n < 2000:
            rest = n % 100
            out += [f"={_DE[n // 100]}hundert{de(rest) if rest else ''}", f"={_EN[n // 100]} hundred{' and ' + en(rest) if rest else ''}"]
    return out


def date_words(iso: str) -> list[str]:
    """``fünfzehnter August``, ``fifteenth of August``, ``August the fifteenth``."""
    _, month, day = (int(p) for p in iso.split("-"))
    irregular = {1: "erste", 3: "dritte", 7: "siebte", 8: "achte"}
    german = irregular.get(day) or de(day) + ("te" if day < 20 else "ste")
    tens, ones = day // 10 * 10, day % 10
    if day in _EN_ORD:
        english = _EN_ORD[day]
    elif day < 20:
        english = _EN[day] + "th"
    else:
        english = f"{_EN10[tens // 10]}-{_EN_ORD.get(ones, _EN[ones] + 'th')}"
    m_de, m_en = _DE_MONTH[month - 1], _EN_MONTH[month - 1]
    return [f"{german}{x} {m_de}" for x in ("", "n", "r")] + [
        f"{english} of {m_en}", f"{english} {m_en}", f"{m_en} {english}", f"{m_en} the {english}"]


def clock_words(hour: int, minute: int) -> list[str]:
    out = [f"{de(hour)} Uhr" + (f" {de(minute)}" if minute else "")]
    twelve = hour - 12 if hour > 12 else hour
    if minute >= 10:
        out.append(f"{en(twelve)} {en(minute)}")
    return out
