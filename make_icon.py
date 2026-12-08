"""Draws the launcher icon: a one-eyed robot on yellow. Run: python make_icon.py (needs Pillow)"""
from pathlib import Path
from PIL import Image, ImageDraw

RES = Path(__file__).parent / "app_src" / "res"
YELLOW, INK, WHITE, ORANGE = "#FFD60A", "#17130A", "#FFFFFF", "#FF4B14"
S = 16  # pixels per dp while drawing; scaled down afterwards


def robot():
    """108dp adaptive foreground. Everything stays inside the 66dp circle no launcher crops."""
    im = Image.new("RGBA", (108 * S, 108 * S))
    d = ImageDraw.Draw(im)
    box = lambda *v: [n * S for n in v]
    dot = lambda x, y, r, c: d.ellipse(box(x - r, y - r, x + r, y + r), fill=c)
    d.rounded_rectangle(box(52, 28, 56, 38), 2 * S, fill=INK)   # antenna
    dot(54, 27.5, 4.5, ORANGE)
    d.rounded_rectangle(box(25, 49, 83, 63), 4 * S, fill=INK)   # ears
    d.rounded_rectangle(box(30, 35, 78, 77), 13 * S, fill=INK)  # head
    dot(54, 56, 17, WHITE)                                      # eye
    dot(54, 56, 11.5, ORANGE)
    dot(54, 56, 6, INK)
    dot(58, 52, 2.8, WHITE)
    return im


def save(im, px, path):
    path = RES / path
    path.parent.mkdir(parents=True, exist_ok=True)
    im.resize((px, px), Image.LANCZOS).save(path)


fg = robot()
save(fg, 432, "mipmap-xxxhdpi/ic_launcher_foreground.png")
full = Image.new("RGBA", fg.size, YELLOW)
full.alpha_composite(fg)
full = full.crop([18 * S, 18 * S, 90 * S, 90 * S])  # the 72dp a launcher shows
mask = Image.new("L", full.size)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, full.width - 1, full.height - 1], 18 * S, fill=255)
full.putalpha(mask)
for name, px in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    save(full, px, f"mipmap-{name}/ic_launcher.png")
full.resize((512, 512), Image.LANCZOS).save(Path(__file__).parent / "icon.png")
