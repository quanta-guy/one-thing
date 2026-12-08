"""Cleans GPT's art into assets: drops faint halos and loose specks, trims, shrinks.
art/voxel/*.png are 2 x 2 sheets of buildings, nature and robots.
Run: python prep_art.py (needs Pillow, numpy and scipy)"""
from pathlib import Path
import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).parent


def clean(px, out, size, bottom=False):
    solid = px[..., 3] > 127
    assert solid.any() and not solid.all(), f"{out.name}: empty or not transparent"
    solid = ndimage.binary_opening(solid, iterations=1 if bottom else 2)  # shaves specks stuck to the edge
    labels, n = ndimage.label(solid)
    sizes = ndimage.sum(solid, labels, range(1, n + 1))
    keep = np.isin(labels, 1 + np.flatnonzero(sizes > 0.0005 * solid.size))
    px = px.copy()
    px[..., 3] = np.where(keep, 255, 0)
    im = Image.fromarray(px)
    im = im.crop(im.getbbox())
    side = round(max(im.size) * 1.02)
    square = Image.new("RGBA", (side, side))
    square.paste(im, ((side - im.width) // 2, side - im.height if bottom else (side - im.height) // 2))
    out.parent.mkdir(parents=True, exist_ok=True)
    # Premultiplied resize, so hidden pixel colours do not bleed into the edge
    square.convert("RGBa").resize((size, size), Image.LANCZOS).convert("RGBA").save(out, optimize=True)


def quadrants(px):
    """Gives each separate shape to the quadrant its centre is in, so nothing is cut at the middle line."""
    solid = px[..., 3] > 127
    labels, n = ndimage.label(solid)
    h, w = solid.shape
    home = np.full(n + 1, -1)
    for i, (y, x) in enumerate(ndimage.center_of_mass(solid, labels, range(1, n + 1)), 1):
        home[i] = (y > h / 2) * 2 + (x > w / 2)
    for q in range(4):
        part = px.copy()
        part[..., 3] = np.where(home[labels] == q, px[..., 3], 0)
        yield part


def main():
    moods = list((ROOT / "art" / "moods").glob("[!_]*.png"))
    moods += [ROOT / "art" / "upgrades" / f"{name}.png" for name in ("flood", "goats", "crane")
              if (ROOT / "art" / "upgrades" / f"{name}.png").exists()]
    for src in sorted(moods):
        out = ROOT / "app_src" / "res" / "drawable-nodpi" / f"mood_{src.stem}.webp"
        out.parent.mkdir(parents=True, exist_ok=True)
        with Image.open(src) as image:
            image.convert("RGB").resize((480, 480), Image.LANCZOS).save(out, quality=85)
    robots = {"robots1": ("starter", "sparky", "striker", "ledger"),
              "robots2": ("sorter", "rider", "climber", "diver")}
    buildings = {"stone", "farm", "brick", "trade", "steam", "electric", "circular"}
    for src in sorted((ROOT / "art" / "voxel").glob("[!_]*.png")):
        if src.stem not in buildings | robots.keys() | {"nature"}:
            continue
        for q, part in enumerate(quadrants(np.array(Image.open(src).convert("RGBA")))):
            if src.stem in robots:
                out = ROOT / "assets" / "robots" / f"{robots[src.stem][q]}.png"
            elif src.stem == "nature":
                out = ROOT / "assets" / "nature" / f"{q}.png"
            else:
                out = ROOT / "assets" / "world" / f"{src.stem}_{q}.png"
            clean(part, out, 420 if src.stem in buildings else 512, bottom=True)
    for src in sorted((ROOT / "art" / "treasure").glob("[!_]*.png")):
        if src.stem not in {f"t{i}" for i in range(1, 7)} | {"chests"}:
            continue
        for q, part in enumerate(quadrants(np.array(Image.open(src).convert("RGBA")))):
            name = ("chest", "chest_open", "gold", "gold_open")[q] if src.stem == "chests" else f"{src.stem}_{q}"
            clean(part, ROOT / "assets" / "treasures" / f"{name}.png", 420 if src.stem == "chests" else 256, bottom=True)
    for src in sorted((ROOT / "art" / "upgrades").glob("[!_]*.png")):
        if src.stem not in {"up1", "up2", "tools", "trouble"}:
            continue
        for q, part in enumerate(quadrants(np.array(Image.open(src).convert("RGBA")))):
            clean(part, ROOT / "assets" / "upgrades" / f"{src.stem}_{q}.png", 256, bottom=True)
    print(len(list((ROOT / "assets").rglob("*.png"))), "images")


if __name__ == "__main__":
    main()
