#!/usr/bin/env python3
"""readmebeelden.py — de beelden voor README.md uit de bestanden die het spel zelf laadt.

Pakt titel.lz en l1.prg..l8.prg uit (dezelfde LZ als lz_uitpak in src/scherm.asm) en tekent ze zoals de C64
ze toont: multicolor-bitmap, 23 tekenrijen, achtergrond zwart.

    python3 tools/readmebeelden.py      # docs/beelden/titel.png en docs/beelden/levels.png
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
# het colodore-palet: zo ziet een C64 er op een scherm uit (c64beeld.RGB is het palet van de omzetter)
RGB = [(0x00, 0x00, 0x00), (0xff, 0xff, 0xff), (0x81, 0x33, 0x38), (0x75, 0xce, 0xc8), (0x8e, 0x3c, 0x97),
       (0x56, 0xac, 0x4d), (0x2e, 0x2c, 0x9b), (0xed, 0xf1, 0x71), (0x8e, 0x50, 0x29), (0x55, 0x38, 0x00),
       (0xc4, 0x6c, 0x71), (0x4a, 0x4a, 0x4a), (0x7b, 0x7b, 0x7b), (0xa9, 0xff, 0x9f), (0x70, 0x6d, 0xeb),
       (0xb2, 0xb2, 0xb2)]

RIJEN = 23


def lz(data, p):
    """Eén LZ-stroom vanaf p: (uitvoer, positie erna)."""
    uit = bytearray()
    while True:
        t = data[p]
        p += 1
        if t == 0:
            return uit, p
        if t < 128:
            uit += data[p:p + t]
            p += t
        else:
            afstand = data[p] | data[p + 1] << 8
            p += 2
            for _ in range(t - 128 + 3):
                uit.append(uit[-afstand])


def beeld(pad):
    """Het beeld als RGB-array van 320 x 184 (elk multicolor-punt twee breed)."""
    data = pad.read_bytes()
    p = 2 if pad.suffix == ".prg" else 0
    bitmap, p = lz(data, p)
    scherm, p = lz(data, p)
    kleur, p = lz(data, p)
    codes = np.zeros((RIJEN * 8, 160), dtype=np.uint8)
    for r in range(RIJEN):
        for k in range(40):
            v = r * 40 + k
            keus = [0, scherm[v] >> 4, scherm[v] & 15, kleur[v] & 15]
            for y in range(8):
                b = bitmap[v * 8 + y]
                for x in range(4):
                    codes[r * 8 + y, k * 4 + x] = keus[b >> (6 - 2 * x) & 3]
    rgb = np.array(RGB, dtype=np.uint8)[codes]
    return np.repeat(rgb, 2, axis=1)


def main():
    uit = ROOT / "docs" / "beelden"
    uit.mkdir(parents=True, exist_ok=True)
    titel = beeld(ROOT / "data" / "lumen" / "titel.lz")
    Image.fromarray(titel).resize((640, 368), Image.NEAREST).save(uit / "titel.png", optimize=True)
    rand, breed, hoog = 8, 320, RIJEN * 8
    blad = np.full((2 * hoog + 3 * rand, 4 * breed + 5 * rand, 3), 16, dtype=np.uint8)
    for n in range(8):
        y, x = divmod(n, 4)
        b = beeld(ROOT / "data" / "lumen" / f"l{n + 1}.prg")
        blad[rand + y * (hoog + rand):rand + y * (hoog + rand) + hoog,
             rand + x * (breed + rand):rand + x * (breed + rand) + breed] = b
    Image.fromarray(blad).save(uit / "levels.png", optimize=True)
    print("klaar:", uit / "titel.png", uit / "levels.png")


if __name__ == "__main__":
    main()
