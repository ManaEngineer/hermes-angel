#!/usr/bin/env python3
"""Generate crisp Hermes Angel branding artwork (wallpaper, Ventoy GRUB theme assets, icon)."""

from __future__ import annotations

from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

OUT = Path("/work/build/branding") if Path("/work").exists() else Path(__file__).resolve().parent.parent / "build" / "branding"
OUT.mkdir(parents=True, exist_ok=True)


def load_font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = [
        "C:/Windows/Fonts/segoeuib.ttf" if bold else "C:/Windows/Fonts/segoeui.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    ]
    for c in candidates:
        if Path(c).is_file():
            return ImageFont.truetype(c, size)
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def draw_gradient_bg(w: int, h: int) -> Image.Image:
    img = Image.new("RGB", (w, h))
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        r = int(10 + 9 * (1 - t))
        g = int(13 + 12 * (1 - t))
        b = int(24 + 20 * (1 - t))
        for x in range(w):
            px[x, y] = (r, g, b)
    return img


def draw_angel_emblem(draw: ImageDraw.ImageDraw, cx: int, cy: int, scale: float) -> None:
    gold = (232, 196, 104)
    gold_soft = (140, 118, 66)
    cyan = (96, 200, 230)

    r_outer = int(115 * scale)
    draw.ellipse([cx - r_outer, cy - r_outer, cx + r_outer, cy + r_outer], outline=gold_soft, width=max(2, int(2.5 * scale)))
    r_inner = int(96 * scale)
    draw.ellipse([cx - r_inner, cy - r_inner, cx + r_inner, cy + r_inner], outline=(42, 56, 82), width=max(1, int(2 * scale)))

    # Halo arc
    hw = int(58 * scale)
    hh = int(16 * scale)
    hy = cy - int(66 * scale)
    draw.ellipse([cx - hw, hy - hh, cx + hw, hy + hh], outline=gold, width=max(2, int(4.5 * scale)))

    # Stylized symmetric Hermes wings
    for side in (-1, 1):
        for i, (dx1, dy1, dx2, dy2, dx3, dy3) in enumerate([
            (18, -10, 88, -38, 68, -6),
            (20, 6, 78, -8, 56, 16),
            (18, 22, 62, 18, 42, 34),
        ]):
            pts = [
                (cx + side * int(dx1 * scale), cy + int(dy1 * scale)),
                (cx + side * int(dx2 * scale), cy + int(dy2 * scale)),
                (cx + side * int(dx3 * scale), cy + int(dy3 * scale)),
            ]
            col = gold if i == 0 else (196, 165, 92) if i == 1 else cyan
            draw.polygon(pts, fill=col)

    sw = max(2, int(5 * scale))
    draw.rounded_rectangle(
        [cx - sw, cy - int(42 * scale), cx + sw, cy + int(62 * scale)],
        radius=sw,
        fill=gold,
    )
    dot = int(10 * scale)
    draw.ellipse([cx - dot, cy - int(46 * scale) - dot, cx + dot, cy - int(46 * scale) + dot], fill=cyan)


def make_wallpaper() -> None:
    w, h = 1920, 1080
    img = draw_gradient_bg(w, h)
    draw = ImageDraw.Draw(img)

    grid_col = (22, 29, 44)
    for gx in range(0, w, 96):
        draw.line([(gx, 0), (gx, h)], fill=grid_col, width=1)
    for gy in range(0, h, 96):
        draw.line([(0, gy), (w, gy)], fill=grid_col, width=1)

    draw_angel_emblem(draw, w // 2, h // 2 - 55, 1.45)

    f_title = load_font(62, bold=True)
    f_sub = load_font(24, bold=False)
    title = "HERMES ANGEL"
    sub = "PLUG-AND-PLAY RESCUE & DIAGNOSTICS  ·  POWERED BY NOUS HERMES LIGHT"
    tb = draw.textbbox((0, 0), title, font=f_title)
    sb = draw.textbbox((0, 0), sub, font=f_sub)
    draw.text(((w - (tb[2] - tb[0])) // 2, h // 2 + 132), title, fill=(242, 245, 252), font=f_title)
    draw.text(((w - (sb[2] - sb[0])) // 2, h // 2 + 212), sub, fill=(145, 174, 208), font=f_sub)

    img.save(OUT / "hermes-angel-wallpaper.png", "PNG", optimize=True)
    print("[ok] Generated hermes-angel-wallpaper.png")


def make_ventoy_assets() -> None:
    w, h = 1024, 768
    img = draw_gradient_bg(w, h)
    draw = ImageDraw.Draw(img)

    draw.rectangle([0, 0, w, 4], fill=(232, 196, 104))
    for gx in range(0, w, 64):
        draw.line([(gx, 0), (gx, h)], fill=(20, 27, 42), width=1)
    for gy in range(0, h, 64):
        draw.line([(0, gy), (w, gy)], fill=(20, 27, 42), width=1)

    draw_angel_emblem(draw, 94, 78, 0.44)
    f_title = load_font(38, bold=True)
    f_sub = load_font(17, bold=False)
    draw.text((160, 38), "HERMES ANGEL", fill=(244, 246, 252), font=f_title)
    draw.text((162, 86), "Plug-and-Play Rescue USB  ·  Nous Hermes Light + Ubuntu 24.04 Live", fill=(148, 175, 206), font=f_sub)

    draw.rounded_rectangle([64, 152, w - 64, h - 92], radius=14, fill=(14, 19, 31), outline=(54, 72, 104), width=2)
    img.save(OUT / "ventoy-bg.png", "PNG", optimize=True)

    # Ventoy GRUB2 selected item pill (select_c.png, select_w.png, select_e.png)
    theme_dir = OUT / "ventoy-theme"
    theme_dir.mkdir(parents=True, exist_ok=True)
    img.save(theme_dir / "ventoy-bg.png", "PNG", optimize=True)

    gold_bg = (232, 196, 104, 255)
    Image.new("RGBA", (8, 38), gold_bg).save(theme_dir / "select_c.png")
    west = Image.new("RGBA", (10, 38), (0, 0, 0, 0))
    ImageDraw.Draw(west).rounded_rectangle([0, 0, 18, 37], radius=8, fill=gold_bg)
    west.save(theme_dir / "select_w.png")
    east = Image.new("RGBA", (10, 38), (0, 0, 0, 0))
    ImageDraw.Draw(east).rounded_rectangle([-8, 0, 9, 37], radius=8, fill=gold_bg)
    east.save(theme_dir / "select_e.png")

    # Terminal box 9-slice for GRUB console fallback
    tbg = (12, 16, 26, 235)
    for part in ("c", "n", "s", "e", "w", "ne", "nw", "se", "sw"):
        Image.new("RGBA", (4, 4), tbg).save(theme_dir / f"terminal_box_{part}.png")

    print("[ok] Generated Ventoy GRUB2 theme assets")


def make_icon() -> None:
    w = h = 256
    img = Image.new("RGBA", (w, h), (14, 19, 32, 255))
    draw = ImageDraw.Draw(img)
    draw_angel_emblem(draw, w // 2, h // 2, 0.92)
    img.save(OUT / "hermes-angel-icon.png", "PNG", optimize=True)
    print("[ok] Generated hermes-angel-icon.png")


if __name__ == "__main__":
    make_wallpaper()
    make_ventoy_assets()
    make_icon()
