"""German spots. The lines are scripted dialogue, never an imitation of the app."""
from math import exp

from PIL import Image, ImageDraw, ImageFont

# In, out, landscape lines, alternative phone lines, speaking role, camera angle.
CUES = {
    "draft": [
        (0, 3.80, "Ich will 15 % mehr Gehalt./Spiel meinen Chef.", None, "ask", 0),
        (5.28, 9.40, "Warum ausgerechnet/15 %?", None, "ai", 2),
        (9.52, 13.80, "Weil ich seit März/zwei Jobs mache.", None, "ask", 3),
        (15.36, 19.44, "Noch mal./Sei härter.", None, "ask", 4),
    ],
    "train": [
        (0, 3.32, "Lies mal deinen letzten KI-Chat vor.", "Lies mal deinen/letzten KI-Chat vor.", "read", 0),
        (3.32, 4.88, "Hier.", None, "beat", 1),
        (4.88, 6.56, "Laut.", None, "beat", 2),
        (7.96, 9.68, "Eben.", None, "beat", 4),
        (9.92, 13.00, "Wir verschlüsseln deinen Verlauf/vor dem Speichern.",
         "Wir verschlüsseln/deinen Verlauf vor/dem Speichern.", "proof", 5),
        (13.04, 17.12, "Der Schlüssel bleibt auf deinem Gerät.",
         "Der Schlüssel bleibt/auf deinem Gerät.", "proof", 6),
    ],
}


def sans(size, weight=530):
    face = ImageFont.truetype("art/InterVariable.ttf", size)
    face.set_variation_by_axes([32, weight])
    return face


def mark(canvas, width, centre, *, light=False):
    """Align the optical centres of the two frozen brand assets on one baseline."""
    key = "train" if light else "draft"
    letter = Image.open(f"art/{key}-wordmark.png").convert("RGBA")
    sign = Image.open(f"art/{key}-logo.png").convert("RGBA")
    left = centre[0] - width//2
    for tile, size, offset in ((sign, round(width*.18), 0),
                               (letter, round(width*.79), round(width*.21))):
        tile.thumbnail((size, size), Image.Resampling.LANCZOS)
        canvas.alpha_composite(tile, (left+offset, centre[1]-tile.height//2))


def closing(w, h):
    mobile = w < h
    img = Image.new("RGBA", (w, h), "#18191a")
    y = h//2 - (110 if mobile else 50)
    mark(img, 780 if mobile else 920, (w//2, y-74))
    pen = ImageDraw.Draw(img)
    pen.text((w//2, y+117), "KI-Chat mit verschlüsseltem Verlauf.", font=sans(48 if mobile else 56),
             anchor="mm", fill="#f3f2ed")
    pen.text((w//2, y+220), "chuk.chat", font=sans(46, 620), anchor="mm", fill="#bcbec1")
    return img.convert("RGB")


def dialogue(w, h, cue):
    _, _, copy, portrait, role, shot = cue
    mobile = w < h
    lines = (portrait if portrait and mobile else copy).split("/")
    left = role in ("ask", "ai") and not mobile
    y = round(h * (.672 if mobile else .80))
    x = w//2
    if left:
        x = 138
        y = 565 if shot != 3 else 670
    if role == "ai":
        y += 42
    limit = 846 if mobile else 1610
    if left:
        limit = 762 if role == "ai" else 838
    size = 148 if role == "beat" else (87 if mobile else 96)
    if role == "proof":
        size = 72 if mobile else 80
    while True:
        font = (ImageFont.truetype("art/Newsreader-Disp600.ttf", size)
                if role == "ask" else sans(size, 640 if role == "beat" else 545))
        if max(map(font.getlength, lines)) < limit:
            break
        size -= 1
    img = Image.new("RGBA", (w, h), (4, 4, 7, 0))
    if left:
        alpha = [round(173/(1+exp((u-918)/120))) for u in range(w)]
        shade = Image.new("L", (w, 1))
    else:
        alpha = [round(169*exp(-.5*((u-y)/(.142*h))**2)) for u in range(h)]
        shade = Image.new("L", (1, h))
    shade.putdata(alpha)
    img.putalpha(shade.resize((w, h)))
    if role == "ai" or (role == "proof" and shot == 5):
        width = 412 if mobile else 440
        mark(img, width, (x + (width//2 if left else 0), y - round(len(lines)*size*.56) - 83), light=True)
    pen = ImageDraw.Draw(img)
    for i, line in enumerate(lines):
        dy = (i - (len(lines)-1)/2) * size * 1.12
        pen.text((x, round(y+dy)), line, font=font, anchor="lm" if left else "mm",
                 fill="#fffcf4")
    return img
