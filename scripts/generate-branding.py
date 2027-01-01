#!/usr/bin/env python3
"""Generate crisp Hermes Angel branding artwork from docs/assets/hermes-angel-cover.jpg
(with procedural fallback if cover artwork is absent):
  - build/branding/hermes-angel-wallpaper.png  (1920x1080 Rescue OS desktop wallpaper)
  - build/branding/hermes-angel-icon.png       (256x256 rounded-square app icon)
  - build/branding/hermes-angel.ico            (multi-resolution Windows dialog/app icon)
  - docs/assets/social-preview.png             (1280x640 GitHub social preview, when --social is passed)
"""

from __future__ import annotations

import argparse
from pathlib import Path
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
COVER = ROOT / "docs" / "assets" / "hermes-angel-cover.jpg"
OUT = ROOT / "build" / "branding"


def load_font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = [
        "C:/Windows/Fonts/segoeuib.ttf" if bold else "C:/Windows/Fonts/segoeui.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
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
        r = int(8 + 8 * (1 - t))
        g = int(12 + 12 * (1 - t))
        b = int(26 + 22 * (1 - t))
        for x in range(w):
            px[x, y] = (r, g, b)
    return img


def make_ambient_backdrop(cover: Image.Image, w: int, h: int, brightness: float = 0.38, blur: int = 34) -> Image.Image:
    # Fill target aspect ratio cleanly with blurred, darkened cover art + subtle horizontal vignette
    cw, ch = cover.size
    scale = max(w / cw, h / ch)
    nw, nh = int(cw * scale), int(ch * scale)
    bg = cover.resize((nw, nh), Image.Resampling.LANCZOS)
    left = (nw - w) // 2
    top = (nh - h) // 2
    bg = bg.crop((left, top, left + w, top + h))
    bg = bg.filter(ImageFilter.GaussianBlur(radius=blur))
    bg = ImageEnhance.Brightness(bg).enhance(brightness)
    bg = ImageEnhance.Color(bg).enhance(1.15)
    return bg


def make_horizontal_feather_mask(w: int, h: int, feather: int) -> Image.Image:
    mask = Image.new("L", (w, h), 255)
    draw = ImageDraw.Draw(mask)
    for x in range(feather):
        alpha = int(255 * (x / max(1, feather)))
        draw.line([(x, 0), (x, h)], fill=alpha)
        draw.line([(w - 1 - x, 0), (w - 1 - x, h)], fill=alpha)
    return mask


def make_wallpaper(cover: Image.Image | None) -> None:
    w, h = 1920, 1080
    if cover is not None:
        img = make_ambient_backdrop(cover, w, h, brightness=0.35, blur=42)
        # Blend crisp centered square cover art seamlessly into the widescreen electric-blue backdrop
        side = h  # 1080x1080 crisp center art
        center_art = cover.resize((side, side), Image.Resampling.LANCZOS)
        mask = make_horizontal_feather_mask(side, side, feather=110)
        img.paste(center_art, ((w - side) // 2, 0), mask)
        # Subtle scanline-clean bottom-right credit pill for Live Rescue OS
        overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        odraw = ImageDraw.Draw(overlay)
        f_sub = load_font(18, bold=False)
        pill = "RESCUE OS  ·  POWERED BY NOUS HERMES LIGHT"
        bb = odraw.textbbox((0, 0), pill, font=f_sub)
        tw, th = bb[2] - bb[0], bb[3] - bb[1]
        px1 = w - tw - 48
        py1 = h - th - 36
        odraw.rounded_rectangle([px1 - 16, py1 - 10, px1 + tw + 16, py1 + th + 10], radius=10, fill=(8, 12, 24, 175), outline=(90, 216, 255, 110), width=1)
        odraw.text((px1 - bb[0], py1 - bb[1]), pill, fill=(215, 236, 255, 235), font=f_sub)
        img = Image.alpha_composite(img.convert("RGBA"), overlay).convert("RGB")
    else:
        img = draw_gradient_bg(w, h)
        draw = ImageDraw.Draw(img)
        f_title = load_font(62, bold=True)
        title = "HERMES ANGEL"
        tb = draw.textbbox((0, 0), title, font=f_title)
        draw.text(((w - (tb[2] - tb[0])) // 2, h // 2 - 40), title, fill=(242, 245, 252), font=f_title)

    img.save(OUT / "hermes-angel-wallpaper.png", "PNG", optimize=True)
    print("[ok] Generated hermes-angel-wallpaper.png")


def make_icon(cover: Image.Image | None) -> Image.Image:
    w = h = 256
    if cover is not None:
        # Focus tightly on the cyber-Hermes visor, winged helmet, and caduceus so it stays iconic at 16px-256px
        cw, ch = cover.size
        crop_box = (int(cw * 0.14), int(ch * 0.03), int(cw * 0.86), int(ch * 0.75))
        cropped = cover.crop(crop_box).resize((w, h), Image.Resampling.LANCZOS).convert("RGBA")
        # Rounded-square icon mask
        mask = Image.new("L", (w, h), 0)
        ImageDraw.Draw(mask).rounded_rectangle([4, 4, w - 5, h - 5], radius=46, fill=255)
        icon = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        icon.paste(cropped, (0, 0), mask)
        # Subtle electric-cyan inner border glow
        ImageDraw.Draw(icon).rounded_rectangle([5, 5, w - 6, h - 6], radius=45, outline=(90, 216, 255, 190), width=4)
    else:
        icon = Image.new("RGBA", (w, h), (14, 19, 32, 255))
        draw = ImageDraw.Draw(icon)
        draw.rounded_rectangle([8, 8, w - 9, h - 9], radius=44, outline=(90, 216, 255, 255), width=6)
        f = load_font(96, bold=True)
        bb = draw.textbbox((0, 0), "HA", font=f)
        draw.text(((w - (bb[2] - bb[0])) // 2, (h - (bb[3] - bb[1])) // 2 - 12), "HA", fill=(240, 246, 255, 255), font=f)

    icon.save(OUT / "hermes-angel-icon.png", "PNG", optimize=True)
    icon.save(
        OUT / "hermes-angel.ico",
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    print("[ok] Generated hermes-angel-icon.png and hermes-angel.ico")
    return icon


def make_social_preview(cover: Image.Image) -> None:
    """Generate a crisp 1280x640 GitHub Social Preview card at docs/assets/social-preview.png."""
    w, h = 1280, 640
    img = make_ambient_backdrop(cover, w, h, brightness=0.30, blur=36).convert("RGBA")

    # Darken right side slightly for razor-sharp typography legibility
    grad = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(grad)
    for x in range(w):
        t = max(0.0, (x - 420) / (w - 420))
        a = int(170 * t)
        gdraw.line([(x, 0), (x, h)], fill=(8, 12, 24, a))
    img = Image.alpha_composite(img, grad)

    # Framed square cover art on left
    art_size = 536
    ax, ay = 56, (h - art_size) // 2
    shadow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [ax - 4, ay - 4, ax + art_size + 4, ay + art_size + 4],
        radius=22,
        fill=(0, 0, 0, 170),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=16))
    img = Image.alpha_composite(img, shadow)

    art = cover.resize((art_size, art_size), Image.Resampling.LANCZOS).convert("RGBA")
    amask = Image.new("L", (art_size, art_size), 0)
    ImageDraw.Draw(amask).rounded_rectangle([0, 0, art_size - 1, art_size - 1], radius=18, fill=255)
    img.paste(art, (ax, ay), amask)

    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle([ax, ay, ax + art_size - 1, ay + art_size - 1], radius=18, outline=(96, 218, 255, 185), width=3)

    # Right-side headline & highlights
    tx = ax + art_size + 52
    f_kicker = load_font(19, bold=True)
    f_title = load_font(56, bold=True)
    f_sub = load_font(25, bold=False)
    f_item = load_font(21, bold=False)
    f_foot = load_font(18, bold=True)

    draw.text((tx, 96), "POWERED BY NOUS HERMES LIGHT", fill=(96, 218, 255, 255), font=f_kicker)
    draw.text((tx, 128), "HERMES ANGEL", fill=(246, 249, 255, 255), font=f_title)
    draw.text((tx, 202), "Plug-and-Play AI Troubleshooting USB", fill=(195, 215, 240, 255), font=f_sub)

    draw.line([(tx, 254), (w - 58, 254)], fill=(96, 218, 255, 95), width=2)

    bullets = [
        "Portable Mode: Windows, macOS & Linux (0 install)",
        "Direct-Boot UEFI Secure Boot Rescue OS (No Ventoy)",
        "AES-256 Passphrase Credential Vault + Guest Mode",
        "Pre-staged Git Bash, cua-driver, ripgrep & triage CLIs",
    ]
    by = 286
    for b in bullets:
        draw.ellipse([tx, by + 9, tx + 10, by + 19], fill=(96, 218, 255, 255))
        draw.text((tx + 24, by), b, fill=(230, 238, 250, 255), font=f_item)
        by += 50

    # Bottom repo pill (dynamically sized via textbbox so Linux DejaVuSans never overflows!)
    pill_y = 514
    repo_text = "github.com/ManaEngineer/hermes-angel"
    rbb = draw.textbbox((0, 0), repo_text, font=f_foot)
    rtw, rth = rbb[2] - rbb[0], rbb[3] - rbb[1]
    pill_w = max(430, rtw + 44)
    pill_h = 48
    draw.rounded_rectangle([tx, pill_y, tx + pill_w, pill_y + pill_h], radius=12, fill=(18, 30, 56, 220), outline=(96, 218, 255, 160), width=2)
    draw.text((tx + (pill_w - rtw) // 2 - rbb[0], pill_y + (pill_h - rth) // 2 - rbb[1]), repo_text, fill=(238, 245, 255, 255), font=f_foot)

    out_path = ROOT / "docs" / "assets" / "social-preview.png"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(out_path, "PNG", optimize=True)
    print(f"[ok] Generated {out_path}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--social", action="store_true", help="Also generate docs/assets/social-preview.png (1280x640)")
    parser.add_argument("--sync-win-icon", action="store_true", help="Also copy hermes-angel.ico into src/vault/hermes-angel.ico")
    args = parser.parse_args()

    OUT.mkdir(parents=True, exist_ok=True)
    cover = Image.open(COVER).convert("RGB") if COVER.is_file() else None
    make_wallpaper(cover)
    make_icon(cover)
    if args.sync_win_icon:
        dst_ico = ROOT / "src" / "vault" / "hermes-angel.ico"
        dst_ico.parent.mkdir(parents=True, exist_ok=True)
        dst_ico.write_bytes((OUT / "hermes-angel.ico").read_bytes())
        print(f"[ok] Synced {dst_ico}")
    if args.social:
        if cover is None:
            raise FileNotFoundError(f"--social requires cover art at {COVER}")
        make_social_preview(cover)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
