import pytest

from topic_memory.match import matcher, matches, normalize, speaks_of_past


@pytest.mark.parametrize("spec, text", [
    ("wohn & hamburg", "Der Nutzer wohnt in Hamburg."),
    ("*zahnarzt", "Kinderzahnarzt Dr. X"),
    ("d:2026-05-03", "am 3. Mai"),
    ("d:2026-05-03", "on May 3rd, 2026"),
    ("d:2026-05-03", "3.5.2026"),
    ("d:2026-05-03", "03.05."),
    ("d:2026-05-03", "2026-05-03"),
    ("d:2026-03-26", "26. März"),
    ("d:2026-03-26", "the 26th of March"),
    ("4", "vier Personen"),
    ("2,4", "2.4 bar"),
    ("1284.7", "Stand: 1.284,7"),
    ("60000", "bei 60.000 km"),
    ("140000", "140,000 km"),
    ("yild|yıld", "Frau Yıldız"),
    ("0119", "Pete, 555-0119"),
    ("690", "690 Euro"),
])
def test_matches(spec, text):
    assert matches(spec, text), normalize(text)


@pytest.mark.parametrize("spec, text", [
    ("wohn & hamburg", "Hamburg ist schön"),
    ("d:2026-05-03", "13. Mai"),
    ("d:2026-05-03", "3. Mai".replace("3", "30")),
    ("d:2026-05-03", "13.5.2026"),
    ("4", "14 Personen"),
    ("4", "4,5 Liter"),
    ("2", "2026"),
    ("28", "28.5"),
    ("no|nein", "nothing in November now"),
    ("golf ! polo", "Golf, kein Polo"),
    ("82", "182 cm"),
])
def test_does_not_match(spec, text):
    assert not matches(spec, text), normalize(text)


def test_empty_matcher_is_refused():
    with pytest.raises(ValueError):
        matcher(" ! x")


def test_past_words():
    assert speaks_of_past("Wohnt nicht mehr in Kiel")
    assert speaks_of_past("Moved from Kiel to Bonn")
    assert not speaks_of_past("Wohnt in Kiel")
