"""The GearRack icon: the Trinkets button: a jewel on its chain.

Run from the addon folder: python -B .dev/make_trinkets_icon.py media/GearRack-Trinkets.tga [preview folder]
(Pillow). It writes a 64x64 32-bit TGA, as the 1.12 client reads; with a
preview folder, two enlarged PNGs to look at. The look is the family's
(ActionBars' first): a dark round backdrop, the addons' orange, the part that
matters lit."""
import sys
from PIL import Image, ImageDraw, ImageFilter

S = 256
ORANGE, ORANGE_HI, ORANGE_LO = (255, 158, 56), (255, 214, 150), (178, 110, 39)
DIM, DIM_HI, DIM_LO = (120, 92, 66), (170, 140, 110), (84, 64, 46)
BLACK = (0, 0, 0, 255)


def trinket(d, g):  # a trinket: a jewel hanging from its chain
    d.line([(70, 34), (128, 112), (186, 34)], fill=BLACK, width=16)
    d.line([(70, 34), (128, 112), (186, 34)], fill=DIM_HI, width=7)
    gem = [(128, 84), (180, 132), (128, 214), (76, 132)]
    d.polygon([(128, 72), (192, 132), (128, 228), (64, 132)], fill=BLACK)
    d.polygon(gem, fill=ORANGE)
    d.polygon([(128, 84), (180, 132), (128, 132)], fill=ORANGE_HI)
    d.polygon([(76, 132), (128, 132), (128, 214)], fill=ORANGE_LO)
    g.polygon(gem, fill=(255, 158, 56, 150))


def render(draw):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(img).ellipse((6, 6, S - 6, S - 6), fill=(12, 10, 8, 235))
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw(ImageDraw.Draw(layer), ImageDraw.Draw(glow))
    out = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(10)))
    out = Image.alpha_composite(out, layer)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).ellipse((6, 6, S - 6, S - 6), fill=255)
    out.putalpha(Image.composite(out.getchannel("A"), Image.new("L", (S, S), 0), mask))
    return out.resize((64, 64), Image.LANCZOS)


small = render(trinket)
small.save(sys.argv[1])
if len(sys.argv) < 3:
    sys.exit()
from pathlib import Path
out_dir = Path(sys.argv[2])
small.resize((256, 256), Image.NEAREST).save(out_dir / "preview_big.png")
# What the minimap shows: 20x20 on a green map.
bg = Image.new("RGBA", (40, 40), (90, 110, 80, 255))
bg.alpha_composite(small.resize((20, 20), Image.LANCZOS), (10, 10))
bg.resize((160, 160), Image.NEAREST).save(out_dir / "preview_minimap.png")
