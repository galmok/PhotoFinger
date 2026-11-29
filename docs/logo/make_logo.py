from PIL import Image, ImageDraw
import os

SIZE = 1024
BG = (24, 28, 38, 255)
BG2 = (46, 52, 68, 255)
EDGE = (244, 168, 61, 255)
CARD = (244, 238, 225, 255)
CARD_SHADE = (220, 212, 194, 255)
DARK = (32, 36, 44, 255)
ORANGE = (222, 116, 59, 255)
BLUE = (84, 140, 191, 255)

def dot_row(d, y, colors):
    r = 20
    gap = 54
    total = len(colors) * (r * 2) + (len(colors) - 1) * gap
    x0 = (SIZE - total) // 2
    for i, color in enumerate(colors):
        x = x0 + i * (r * 2 + gap)
        d.rounded_rectangle([x, y, x + r * 2, y + r * 2], radius=10, fill=color)

def build():
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    base = Image.new("RGBA", (SIZE, SIZE), BG)

    checker = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    cd = ImageDraw.Draw(checker)
    cell = 64
    for gy in range(0, SIZE, cell):
        for gx in range(0, SIZE, cell):
            fill = BG2 if (gx // cell + gy // cell) % 2 == 0 else BG
            cd.rectangle([gx, gy, gx + cell - 1, gy + cell - 1], fill=fill)

    mask = Image.new("L", (SIZE, SIZE), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle([64, 64, 960, 960], radius=152, fill=255)
    base.paste(checker, (0, 0), mask)

    d = ImageDraw.Draw(base)
    d.rounded_rectangle([56, 56, 968, 968], radius=184, outline=EDGE, width=28)
    dot_row(d, 120, [EDGE, ORANGE, BLUE])

    card_box = [220, 252, 788, 780]
    d.rounded_rectangle(card_box, radius=84, fill=CARD, outline=EDGE, width=24)
    d.rounded_rectangle([232, 264, 776, 768], radius=74, fill=None, outline=CARD_SHADE, width=8)

    for i in range(1, 8):
        x = 252 + i * 68
        d.line([(x, 284), (x, 748)], fill=(226, 219, 203, 255), width=4)
    for i in range(1, 7):
        y = 284 + i * 68
        d.line([(252, y), (756, y)], fill=(226, 219, 203, 255), width=4)

    corner_len = 94
    corner_w = 32
    corners = [
        ((280, 304), (280, 304 + corner_len), (280, 304), (280 + corner_len, 304)),
        ((728, 304), (728, 304 + corner_len), (728, 304), (728 - corner_len, 304)),
        ((280, 728), (280, 728 - corner_len), (280, 728), (280 + corner_len, 728)),
        ((728, 728), (728, 728 - corner_len), (728, 728), (728 - corner_len, 728)),
    ]
    for a1, b1, a2, b2 in corners:
        d.line([a1, b1], fill=ORANGE, width=corner_w)
        d.line([a2, b2], fill=ORANGE, width=corner_w)

    cx, cy = 504, 516
    for r, width, color in [
        (196, 24, DARK),
        (150, 22, DARK),
        (102, 22, BLUE),
        (56, 20, ORANGE),
    ]:
        d.arc([cx - r, cy - r, cx + r, cy + r], start=228, end=318, fill=color, width=width)
        d.arc([cx - r, cy - r, cx + r, cy + r], start=42, end=132, fill=color, width=width)

    d.ellipse([cx - 24, cy - 22, cx + 24, cy + 24], outline=ORANGE, width=18)
    dot_row(d, 882, [BLUE, ORANGE, EDGE])

    return img, base

if __name__ == "__main__":
    out_dir = os.path.dirname(os.path.abspath(__file__))
    _, base = build()
    base.save(os.path.join(out_dir, "photo-finger-curseforge-1024.png"), optimize=True)
    base.resize((512, 512), Image.Resampling.LANCZOS).save(
        os.path.join(out_dir, "photo-finger-curseforge-512.png"), optimize=True
    )
