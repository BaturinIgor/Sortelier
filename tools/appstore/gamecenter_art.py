"""Картинки достижений Game Center: 512x512 PNG в appstore/gamecenter/.

Кухня - ее главное блюдо на теплом круге с коричневой рамкой (Game Center сам обрезает картинку в круг).
"3 в ряд" - иконка рынка и число уровней.
Запуск: python3 tools/appstore/gamecenter_art.py (нужен Pillow). Картинки лежат в репозитории, CI их только загружает.
"""
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SPRITES = os.path.join(ROOT, "Sortelier", "Resources", "Sprites")
FONT = os.path.join(ROOT, "Sortelier", "Resources", "Fonts", "Nunito-Black.ttf")
OUT = os.path.join(ROOT, "appstore", "gamecenter")
SIZE = 512

# кухня -> блюдо, которое ее узнаваемо показывает
KITCHEN_DISH = {1: "burger", 2: "sushi", 3: "pizza", 4: "taco", 5: "croissant",
                6: "dim_sum", 7: "butter_chicken", 8: "bibimbap", 9: "paella", 10: "greek_salad"}
MARKET = [100, 300, 600]

CREAM = (252, 231, 196)
PEACH = (253, 209, 158)
DARK = (74, 40, 16)
GOLD = (255, 194, 46)


def base():
    """Теплый круг с мягким градиентом от центра и двойной рамкой."""
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    grad = Image.new("RGBA", (SIZE, SIZE))
    px = grad.load()
    c = SIZE / 2
    for y in range(SIZE):
        for x in range(SIZE):
            t = min(1.0, ((x - c) ** 2 + (y - c) ** 2) ** 0.5 / c)
            px[x, y] = tuple(int(CREAM[i] + (PEACH[i] - CREAM[i]) * t) for i in range(3)) + (255,)
    mask = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(mask).ellipse((8, 8, SIZE - 8, SIZE - 8), fill=255)
    img.paste(grad, (0, 0), mask)
    d = ImageDraw.Draw(img)
    d.ellipse((8, 8, SIZE - 8, SIZE - 8), outline=DARK, width=18)
    d.ellipse((30, 30, SIZE - 30, SIZE - 30), outline=GOLD, width=6)
    return img


def place(img, sprite, box, dy=0):
    art = Image.open(os.path.join(SPRITES, sprite + ".png")).convert("RGBA")
    art.thumbnail((box, box), Image.LANCZOS)
    x = (SIZE - art.width) // 2
    y = (SIZE - art.height) // 2 + dy
    shadow = Image.new("RGBA", art.size, (0, 0, 0, 0))
    shadow.putalpha(art.getchannel("A").point(lambda a: int(a * 0.25)))
    img.alpha_composite(shadow, (x + 6, y + 10))
    img.alpha_composite(art, (x, y))


def label(img, text):
    d = ImageDraw.Draw(img)
    font = ImageFont.truetype(FONT, 92)
    w = d.textlength(text, font=font)
    d.text(((SIZE - w) / 2, SIZE - 190), text, font=font, fill="white", stroke_width=10, stroke_fill=DARK)


def main():
    os.makedirs(OUT, exist_ok=True)
    for biome, dish in KITCHEN_DISH.items():
        img = base()
        place(img, "dish_" + dish, 330)
        img.save(os.path.join(OUT, f"kitchen{biome}.png"))
    for n in MARKET:
        img = base()
        place(img, "icon_market", 270, dy=-50)
        label(img, str(n))
        img.save(os.path.join(OUT, f"market{n}.png"))
    print("saved to", OUT)


if __name__ == "__main__":
    main()
