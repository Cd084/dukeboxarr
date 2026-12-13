"""Generate every DukeBoxarr app icon from code (Pillow only).

    python tool/make_icons.py

Writes assets/icon/dukeboxarr-1024.png plus the Windows .ico, Linux png,
web/PWA icons, macOS app icons and Android legacy + adaptive launcher icons.
Colours come from the app's Jb palette (lib/ui/theme.dart).
"""
import math
import os
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

CABINET = (20, 12, 10)
CABINET_HI = (42, 23, 18)
WOOD_A = (118, 50, 28)
WOOD_B = (48, 22, 14)
CHROME = (201, 206, 214)
CHROME_DK = (110, 116, 126)
NEON = (255, 176, 46)
NEON_HOT = (255, 226, 150)
BAND = (179, 38, 30)
PAPER = (246, 238, 219)
INK = (43, 29, 20)

W = 2048  # master canvas, supersampled


def mask(size=W):
    return Image.new("L", (size, size), 0)


def vgrad(size, top, bottom):
    g = Image.new("RGB", (1, 256))
    for y in range(256):
        t = y / 255
        g.putpixel((0, y), tuple(int(a + (b - a) * t) for a, b in zip(top, bottom)))
    return g.resize(size, Image.BICUBIC)


def boxgrad(box, top, bottom):
    """Full-canvas image whose vertical gradient spans only box (x0, y0, x1, y1)."""
    img = Image.new("RGB", (W, W), bottom)
    y0, y1 = int(box[1]), int(box[3])
    img.paste(vgrad((W, max(1, y1 - y0)), top, bottom), (0, y0))
    img.paste(Image.new("RGB", (W, max(0, y0)), top), (0, 0))
    return img


def hgrad(size, stops):
    """stops: list of (t, rgb)."""
    g = Image.new("RGB", (256, 1))
    for x in range(256):
        t = x / 255
        for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
            if t0 <= t <= t1:
                k = (t - t0) / (t1 - t0) if t1 > t0 else 0
                g.putpixel((x, 0), tuple(int(a + (b - a) * k) for a, b in zip(c0, c1)))
                break
    return g.resize(size, Image.BICUBIC)


def solid(rgb, size=W):
    return Image.new("RGB", (size, size), rgb)


def paste(img, layer, m):
    img.paste(layer, (0, 0), m)


def arch_mask(cx, top, half_w, bottom, corner, size=W):
    """Jukebox silhouette: semicircular top, straight sides, rounded base."""
    m = mask(size)
    d = ImageDraw.Draw(m)
    r = half_w
    d.pieslice([cx - r, top, cx + r, top + 2 * r], 180, 360, fill=255)
    d.rounded_rectangle([cx - r, top + r, cx + r, bottom], radius=corner, fill=255)
    d.rectangle([cx - r, top + r, cx + r, bottom - corner], fill=255)
    return m


def glow(m, radius, strength=1.0):
    g = m.filter(ImageFilter.GaussianBlur(radius))
    if strength != 1.0:
        g = g.point(lambda v: min(255, int(v * strength)))
    return g


def draw_jukebox(img, s=1.0, detail=True):
    """Draw the jukebox onto img (W x W). s scales it about the centre."""
    c = W / 2

    def X(v):
        return c + (v - 1024) * s

    def Y(v):
        return c + (v - 1024) * s

    def L(v):
        return v * s

    cx = X(1024)
    top, bottom, half = Y(250), Y(1830), L(620)

    body = arch_mask(cx, top, half, bottom, L(90))

    # Neon halo behind the cabinet.
    halo = glow(body, L(70), 0.55)
    paste(img, solid(NEON), halo)

    # Cabinet: warm wood gradient.
    paste(img, boxgrad((0, top, 0, bottom), WOOD_A, WOOD_B), body)

    # Neon tube following the arch, inset from the edge.
    inset = L(46)
    outer = arch_mask(cx, top + inset, half - inset, bottom - inset, L(60))
    tube_w = L(52)
    inner = arch_mask(cx, top + inset + tube_w, half - inset - tube_w, bottom - inset - tube_w, L(40))
    tube = ImageChops.subtract(outer, inner)
    # cut the tube at the base so it reads as two neon columns + arch
    cut = mask()
    ImageDraw.Draw(cut).rectangle([0, Y(1500), W, W], fill=255)
    tube = ImageChops.subtract(tube, cut)
    td = ImageDraw.Draw(tube)
    for x0 in (cx - half + inset, cx + half - inset - tube_w):
        td.ellipse([x0, Y(1500) - tube_w / 2, x0 + tube_w, Y(1500) + tube_w / 2], fill=255)
    paste(img, solid(NEON), glow(tube, L(28), 1.6))
    paste(img, solid(NEON), tube)
    core = tube.filter(ImageFilter.MinFilter(int(max(3, L(22))) | 1))
    paste(img, solid(NEON_HOT), core.filter(ImageFilter.GaussianBlur(L(4))))

    # Window: dark arch where the record spins.
    wtop, whalf = top + L(150), half - L(150)
    win_bottom = Y(1190)
    win = arch_mask(cx, wtop, whalf, win_bottom, L(30))
    paste(img, boxgrad((0, wtop, 0, win_bottom), (6, 4, 3), (30, 17, 13)), win)

    # Vinyl record, centred low in the window and clipped by it.
    rcx, rcy, rr = cx, Y(800), L(340)
    rec = mask()
    ImageDraw.Draw(rec).ellipse([rcx - rr, rcy - rr, rcx + rr, rcy + rr], fill=255)
    rec = ImageChops.multiply(rec, win)
    rec_img = solid((14, 14, 16))
    d = ImageDraw.Draw(rec_img)
    if detail:
        for i in range(14):
            rad = rr * (0.42 + i * 0.04)
            d.ellipse([rcx - rad, rcy - rad, rcx + rad, rcy + rad], outline=(38, 38, 44), width=max(1, int(L(5))))
    # sheen
    sheen = mask()
    sd = ImageDraw.Draw(sheen)
    sd.pieslice([rcx - rr, rcy - rr, rcx + rr, rcy + rr], 200, 235, fill=70)
    sd.pieslice([rcx - rr, rcy - rr, rcx + rr, rcy + rr], 20, 55, fill=40)
    sheen = sheen.filter(ImageFilter.GaussianBlur(L(18)))
    rec_img.paste(solid((255, 255, 255)), (0, 0), sheen)
    paste(img, rec_img, rec)
    # label
    lr = rr * 0.36
    lab = mask()
    ImageDraw.Draw(lab).ellipse([rcx - lr, rcy - lr, rcx + lr, rcy + lr], fill=255)
    lab = ImageChops.multiply(lab, win)
    paste(img, boxgrad((0, rcy - lr, 0, rcy + lr), (222, 64, 48), (150, 30, 24)), lab)
    ld = ImageDraw.Draw(img)
    if detail:
        ld.arc([rcx - lr * 0.78, rcy - lr * 0.78, rcx + lr * 0.78, rcy + lr * 0.78], 200, 340,
               fill=PAPER, width=int(L(14)))
    hr = L(22)
    ld.ellipse([rcx - hr, rcy - hr, rcx + hr, rcy + hr], fill=(12, 8, 6))

    # Title strip: cream card with red band, like the album cards.
    sx0, sx1 = cx - L(330), cx + L(330)
    sy0, sy1 = Y(1235), Y(1405)
    sm = mask()
    ImageDraw.Draw(sm).rounded_rectangle([sx0, sy0, sx1, sy1], radius=L(18), fill=255)
    paste(img, solid(PAPER), sm)
    bm = mask()
    ImageDraw.Draw(bm).rectangle([sx0, sy0, sx1, sy0 + L(52)], fill=255)
    paste(img, solid(BAND), ImageChops.multiply(bm, sm))
    if detail:
        dd = ImageDraw.Draw(img)
        for i, frac in enumerate((0.78, 0.55)):
            yy = sy0 + L(86) + i * L(44)
            dd.rounded_rectangle([sx0 + L(40), yy, sx0 + L(40) + (sx1 - sx0 - L(80)) * frac, yy + L(18)],
                                 radius=L(9), fill=(200, 184, 150))

    # Chrome grille.
    gx0, gx1 = cx - L(400), cx + L(400)
    gy0, gy1 = Y(1460), Y(1700)
    gm = mask()
    ImageDraw.Draw(gm).rounded_rectangle([gx0, gy0, gx1, gy1], radius=L(40), fill=255)
    paste(img, solid((24, 14, 11)), gm)
    bars = mask()
    bd = ImageDraw.Draw(bars)
    n = 9 if detail else 5
    pitch = (gx1 - gx0 - L(60)) / n
    for i in range(n):
        bx = gx0 + L(30) + i * pitch + pitch * 0.18
        bd.rounded_rectangle([bx, gy0 + L(28), bx + pitch * 0.64, gy1 - L(28)], radius=pitch * 0.3, fill=255)
    paste(img, hgrad((W, W), [(0, CHROME_DK), (0.45, CHROME), (0.55, (255, 255, 255)), (1, CHROME_DK)]),
          ImageChops.multiply(bars, gm))

    # Chrome plinth.
    pm = mask()
    ImageDraw.Draw(pm).rounded_rectangle([cx - half - L(30), Y(1760), cx + half + L(30), Y(1860)],
                                         radius=L(40), fill=255)
    paste(img, boxgrad((0, Y(1760), 0, Y(1860)), (255, 255, 255), CHROME_DK), pm)


def background(img, rounded=True):
    """Squircle-ish rounded tile with a dark radial glow."""
    bg = Image.new("RGB", (W, W), CABINET)
    rg = mask()
    ImageDraw.Draw(rg).ellipse([W * 0.05, W * 0.0, W * 0.95, W * 0.9], fill=255)
    rg = rg.filter(ImageFilter.GaussianBlur(W * 0.12))
    bg.paste(solid((70, 34, 22)), (0, 0), rg)
    if rounded:
        tm = mask()
        ImageDraw.Draw(tm).rounded_rectangle([0, 0, W - 1, W - 1], radius=int(W * 0.22), fill=255)
    else:
        tm = Image.new("L", (W, W), 255)
    img.paste(bg, (0, 0), tm)
    return tm


def render(kind):
    """kind: 'tile' (rounded bg), 'full' (square bg), 'fg' (transparent, adaptive),
    'mono' (white silhouette), plus a 'small' simplified tile."""
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    if kind in ("tile", "small"):
        background(img)
        draw_jukebox(img, 0.84, detail=(kind == "tile"))
        tm = mask()
        ImageDraw.Draw(tm).rounded_rectangle([0, 0, W - 1, W - 1], radius=int(W * 0.22), fill=255)
        img.putalpha(tm)
    elif kind == "full":  # maskable / full-bleed
        background(img, rounded=False)
        draw_jukebox(img, 0.66)
    elif kind == "fg":  # adaptive foreground: keep inside the 66/108 safe zone
        draw_jukebox(img, 0.64)
    elif kind == "mono":  # themed icon: keep the bright parts (neon, label, strip, chrome)
        tmp = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        draw_jukebox(tmp, 0.64)
        a = tmp.getchannel("A").point(lambda v: 255 if v > 200 else 0)
        bright = tmp.convert("L").point(lambda v: 255 if v > 78 else 0)
        m = ImageChops.multiply(a, bright)
        # the black record vanishes in one colour: draw it as a ring + label
        sc, rcy, rr = 0.64, W / 2 + (800 - 1024) * 0.64, 340 * 0.64
        md = ImageDraw.Draw(m)
        md.ellipse([W / 2 - rr, rcy - rr, W / 2 + rr, rcy + rr], fill=0, outline=255, width=int(30 * sc))
        lr = rr * 0.36
        md.ellipse([W / 2 - lr, rcy - lr, W / 2 + lr, rcy + lr], fill=255)
        hr = 22 * sc
        md.ellipse([W / 2 - hr, rcy - hr, W / 2 + hr, rcy + hr], fill=0)
        img = Image.new("RGBA", (W, W), (255, 255, 255, 0))
        img.putalpha(m.filter(ImageFilter.GaussianBlur(2)))
    return img


def save(img, rel, size):
    path = os.path.join(ROOT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path, optimize=True)
    print(f"{rel} ({size})")


def main():
    tile, small, full, fg, mono = (render(k) for k in ("tile", "small", "full", "fg", "mono"))

    save(tile, "assets/icon/dukeboxarr-1024.png", 1024)
    save(tile, "linux/packaging/dukeboxarr.png", 256)

    # Windows .ico: detailed art for big sizes, simplified for tiny ones.
    big = tile.resize((256, 256), Image.LANCZOS)
    frames = [small.resize((s, s), Image.LANCZOS) for s in (16, 24, 32, 48)]
    frames += [tile.resize((s, s), Image.LANCZOS) for s in (64, 128)]
    ico = os.path.join(ROOT, "windows/runner/resources/app_icon.ico")
    big.save(ico, format="ICO", sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)],
             append_images=frames)
    print("windows/runner/resources/app_icon.ico")

    save(small, "web/favicon.png", 32)
    save(tile, "web/icons/Icon-192.png", 192)
    save(tile, "web/icons/Icon-512.png", 512)
    save(full, "web/icons/Icon-maskable-192.png", 192)
    save(full, "web/icons/Icon-maskable-512.png", 512)

    for s in (16, 32, 64, 128, 256, 512, 1024):
        save(small if s <= 32 else tile, f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{s}.png", s)

    res = "android/app/src/main/res"
    for name, legacy in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        save(tile, f"{res}/mipmap-{name}/ic_launcher.png", legacy)
        fgsize = legacy * 108 // 48
        save(fg, f"{res}/mipmap-{name}/ic_launcher_foreground.png", fgsize)
        save(mono, f"{res}/mipmap-{name}/ic_launcher_monochrome.png", fgsize)
    os.makedirs(os.path.join(ROOT, res, "mipmap-anydpi-v26"), exist_ok=True)
    with open(os.path.join(ROOT, res, "mipmap-anydpi-v26/ic_launcher.xml"), "w", newline="\n") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                '    <background android:drawable="@color/ic_launcher_background"/>\n'
                '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>\n'
                '</adaptive-icon>\n')
    with open(os.path.join(ROOT, res, "values/ic_launcher_background.xml"), "w", newline="\n") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                '    <color name="ic_launcher_background">#2A1712</color>\n</resources>\n')
    print("android adaptive icon xml")


if __name__ == "__main__":
    main()
