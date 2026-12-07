#!/usr/bin/env python3
"""maakkunst.py — alle beelden en sprites van LUMEN, zelf gemaakt en omgezet naar C64-data.

Niets komt uit een bestaand spel. De beelden zijn eigen 3D-scènes (tools/beelden.py, gerenderd met
tools/render3d.py) die tools/c64omzet.py (schilder_omzetten) omzet zoals een C64-tekenaar dat zou doen:
per gebied een 'ladder' van verwante C64-kleuren, vlakke banden met alleen op de overgang een raster,
geen losse spikkels, sterren en lampjes als bewuste punten, donkere randen om voorgrondvormen, en per
vakje van 4x8 beeldpunten zwart + drie eigen kleuren.

Schermmodel van de engine (zie docs/LUMEN.md):
  multicolor bitmap, 23 tekenrijen = 184 lijnen speelveld
  %00 = $d021 = zwart    (onontgonnen gebied: het donker)
  %01 = schermbyte hoog  (kleur 1 van het vakje)
  %10 = schermbyte laag  (kleur 2 van het vakje)
  %11 = kleur-RAM        (kleur 3; de engine maakt die wit zolang de snijlijn door het vakje loopt)

Uitvoer:
  data/lumen/titel.lz      titelbeeld: drie LZ-stromen achter elkaar (bitmap 7360, scherm 920, kleur 920)
  data/lumen/l1.prg .. l8.prg  de levelbeelden voor de schijf: laadadres $5000 + dezelfde drie stromen
  data/lumen/sprites.bin   12 spriteblokken van 64 bytes
  data/lumen/font.bin      het eigen font, schermcodes $00-$3f (tools/lettertype.py)
  build/lumen/beeldNN.png  hoe het op de C64 staat (2x vergroot); bronNN.png = de render ervoor
  build/lumen/overzicht.png

Gebruik:  python3 tools/maakkunst.py            alles (ongeveer een minuut)
          python3 tools/maakkunst.py kust molen  alleen deze scènes opnieuw (de rest blijft staan)
          python3 tools/maakkunst.py sprites     alleen sprites en font
"""
import math
import sys
import time
import warnings
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))
import c64beeld as cb  # noqa: E402  (palet + Lab-afstanden)
import beelden  # noqa: E402
import c64omzet  # noqa: E402
import lettertype  # noqa: E402

W, H = 320, 184           # speelveld in hires-beeldpunten
MW = W // 2               # multicolor-breedte
UIT = ROOT / "data" / "lumen"
VOORBEELD = ROOT / "build" / "lumen"
LAADBUF = 0x5000          # = LAADBUF in src/kaart.asm
LAADMAX = 0x7a00 - LAADBUF

ZWART, WIT, ROOD, CYAAN, PAARS, GROEN, BLAUW, GEEL = range(8)
ORANJE, BRUIN, ROZE, DGRIJS, GRIJS, LGROEN, LBLAUW, LGRIJS = range(8, 16)

# volgorde = beeldnummer: 0 = titel, 1..8 = level 1..8
VOLGORDE = ["titel", "kust", "molen", "onderwater", "nachtstad", "canyon", "bergmeer", "vulkaan", "planeet"]

# ---------------------------------------------------------------- compressie
def lz(data):
    """Eigen LZ-variant (decoder: lz_uitpak in src/scherm.asm).
    tokenbyte t: 0 = einde; 1..127 = zoveel letterlijke bytes volgen;
    128..255 = kopie van (t-128)+3 bytes van 'afstand' terug, afstand volgt als 2 bytes (laag, hoog)."""
    out = bytearray()
    lits = bytearray()
    tabel = {}
    n = len(data)
    i = 0

    def spoel():
        nonlocal lits
        while lits:
            stuk = lits[:127]
            out.append(len(stuk))
            out.extend(stuk)
            lits = lits[127:]

    def registreer(p):
        if p + 3 <= n:
            tabel.setdefault(data[p:p + 3], []).append(p)

    while i < n:
        beste, afst = 0, 0
        if i + 3 <= n:
            for j in reversed(tabel.get(data[i:i + 3], [])[-200:]):
                l = 3
                while i + l < n and l < 130 and data[j + l] == data[i + l]:
                    l += 1
                if l > beste:
                    beste, afst = l, i - j
                    if l == 130:
                        break
        if beste >= 4 or (beste == 3 and not lits):
            spoel()
            out.append(128 + beste - 3)
            out.extend(afst.to_bytes(2, "little"))
            for k in range(i, i + beste):
                registreer(k)
            i += beste
        else:
            lits.append(data[i])
            registreer(i)
            i += 1
            if len(lits) == 127:
                spoel()
    spoel()
    out.append(0)
    return bytes(out)


def unlz(comp):
    out = bytearray()
    i = 0
    while comp[i]:
        t = comp[i]
        i += 1
        if t < 128:
            out.extend(comp[i:i + t])
            i += t
        else:
            l = t - 128 + 3
            afst = comp[i] | comp[i + 1] << 8
            i += 2
            for _ in range(l):
                out.append(out[-afst])
    return bytes(out)


# ---------------------------------------------------------------- sprites
def hires_sprite(rijen):
    """rijen: strings met X en ., max 24 breed, max 21 hoog -> 64 bytes"""
    b = bytearray(64)
    for r, rij in enumerate(rijen):
        for c, ch in enumerate(rij):
            if ch == "X":
                b[r * 3 + c // 8] |= 0x80 >> (c % 8)
    return bytes(b)


def mc_sprite(rijen):
    """rijen: 12 tekens per rij; . = doorzichtig, a = $d025, b = eigen kleur, c = $d026"""
    code = {".": 0, "a": 1, "b": 2, "c": 3}
    b = bytearray(64)
    for r, rij in enumerate(rijen):
        for c, ch in enumerate(rij):
            b[r * 3 + c // 4] |= code[ch] << (6 - 2 * (c % 4))
    return bytes(b)


def kern(fase):
    """De 'kern': een stekelige bol met één oog, 12x21 multicolor (wordt 2x2 vergroot)."""
    rijen = []
    for r in range(21):
        rij = ""
        for c in range(12):
            x = (c + 0.5 - 6) / 6.0
            y = (r + 0.5 - 10.5) / 10.5
            d = math.hypot(x, y)
            hoek = (math.degrees(math.atan2(y, x)) + 360 + fase * 22.5) % 45
            stekel = d < 1.0 and (hoek < 9 or hoek > 36) and d > 0.7
            oog = math.hypot(x / 0.42, (y + 0.02 * fase) / 0.34) < 1
            pupil = math.hypot((x - 0.06 * (1 - 2 * fase)) / 0.17, y / 0.2) < 1
            if pupil:
                ch = "."
            elif oog:
                ch = "c"
            elif d < 0.62:
                ch = "b"
            elif d < 0.74 or stekel:
                ch = "a"
            else:
                ch = "."
            rij += ch
        rijen.append(rij)
    return mc_sprite(rijen)


def sprites():
    speler = hires_sprite(["...X...", "..XXX..", ".XX.XX.", "XX...XX", ".XX.XX.", "..XXX..", "...X..."])
    speler2 = hires_sprite(["...X...", "..X.X..", ".X.X.X.", "X.XXX.X", ".X.X.X.", "..X.X..", "...X..."])
    vonk_a = hires_sprite(["...XX...", "...XX...", "..XXXX..", "XXX..XXX", "XXX..XXX", "..XXXX..", "...XX...", "...XX..."])
    vonk_b = hires_sprite(["X......X", ".XX..XX.", ".XXXXXX.", "..X..X..", "..X..X..", ".XXXXXX.", ".XX..XX.", "X......X"])
    lont_a = hires_sprite(["...X...", ".X.X.X.", "..XXX..", "XXXXXXX", "..XXX..", ".X.X.X.", "...X..."])
    lont_b = hires_sprite([".......", "X..X..X", "..XXX..", ".XXXXX.", "..XXX..", "X..X..X", "......."])
    # de jager (src/jager.asm): een ster die draait, in knipperende kleuren
    jager_a = hires_sprite(["...X...", "...X...", "..XXX..", "XXX.XXX", "..XXX..", "...X...", "...X..."])
    jager_b = hires_sprite(["X.....X", ".X...X.", "..XXX..", "..X.X..", "..XXX..", ".X...X.", "X.....X"])
    # het prisma (src/prisma.asm): een geslepen steen, 11x11, midden op (5, 5); de tweede vorm schittert
    prisma_a = hires_sprite([".....X.....", "....XXX....", "...XX.XX...", "..XX.X.XX..", ".XX.XXX.XX.",
                             "XX.XXXXX.XX", ".XX.XXX.XX.", "..XX.X.XX..", "...XX.XX...", "....XXX....",
                             ".....X....."])
    prisma_b = hires_sprite([".....X.....", "....X.X....", "...X.X.X...", "..X.XXX.X..", ".X.XX.XX.X.",
                             "X.XX.X.XX.X", ".X.XX.XX.X.", "..X.XXX.X..", "...X.X.X...", "....X.X....",
                             ".....X....."])
    return [speler, kern(0), kern(1), vonk_a, vonk_b, lont_a, lont_b, speler2, jager_a, jager_b,
            prisma_a, prisma_b]


# ---------------------------------------------------------------- hoofdprogramma
def voorbeeld(index, pad):
    Image.fromarray(cb.RGB[index].astype(np.uint8)).resize((MW * 4, H * 2), Image.NEAREST).save(pad)


def maak_beeld(n, naam):
    t0 = time.time()
    img, mat, omzet = beelden.SCENES[naam]()
    bm, sc, kl, _, index = c64omzet.schilder_omzetten(img, mat=mat, **omzet)
    stromen = [lz(x) for x in (bm, sc, kl)]
    for z, x in zip(stromen, (bm, sc, kl)):
        assert unlz(z) == x, "LZ klopt niet"
    data = b"".join(stromen)
    if n == 0:
        (UIT / "titel.lz").write_bytes(data)
    else:
        assert len(data) <= LAADMAX, f"{naam}: {len(data)} bytes past niet in de laadbuffer"
        (UIT / f"l{n}.prg").write_bytes(LAADBUF.to_bytes(2, "little") + data)
    Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).resize((W * 2, H * 2), Image.BILINEAR).save(
        VOORBEELD / f"bron{n:02d}.png")
    voorbeeld(index, VOORBEELD / f"beeld{n:02d}.png")
    np.save(VOORBEELD / f"index{n:02d}.npy", index)
    print(f"beeld {n} ({naam:10s}) {time.time() - t0:4.1f} s  bitmap {len(stromen[0])}  scherm {len(stromen[1])}"
          f"  kleur {len(stromen[2])}  = {len(data)} bytes", flush=True)


def main():
    # numpy met Apple Accelerate meldt bij matmul soms valse deling-door-nul-waarschuwingen
    warnings.filterwarnings("ignore", message=".*encountered in matmul")
    UIT.mkdir(parents=True, exist_ok=True)
    VOORBEELD.mkdir(parents=True, exist_ok=True)
    keus = sys.argv[1:] or VOLGORDE
    if keus == ["sprites"]:                    # alleen sprites en font, de beelden blijven staan
        keus = []
    for naam in keus:
        if naam not in VOLGORDE:
            sys.exit(f"onbekende scène {naam}; kies uit {' '.join(VOLGORDE)}")
    for n, naam in enumerate(VOLGORDE):
        if naam in keus:
            maak_beeld(n, naam)
    # overzichtsplaat 3x3
    plaat = Image.new("RGB", (MW * 2 * 3 + 8, H * 3 + 8), (40, 40, 40))
    for n in range(len(VOLGORDE)):
        pad = VOORBEELD / f"index{n:02d}.npy"
        if not pad.exists():
            continue
        rgb = Image.fromarray(cb.RGB[np.load(pad)].astype(np.uint8)).resize((MW * 2, H), Image.NEAREST)
        plaat.paste(rgb, ((n % 3) * (MW * 2 + 4), (n // 3) * (H + 4)))
    plaat.save(VOORBEELD / "overzicht.png")
    data = b"".join(sprites())
    (UIT / "sprites.bin").write_bytes(data)
    print(f"sprites: {len(data) // 64} blokken")
    (UIT / "font.bin").write_bytes(lettertype.font())
    print("font: 64 tekens")


if __name__ == "__main__":
    main()
