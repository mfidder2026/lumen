#!/usr/bin/env python3
"""c64omzet.py — RGB-beeld naar multicolor-bitmap zoals een C64-tekenaar het zou schilderen.
Per vakje van 4x8 (dikke) beeldpunten: zwart ($d021) + drie eigen kleuren (twee in het scherm-RAM, één in
het kleur-RAM). Elk gebied krijgt een 'ladder' van verwante C64-kleuren; de helderheid bepaalt de plek op
die ladder, die wordt randbewarend gladgestreken tot vlakke banden, en alleen op de overgang tussen twee
treden komt een raster. Zie schilder_omzetten.
    bitmap, scherm, kleur, achter, index = schilder_omzetten(rgb, ladders, mat=..., ...)
    rgb: (184, 320, 3) sRGB 0..255; achter is altijd 0 (zwart); index = (184, 160) paletnummers
"""
import itertools
import math
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
import c64beeld as cb  # noqa: E402

def voorbewerk(L, contrast, kleur, licht, glad):
    """in Lab: contrast op de helderheid, verzadiging op a/b, licht afvlakken tegen renderruis"""
    L = L.copy()
    if glad > 0:
        p = np.pad(L, ((1, 1), (1, 1), (0, 0)), mode="edge")
        buren = sum(p[dy:dy + L.shape[0], dx:dx + L.shape[1]] for dy in range(3) for dx in range(3)) / 9.0
        L = L * (1 - glad) + buren * glad
    L[..., 0] = np.clip((L[..., 0] - 50) * contrast + 50 + licht, 0, 100)
    L[..., 1:] *= kleur
    return L


# ================================================================ ladders: zoals een tekenaar met het palet werkt
# Een ladder is een rij C64-kleuren van donker naar licht met verwante tint. Elk gebied van het beeld krijgt
# één ladder (gekozen op tint, ruimtelijk gladgestreken); de helderheid bepaalt de plek op de ladder en het
# Bayer-raster mengt alleen twee buren op die ladder. Zo blijven verlopen schoon en rustig.
# Een trede is een kleur, of (kleur, helderheid): de helderheid waarop die kleur 'zuiver' valt. Zo kan een
# donkergroen gras toch groen worden, al is het C64-groen veel lichter dan echt gras.
LADDERS = {
    "violet": [0, 6, 4, 10, 15, 1],
    "avond": [0, 6, 4, 10, 7, 1],
    "blauw": [0, 6, 14, 3, 1],
    "nachtblauw": [0, 6, 4, 14, 15, 1],
    "warm": [0, 9, 2, 8, 10, 7, 1],
    "vuur": [0, 9, 2, 8, 7, 1],
    "lava": [0, 2, 8, 7, 1],
    "rood": [0, 9, 2, 10, 15, 1],
    "grijs": [0, 11, 12, 15, 1],
    "groen": [0, (11, 24), (5, 54), (13, 80), (1, 100)],
    "gras": [0, (9, 18), (11, 30), (5, 56), (13, 80), (7, 92), (1, 100)],
    "paars": [0, 4, 10, 15, 1],
    "aarde": [0, 9, 11, 8, 12, 15, 1],
    "zee": [0, 6, 11, 14, 3, 1],
    "ijs": [0, 6, 14, 15, 3, 1],
    "woestijn": [0, 9, 8, 10, 7, 1],
    "bos": [0, (5, 52), (13, 82), (1, 100)],
    "gloed": [0, 9, 2, 8, 10, 7],
}
PAL_L = cb.PAL[:, 0]


def ladder(naam):
    """-> (kleuren, helderheden)"""
    lad = LADDERS[naam] if isinstance(naam, str) else naam
    kl = [t[0] if isinstance(t, tuple) else t for t in lad]
    ll = np.array([t[1] if isinstance(t, tuple) else PAL_L[t] for t in lad], dtype=np.float32)
    return kl, ll


def _vak(a):
    """(184,160,...) -> (23*40, 32, ...)"""
    return a.reshape(23, 8, 40, 4, *a.shape[2:]).transpose(0, 2, 1, 3, *range(4, a.ndim + 2)).reshape(920, 32, *a.shape[2:])


def _box(a, r):
    if r <= 0:
        return a
    p = np.pad(a, ((r, r), (r, r)), mode="edge")
    c = p.cumsum(0).cumsum(1)
    c = np.pad(c, ((1, 0), (1, 0)))
    k = 2 * r + 1
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


# ================================================================ schilderen: vlakke banden, raster alleen op de overgang
# Wat een C64-tekenaar anders doet dan een omzetter: hij zet vlakke kleurbanden neer en rastert alleen
# waar twee banden elkaar raken; losse puntjes laat hij weg (behalve sterren en lampjes, die zet hij bewust);
# voorgrondvormen krijgen een donkere rand. Dit volgt dat: plek op de ladder -> randbewarend gladstrijken
# binnen hetzelfde gebied -> banden met een smalle rasterzone -> spikkels weg -> accenten en randen erop.
PATROON = {
    "dam": lambda yy, xx: np.where((yy + xx) % 2 == 0, 0.0, 1.0),               # dambord
    "lijn": lambda yy, xx: np.where(yy % 2 == 0, 0.0, 1.0),                      # om de lijn (PAL mengt die)
    "fijn": lambda yy, xx: (np.array([[0, 2], [3, 1]])[yy % 2, xx % 2] + 0.5) / 4,  # 25/50/75 %
}


def _schuif(a, dy, dx, r):
    """a met rand r opgevuld (np.pad edge) -> venster verschoven over (dy, dx)"""
    H, W = a.shape[0] - 2 * r, a.shape[1] - 2 * r
    return a[r + dy:r + dy + H, r + dx:r + dx + W]


def _bilateraal(pos, label, r, sigma, keer=1, ry=None):
    """randbewarend gladstrijken van de ladderplek, alleen tussen beeldpunten met hetzelfde label.
    Een multicolor-punt is twee keer zo breed als hoog: horizontaal telt de afstand dubbel.
    ry: eigen verticale straal (0 = alleen horizontaal: strepen, zoals water)."""
    ry = r if ry is None else ry
    rx = r
    R = max(rx, ry)
    lp = np.pad(label, R, mode="edge")
    for _ in range(keer):
        pp = np.pad(pos, R, mode="edge")
        som = np.zeros_like(pos)
        tot = np.zeros_like(pos)
        for dy in range(-ry, ry + 1):
            for dx in range(-rx, rx + 1):
                if ry == r:
                    ruimte = math.exp(-(dy * dy + 4 * dx * dx) / (2.0 * r * r))
                else:
                    ruimte = math.exp(-(4 * dx * dx) / (2.0 * r * r)) * math.exp(-(dy * dy) / (2.0 * max(ry, 0.5) ** 2))
                q = _schuif(pp, dy, dx, R)
                w = (_schuif(lp, dy, dx, R) == label) * np.exp(-((q - pos) / sigma) ** 2) * ruimte
                som += w * q
                tot += w
        pos = som / np.maximum(tot, 1e-9)
    return pos


def _ontspikkel(idx, keer=2):
    """een los punt (geen buur van dezelfde kleur, ook in 5x5 hoogstens één) wordt de meest voorkomende kleur
    om hem heen. Een dambord (schuine buren gelijk) en een 25 %-raster (punten op afstand 2) blijven staan."""
    for _ in range(keer):
        ind = np.stack([(idx == c).astype(np.float64) for c in range(16)])
        s3 = np.stack([_box(ind[c], 1) * 9 for c in range(16)]) - ind
        s5 = np.stack([_box(ind[c], 2) * 25 for c in range(16)]) - ind
        eigen3 = np.take_along_axis(s3, idx[None], 0)[0]
        eigen5 = np.take_along_axis(s5, idx[None], 0)[0]
        los = (eigen3 < 0.5) & (eigen5 < 1.5)
        s3[idx[None] == np.arange(16)[:, None, None]] = -1
        idx = np.where(los, s3.argmax(0), idx)
    return idx


def schilder_omzetten(rgb, ladders, mat=None, diepte=None, per_mat=None, licht_per=None, bias=None,
                      contrast=1.1, kleur=1.2, licht=0.0, gamma=1.0, wl=0.25, straal=1,
                      zacht=2, sigma=0.45, keer=2, meng=0.34, patroon="dam", patroon_per=None,
                      spikkels=2, punten=None, punt_mat=None, omlijn=(), silhouet=(), silhouet_kleur=0,
                      silhouet_sprong=0.25, vast=None, zacht_per=None):
    """rgb (184,320,3) -> bitmap, scherm, kleur, 0, index (184,160)
    ladders / per_mat / licht_per / bias / gamma: zoals ladder_omzetten.
    zacht, sigma, keer: straal, toegestaan verschil (in treden) en aantal rondes van het gladstrijken.
    meng: breedte van de rasterzone tussen twee treden (0 = harde banden, 1 = overal raster).
    patroon: 'dam', 'lijn' of 'fijn'; patroon_per = {materiaal: patroon}.
    spikkels: rondes 'losse punten weg'. punten: drempel in L* — beeldpunten zoveel lichter dan hun omgeving
    (sterren, ramen, lampjes) komen er na het gladstrijken los weer op, in hun eigen dichtstbijzijnde kleur;
    punt_mat beperkt dat tot die materialen.
    omlijn: materialen met een zwarte rand er buiten om (logo). silhouet: materialen die een donkere rand
    krijgen waar ze voor iets verders staan (sprong in diepte > silhouet_sprong * eigen afstand).
    vast: (184,160) paletnummers of -1: zo staat het er hoe dan ook (met de hand gezette punten).
    zacht_per: {materiaal: dict(zacht=, sigma=, keer=, ry=)} eigen gladstrijken (ry=0: alleen horizontaal)."""
    H, W2, _ = rgb.shape
    assert H == 184 and W2 == 320
    mc = (rgb[:, 0::2].astype(np.float32) + rgb[:, 1::2]) / 2
    Lruw = cb.lab(mc)
    L = voorbewerk(Lruw, contrast, kleur, licht, 0.0)
    per_mat = {k: ([v] if isinstance(v, str) else list(v)) for k, v in (per_mat or {}).items()}
    namen = list(dict.fromkeys(list(ladders) + [n for v in per_mat.values() for n in v]))
    lads = [ladder(n) for n in namen]
    licht_per = licht_per or {}
    bias = bias or {}
    g = np.array([wl, 1.0, 1.0], dtype=np.float32)
    X = L * g
    kosten = np.empty((len(namen),) + L.shape[:2], dtype=np.float32)
    for li, (kl, _) in enumerate(lads):
        P = cb.PAL[kl] * g
        best = np.full(L.shape[:2], np.inf, dtype=np.float32)
        for a, b in zip(P[:-1], P[1:]):
            ab = b - a
            t = np.clip(((X - a) * ab).sum(-1) / max(float((ab * ab).sum()), 1e-6), 0, 1)
            r = X - a - t[..., None] * ab
            best = np.minimum(best, (r * r).sum(-1))
        kosten[li] = _box(best, straal) + bias.get(namen[li], 0.0)
    m2 = np.zeros(L.shape[:2], dtype=np.int64) if mat is None else np.asarray(mat)[:, 0::2]
    mag = np.zeros_like(kosten, dtype=bool)
    standaard = np.ones(L.shape[:2], dtype=bool)
    for mid, lijst in per_mat.items():
        hier = m2 == mid
        standaard &= ~hier
        for n in lijst:
            mag[namen.index(n)] |= hier
    for n in ladders:
        mag[namen.index(n)] |= standaard
    keus = np.argmin(np.where(mag, kosten, np.inf), 0)
    Lv = L[..., 0]
    if gamma != 1.0:
        Lv = 100.0 * (np.clip(Lv, 0, 100) / 100.0) ** gamma
    # plek op de ladder (zwevend), dan gladstrijken binnen (ladder, materiaal)
    pos = np.zeros(L.shape[:2], dtype=np.float64)
    for li, (kl, ll) in enumerate(lads):
        m = keus == li
        if m.any():
            pos[m] = np.interp(Lv[m] + licht_per.get(namen[li], 0.0), ll, np.arange(len(kl)))
    label = keus * 1000 + m2
    ruw = pos
    if zacht > 0 and keer > 0:
        pos = _bilateraal(ruw, label, zacht, sigma, keer)
    for mid, z in (zacht_per or {}).items():
        hier = m2 == mid
        if hier.any():
            eigen = _bilateraal(ruw, label, z.get("zacht", zacht), z.get("sigma", sigma), z.get("keer", keer),
                                z.get("ry"))
            pos = np.where(hier, eigen, pos)
    yy, xx = np.mgrid[0:184, 0:160]
    patroon_per = patroon_per or {}
    T = PATROON[patroon](yy, xx)
    for mid, pn in patroon_per.items():
        T = np.where(m2 == mid, PATROON[pn](yy, xx), T)
    lo, hi = 0.5 - meng / 2, 0.5 + meng / 2
    drempel = lo + T * (hi - lo) if patroon == "fijn" else np.where(T < 0.5, lo, hi)
    if patroon_per:
        for mid, pn in patroon_per.items():
            Tm = PATROON[pn](yy, xx)
            dm = lo + Tm * (hi - lo) if pn == "fijn" else np.where(Tm < 0.5, lo, hi)
            drempel = np.where(m2 == mid, dm, drempel)
    ideaal = np.zeros(L.shape[:2], dtype=np.int64)
    for li, (kl, ll) in enumerate(lads):
        m = keus == li
        if not m.any():
            continue
        k = np.clip(np.floor(pos[m]).astype(int), 0, len(kl) - 2)
        f = pos[m] - k
        ideaal[m] = np.array(kl)[k + (f > drempel[m])]
    if spikkels:
        ideaal = _ontspikkel(ideaal, spikkels)
    # sterren, ramen, lampjes: lichte punten tegen hun omgeving
    if punten is not None:
        omgeving = _box(Lruw[..., 0], 2)
        licht_punt = (Lruw[..., 0] - omgeving) > punten
        if punt_mat is not None:
            licht_punt &= np.isin(m2, list(punt_mat))
        if licht_punt.any():
            D = ((Lruw[licht_punt][:, None, :] - cb.PAL[None, 1:]) ** 2 * np.array([0.6, 1.0, 1.0])).sum(-1)
            ideaal[licht_punt] = 1 + D.argmin(1)
    # zwarte rand buiten om een logo
    for mid in omlijn:
        binnen = m2 == mid
        rond = np.zeros_like(binnen)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)):
            rond |= np.roll(np.roll(binnen, dy, 0), dx, 1)
        ideaal[rond & ~binnen] = 0
    # donkere rand waar een voorgrondvorm voor iets verders staat
    if silhouet and diepte is not None:
        d = np.asarray(diepte, dtype=np.float64).reshape(184, 320)
        d = np.minimum(d[:, 0::2], d[:, 1::2])
        d = np.where(np.isfinite(d), d, 1e6)
        dp = np.pad(d, 1, mode="edge")
        rand = np.zeros(d.shape, dtype=bool)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            rand |= _schuif(dp, dy, dx, 1) > d * (1 + silhouet_sprong) + 0.3
        doel = rand & (np.isin(m2, list(silhouet)) if silhouet != "alles" else (m2 > 0))
        ideaal[doel] = silhouet_kleur
    if vast is not None:
        ideaal = np.where(vast >= 0, vast, ideaal)
    return _vakken(ideaal)


def _vakken(ideaal):
    """ideaal (184,160) paletnummers -> per vakje hoogstens drie eigen kleuren naast zwart; bytes voor de VIC"""
    D = ((cb.PAL[:, None] - cb.PAL[None]) ** 2 * np.array([1.0, 0.6, 0.6])).sum(-1)   # 16x16
    AFST = np.sqrt(D)                                   # zoals de tabel afstand in src/veld.asm
    iv = _vak(ideaal)
    uit = iv.copy()
    drie = np.zeros((920, 3), dtype=np.int64)
    for v in range(920):
        tel = np.bincount(iv[v], minlength=16)
        tel[0] = 0
        aanw = np.nonzero(tel)[0]
        if len(aanw) <= 3:
            kies = list(aanw)
        else:
            best = None
            for comb in itertools.combinations(aanw, 3):
                toe = [0, *comb]
                fout = (tel[aanw] * D[aanw][:, toe].min(1)).sum()
                if best is None or fout < best[0]:
                    best = (fout, comb)
            kies = list(best[1])
            toe = np.array([0, *kies])
            uit[v] = toe[D[iv[v]][:, toe].argmin(1)]
        # in het kleur-RAM de kleur die het minst opvalt zolang de snijlijn door het vakje loopt: het spel
        # maakt die beeldpunten dan wit of geeft ze de naaste andere kleur van het vakje (zwart of een van de
        # twee uit het scherm-RAM), wat er het dichtst bij ligt (toon_spoor in src/veld.asm). Dus: weinig
        # beeldpunten, en een kleur met wit of een buurkleur vlakbij.
        def kost(k):
            return np.count_nonzero(uit[v] == k) * AFST[k, [1, 0] + [j for j in kies if j != k]].min()
        kies = sorted(kies, key=lambda k: -kost(k))
        while len(kies) < 3:
            kies.append(0)
        drie[v] = kies
    bitmap = bytearray(23 * 320)
    scherm = bytearray(920)
    kleurram = bytearray(920)
    index = np.zeros((184, 160), dtype=np.int64)
    for v in range(920):
        r, c = divmod(v, 40)
        c1, c2, c3 = (int(x) for x in drie[v])
        scherm[v] = (c1 << 4) | c2
        kleurram[v] = c3
        code_van = {0: 0}
        for code, k in ((1, c1), (2, c2), (3, c3)):
            code_van.setdefault(k, code)
        for j in range(32):
            y, x = divmod(j, 4)
            k = int(uit[v, j])
            index[r * 8 + y, c * 4 + x] = k
            bitmap[r * 320 + c * 8 + y] |= code_van[k] << (6 - 2 * x)
    return bytes(bitmap), bytes(scherm), bytes(kleurram), 0, index
