#!/usr/bin/env python3
"""beelden.py — de scènes van LUMEN, gerenderd met tools/render3d.py (alles eigen ontwerp).

Elke scène is een functie die een RGB-beeld van 320x184 (sRGB, float) teruggeeft.
"""
import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from render3d import (Wereld, v3, norm, dot, lin, mix, smooth, fbm, ribbel, wolken, _hash,  # noqa: E402
                      sd_bol, sd_doos, sd_cilinder, sd_kegelstomp, sd_ellipsoide, sd_torus, sd_octaeder,
                      draai_y, draai_z, smin, Scene, vlak)

W, H = 320, 184

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import c64beeld as cb  # noqa: E402

ZWART, WIT, ROOD, CYAAN, PAARS, GROEN, BLAUW, GEEL, ORANJE, BRUIN, ROZE, DGRIJS, GRIJS, LGROEN, LBLAUW, LGRIJS = range(16)


def pal(i, f=1.0):
    """een C64-kleur als lineair licht: scènes worden met het palet geschilderd, dan blijft de omzetting schoon"""
    return lin(tuple(int(v) for v in cb.RGB[i])) * f


def palmap(waarde, stops):
    """waarde 0..1 -> lineaire kleur via (positie, C64-kleur[, factor])-stops"""
    w = np.clip(waarde, 0, 1)
    pos = np.array([s[0] for s in stops])
    kl = np.array([pal(s[1], s[2] if len(s) > 2 else 1.0) for s in stops])
    out = np.empty(w.shape + (3,))
    for i in range(3):
        out[..., i] = np.interp(w, pos, kl[:, i])
    return out


def kleurmap(waarde, stops):
    """waarde 0..1 -> lineaire kleur via (positie, sRGB)-stops"""
    w = np.clip(waarde, 0, 1)
    pos = np.array([s[0] for s in stops])
    kl = np.array([lin(s[1]) for s in stops])
    out = np.empty(w.shape + (3,))
    for i in range(3):
        out[..., i] = np.interp(w, pos, kl[:, i])
    return out


def water_normaal(p, schaal=1.0, sterkte=0.12):
    x, z = p[:, 0] * schaal * 0.25, p[:, 2] * schaal * 1.2
    e = 0.05
    h0 = fbm(x, z, 4, 77)
    hx = fbm(x + e, z, 4, 77)
    hz = fbm(x, z + e, 4, 77)
    n = np.stack([-(hx - h0) / e * sterkte * 0.3, np.ones(len(p)), -(hz - h0) / e * sterkte * 2.5], -1)
    return norm(n)


def lege(k):
    return np.zeros((k, 3)), np.zeros((k, 3)), np.zeros(k), np.zeros(k)


def sterren(rd, dicht=0.994, seed=9, fijn=260):
    u = np.floor(np.arctan2(rd[:, 0], rd[:, 2]) * fijn)
    v = np.floor(np.arcsin(np.clip(rd[:, 1], -1, 1)) * fijn)
    h = _hash(u, v, seed)
    return np.clip((h - dicht) / (1 - dicht), 0, 1) * smooth(0.0, 0.08, rd[:, 1])


def hemelbol(rd, richting, straal, D=100.0):
    """bol aan de hemel (maan, planeet): geraakt?, normaal op de bol, afstand"""
    C = richting * D
    R = D * np.sin(straal)
    b = rd @ C
    disc = b * b - (C @ C - R * R)
    raak = (disc > 0) & (b > 0)
    t = b - np.sqrt(np.maximum(disc, 0))
    n = norm(rd * t[:, None] - C)
    return raak, n, t


def sterpunten(img, rd, mat, dicht=0.993, seed=9, fijn=260, donker=70):
    """(184,160) paletnummers of -1: de sterren die in de lucht te zien zijn, als losse punten die de omzetter
    zo laat staan. Helderste wit, de rest lichtgrijs of lichtblauw."""
    rdv = rd.reshape(-1, 3)
    u = np.floor(np.arctan2(rdv[:, 0], rdv[:, 2]) * fijn)
    v = np.floor(np.arcsin(np.clip(rdv[:, 1], -1, 1)) * fijn)
    h = _hash(u, v, seed)
    ster = ((h - dicht) / (1 - dicht)).reshape(H, W)
    helder = img.mean(-1) < donker
    ok = (ster > 0) & (mat == 0)
    s2 = np.maximum(np.where(ok, ster, 0)[:, 0::2], np.where(ok, ster, 0)[:, 1::2])
    stil = helder[:, 0::2] & helder[:, 1::2]
    uit = np.full((H, W // 2), -1, dtype=np.int64)
    uit[(s2 > 0.05) & stil] = LGRIJS
    uit[(s2 > 0.45) & stil] = LBLAUW
    uit[(s2 > 0.7) & stil] = WIT
    return uit


def splits_groen(img, mat, mid, nieuw):
    """beeldpunten van materiaal mid die in de render groen zijn (gras op een rots) krijgen materiaal nieuw,
    zodat de omzetter ze een eigen ladder kan geven; 3x3-meerderheid tegen rafels"""
    r, g, b = img[..., 0], img[..., 1], img[..., 2]
    groen = (mat == mid) & (g > r * 1.02) & (g > b * 1.05)
    p = np.pad(groen.astype(np.int32), 1, mode="edge")
    tel = sum(p[dy:dy + groen.shape[0], dx:dx + groen.shape[1]] for dy in range(3) for dx in range(3))
    mat = mat.copy()
    mat[(mat == mid) & (tel >= 5)] = nieuw
    return mat


def terrein_sdf(p, h, k=0.5):
    return (p[:, 1] - h) * k


# ================================================================ 1. kust met vuurtoren
class Kust(Wereld):
    zon = norm(v3(-0.75, 0.42, -0.5))
    zonkleur = lin((255, 235, 200)) * 2.2
    hemelamb = lin((120, 150, 210)) * 0.5
    mist = lin((190, 210, 235))
    mist_dicht = 0.004
    belichting = 1.0
    tmax = 300.0
    ontspan = 0.7

    WATER, ROTS, GRAS, TOREN, LAMP, DAK, GALERIJ = range(1, 8)

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        s.voeg(p[:, 1], self.WATER)
        # klif links
        bult = sd_ellipsoide(p, v3(-11.0, -1.5, 30.0), np.array([9.0, 7.5, 10.0]))
        ruw = (fbm(p[:, 0] * 0.45, p[:, 2] * 0.45 + p[:, 1] * 0.6, 4, 3) - 0.5) * 2.2
        klif = np.maximum(bult + ruw, p[:, 1] - 5.6 - 0.4 * fbm(p[:, 0] * 0.3, p[:, 2] * 0.3, 3, 8))
        s.voeg(klif, self.ROTS)
        # rotsen in zee rechts
        for c, r in [((8.0, -0.6, 34.0), (2.6, 2.2, 2.2)), ((11.5, -0.8, 40.0), (1.8, 1.6, 1.6)), ((5.0, -0.5, 26), (1.1, 0.9, 1.0))]:
            d = sd_ellipsoide(p, v3(*c), np.array(r)) + (fbm(p[:, 0] * 1.1, p[:, 2] * 1.1 + p[:, 1], 3, 11) - 0.5) * 0.9
            s.voeg(d, self.ROTS)
        # vuurtoren
        b = v3(-8.6, 5.2, 27.5)
        s.voeg(sd_kegelstomp(p, b + v3(0, 3.6, 0), 1.0, 0.68, 3.6), self.TOREN)
        s.voeg(sd_cilinder(p, b + v3(0, 7.35, 0), 1.05, 0.14), self.GALERIJ)
        s.voeg(sd_cilinder(p, b + v3(0, 8.1, 0), 0.55, 0.62), self.LAMP)
        s.voeg(sd_kegelstomp(p, b + v3(0, 9.15, 0), 0.75, 0.05, 0.45), self.DAK)
        # huisje naast de toren
        s.voeg(sd_doos(p, b + v3(1.9, 0.6, 0.4), [1.2, 0.8, 0.9], 0.05), self.TOREN + 10)
        s.voeg(sd_kegelstomp(p, b + v3(1.9, 1.75, 0.4), 1.35, 0.1, 0.38), self.DAK)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        k = len(p)
        alb = np.zeros((k, 3))
        emi = np.zeros((k, 3))
        glans = np.zeros(k)
        spiegel = np.zeros(k)
        w = m == self.WATER
        if w.any():
            n[w] = water_normaal(p[w], 0.5, 0.07)
            alb[w] = lin((20, 60, 110))
            spiegel[w] = 0.75
            glans[w] = 1.0
        r = m == self.ROTS
        if r.any():
            g = fbm(p[r, 0] * 0.9, p[r, 1] * 0.9 + p[r, 2] * 0.5, 3, 5)
            rots = kleurmap(g, [(0.2, (110, 70, 50)), (0.55, (150, 100, 70)), (0.9, (185, 140, 100))])
            gras = kleurmap(g, [(0.3, (60, 110, 40)), (0.8, (120, 160, 60))])
            boven = smooth(0.55, 0.85, n[r, 1]) * smooth(3.0, 4.5, p[r, 1])
            alb[r] = mix(rots, gras, boven)
        t = (m == self.TOREN)
        if t.any():
            band = (np.floor((p[t, 1] - 5.2) / 1.15) % 2).astype(bool)
            alb[t] = np.where(band[:, None], lin((235, 230, 220)), lin((200, 40, 40)))
            glans[t] = 0.3
        t2 = m == self.TOREN + 10
        if t2.any():
            alb[t2] = lin((225, 215, 195))
        g2 = m == self.GALERIJ
        if g2.any():
            alb[g2] = lin((40, 40, 45))
        lp = m == self.LAMP
        if lp.any():
            alb[lp] = lin((255, 240, 180)) * 0.3
            emi[lp] = lin((255, 240, 170)) * 2.5
        d = m == self.DAK
        if d.any():
            alb[d] = lin((150, 30, 30))
        return alb, emi, glans, spiegel, n

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.2, [(0.0, (215, 230, 245)), (0.15, (140, 185, 235)), (0.45, (70, 120, 215)),
                                (1.0, (25, 45, 140))])
        dek, rand = wolken(rd, seed=4, dicht=0.42, schaal=0.6)
        wk = mix(lin((120, 135, 170)), lin((255, 255, 255)), np.clip(rand * 1.3, 0, 1))
        c = mix(c, wk, dek * 0.95)
        return c

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def kust():
    k = Kust()
    img, rd = k.render(W, H, v3(-3.2, 3.0, 12.0), v3(-5.4, 5.2, 30.0), 58)
    GRAS = 20
    mat = splits_groen(img, k.mat_kaart.reshape(H, W), k.ROTS, GRAS)
    omzet = dict(ladders=["blauw", "ijs", "grijs"], per_mat={k.TOREN: ["rood", "grijs"], k.DAK: "rood", k.ROTS: "woestijn", GRAS: "gras",
                                                            k.GALERIJ: "grijs", k.LAMP: "vuur", k.TOREN + 10: "grijs",
                                                            k.WATER: ["blauw", "ijs"]},
                 zacht_per={k.WATER: dict(zacht=6, ry=0, keer=2, sigma=0.6)}, patroon_per={k.WATER: "lijn"},
                 silhouet=[k.TOREN, k.DAK, k.GALERIJ, k.LAMP, k.TOREN + 10])
    return img, mat, dict(omzet, diepte=k.diepte_kaart)



# ================================================================ 2. molen tussen de bollenvelden
class Molen(Wereld):
    zon = norm(v3(-0.55, 0.6, -0.5))
    zonkleur = lin((255, 240, 215)) * 2.3
    hemelamb = lin((130, 160, 215)) * 0.55
    mist = lin((190, 210, 235))
    mist_dicht = 0.005
    tmax = 260.0
    ontspan = 0.8
    GROND, WATER, ROMP, KAP, WIEK, BOOM, HUIS, DAK, STELLING, AS, VELD = range(1, 12)
    M = v3(8.0, 0.0, 27.0)

    def __init__(self):
        r = norm(v3(0.0, 1.6, 0.0) - self.M)
        self.hoek = np.arctan2(r[0], r[2])
        self.naaf = self.M + v3(0, 10.0, 0) + v3(r[0], 0, r[2]) * 1.9
        rng = np.random.default_rng(5)
        self.bomen = [(x, 0.0, z, rng.uniform(2.0, 3.6)) for x, z in
                      [(-30, 80), (-22, 86), (-14, 78), (-5, 92), (18, 84), (26, 76), (34, 88), (44, 80),
                       (-40, 70), (17, 34), (19.5, 37), (-16, 50), (-19, 47)]]

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        x, z = p[:, 0], p[:, 2]
        kom = smooth(2.2, 1.4, np.abs(x + 3.5))
        h = 0.25 * fbm(x * 0.08, z * 0.08, 3, 2) - 0.9 * kom
        veld = (x > -1.4) & (z > 9) & (z < 70)
        s.voeg(terrein_sdf(p, h, 0.7), np.where(veld, self.VELD, self.GROND))
        s.voeg(p[:, 1] + 0.3, self.WATER)
        M = self.M
        s.voeg(sd_kegelstomp(p, M + v3(0, 4.6, 0), 2.3, 1.35, 4.6), self.ROMP)
        s.voeg(sd_cilinder(p, M + v3(0, 3.2, 0), 3.0, 0.09), self.STELLING)
        s.voeg(sd_ellipsoide(p, M + v3(0, 9.6, 0), np.array([1.7, 1.25, 1.9])), self.KAP)
        q = draai_y(p, self.naaf, -self.hoek)
        s.voeg(sd_cilinder(p, self.naaf, 0.25, 0.25), self.AS)
        for k in range(4):
            a = 0.35 + k * np.pi / 2
            qa = draai_z(q, self.naaf, a)
            s.voeg(sd_doos(qa, self.naaf + v3(0.38, 3.6, 0), [0.42, 3.1, 0.04]), self.WIEK)
            s.voeg(sd_doos(qa, self.naaf + v3(0, 3.4, 0), [0.07, 3.4, 0.07]), self.AS)
        for bx, by, bz, br in self.bomen:
            d = sd_ellipsoide(p, v3(bx, br * 0.9, bz), np.array([br, br * 1.1, br])) + \
                (fbm(p[:, 0] * 0.9, p[:, 1] * 0.9 + p[:, 2] * 0.5, 3, 21) - 0.5) * 1.2
            s.voeg(d, self.BOOM)
        hb = v3(-17.0, 1.4, 44.0)
        s.voeg(sd_doos(p, hb, [3.2, 1.5, 2.4], 0.05), self.HUIS)
        qd = draai_z(p, hb + v3(0, 1.5, 0), np.pi / 4)
        s.voeg(np.maximum(sd_doos(qd, hb + v3(0, 1.5, 0), [2.0, 2.0, 2.6]), -(p[:, 1] - hb[1] - 1.4)), self.DAK)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        g = (m == self.GROND) | (m == self.VELD)
        if g.any():
            x, z = p[g, 0], p[g, 2]
            ruw = fbm(x * 0.7, z * 0.7, 3, 4)
            wei = kleurmap(ruw, [(0.2, (50, 105, 35)), (0.8, (110, 160, 55))])
            rij = np.floor((x + 1.4) / 2.0)
            soort = (rij.astype(int) % 5)
            bloem = np.array([lin((205, 25, 30)), lin((245, 205, 35)), lin((210, 25, 30)), lin((235, 110, 150)),
                              lin((245, 205, 35))])[soort]
            binnen = np.abs(((x + 1.4) / 2.0) % 1.0 - 0.5) < 0.36
            veld = (x > -1.4) & (z > 9) & (z < 70)
            kl = np.where((veld & binnen)[:, None], bloem, np.where(veld[:, None], lin((60, 85, 30)), wei))
            sloot = smooth(2.6, 1.8, np.abs(x + 3.5))
            alb[g] = mix(kl, lin((70, 90, 40)), sloot)
        w = m == self.WATER
        if w.any():
            n[w] = water_normaal(p[w], 1.2, 0.05)
            alb[w] = lin((20, 50, 80))
            spiegel[w] = 0.8
        r = m == self.ROMP
        if r.any():
            alb[r] = kleurmap(fbm(p[r, 0] * 3, p[r, 1] * 6, 3, 6), [(0.2, (55, 50, 48)), (0.8, (95, 88, 80))])
            onder = p[r, 1] < 3.2
            alb[r] = np.where(onder[:, None], lin((140, 60, 45)), alb[r])
        for mm, kleur in ((self.KAP, (70, 62, 58)), (self.STELLING, (90, 70, 50)), (self.AS, (120, 30, 25)),
                          (self.HUIS, (215, 200, 170)), (self.DAK, (150, 40, 30))):
            k = m == mm
            if k.any():
                alb[k] = lin(kleur)
        wk = m == self.WIEK
        if wk.any():
            q = draai_y(p[wk], self.naaf, -self.hoek)
            rooster = ((np.abs((q[:, 0] * 2.4) % 1.0 - 0.5) > 0.34) | (np.abs((q[:, 1] * 2.0) % 1.0 - 0.5) > 0.36))
            alb[wk] = np.where(rooster[:, None], lin((235, 230, 220)), lin((60, 45, 35)))
        b = m == self.BOOM
        if b.any():
            alb[b] = kleurmap(fbm(p[b, 0] * 1.5, p[b, 1] * 1.5 + p[b, 2], 3, 8), [(0.2, (30, 70, 25)), (0.8, (80, 130, 40))])
        return alb, emi, glans, spiegel, n

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.2, [(0.0, (205, 225, 245)), (0.15, (130, 180, 235)), (0.5, (70, 115, 220)), (1.0, (45, 70, 205))])
        dek, rand = wolken(rd, seed=12, dicht=0.5, schaal=0.5)
        wk = mix(lin((130, 145, 175)), lin((255, 255, 255)), np.clip(rand * 1.4, 0, 1))
        return mix(c, wk, dek * 0.97)

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def molen():
    k = Molen()
    img, rd = k.render(W, H, v3(0.0, 1.6, 0.0), v3(1.5, 4.5, 30.0), 60)
    omzet = dict(ladders=["blauw", "ijs", "grijs"],
                 per_mat={k.ROMP: "grijs", k.KAP: "grijs", k.WIEK: "grijs", k.STELLING: "aarde", k.AS: "rood",
                          k.BOOM: "groen", k.HUIS: "aarde", k.DAK: "rood", k.GROND: "gras", k.WATER: "blauw",
                          k.VELD: ["rood", "vuur", "gras"]},
                 zacht_per={k.WATER: dict(zacht=5, ry=0, keer=2, sigma=0.6)}, patroon_per={k.WATER: "lijn"},
                 silhouet=[k.ROMP, k.KAP, k.WIEK, k.STELLING, k.HUIS, k.DAK, k.BOOM])
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)


# ================================================================ 3. onder water
class Onderwater(Wereld):
    zon = norm(v3(0.25, 1.0, 0.35))
    zonkleur = lin((210, 245, 255)) * 2.6
    hemelamb = lin((110, 160, 240)) * 1.3
    mist = lin((40, 60, 200))
    mist_dicht = 0.013
    tmax = 90.0
    ontspan = 0.75
    ZAND, ROTS, BREIN, BUIS, WIER, VIS, WRAK, WAAIER, VIS2 = range(1, 10)

    def __init__(self):
        rng = np.random.default_rng(3)
        self.vissen = [(0.5 + rng.normal(0, 1.8), 4.2 + rng.normal(0, 0.7), 13.0 + rng.normal(0, 1.5), i % 4 == 0)
                       for i in range(12)]
        self.wier = [(-5.2 + rng.normal(0, 0.5), 5.5 + rng.uniform(-1, 1), rng.uniform(0, 6)) for _ in range(4)] + \
                    [(6.0 + rng.normal(0, 0.5), 7.5 + rng.uniform(-1, 1), rng.uniform(0, 6)) for _ in range(3)]
        self.buizen = [(4.6 + rng.normal(0, 0.5), 11.0 + rng.normal(0, 0.5), rng.uniform(0.5, 1.3)) for _ in range(8)]

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        x, z = p[:, 0], p[:, 2]
        h = 0.12 * np.sin(x * 2.2 + 2.5 * fbm(x * 0.3, z * 0.3, 2, 1)) + 1.4 * fbm(x * 0.06, z * 0.06, 3, 7) - 0.7
        s.voeg(terrein_sdf(p, h, 0.6), self.ZAND)
        for c, r in [((-7.5, 0.0, 14.0), (4.5, 3.6, 4.0)), ((7.5, -0.5, 13.0), (3.6, 2.4, 3.0)), ((-14, 0, 32), (6, 6, 5)),
                     ((15, 0, 28), (5, 5, 4))]:
            d = sd_ellipsoide(p, v3(*c), np.array(r)) + (fbm(p[:, 0] * 0.6, p[:, 1] * 0.6 + p[:, 2] * 0.6, 4, 13) - 0.5) * 2.0
            s.voeg(d, self.ROTS)
        for c, r in [((-6.2, 3.4, 12.5), 1.3), ((-3.6, 1.5, 11.5), 0.95), ((8.0, 2.0, 12.0), 1.1), ((2.0, 0.2, 9.0), 0.7)]:
            s.voeg(sd_bol(p, v3(*c), r), self.BREIN)
        for bx, bz, bh in self.buizen:
            s.voeg(sd_cilinder(p, v3(bx, 1.6 + bh, bz), 0.24, bh), self.BUIS)
        for wx, wz, f in self.wier:
            q = p.copy()
            q[:, 0] = q[:, 0] - 0.45 * np.sin(q[:, 1] * 1.3 + f)
            s.voeg(sd_cilinder(q, v3(wx, 2.6, wz), 0.18, 3.0) * 0.7, self.WIER)
        # waaierkoraal: platte schijf rechtop
        q = draai_y(p, v3(-8.5, 5.0, 14.0), 0.4)
        s.voeg(sd_ellipsoide(q, v3(-8.5, 5.0, 14.0), np.array([1.9, 1.8, 0.08])), self.WAAIER)
        # wrak in de verte
        q = draai_z(p, v3(9.0, 2.5, 42.0), 0.35)
        romp = sd_doos(q, v3(9.0, 2.5, 42.0), [7.0, 2.2, 2.2], 0.6)
        s.voeg(np.maximum(romp, -sd_doos(q, v3(9.0, 4.5, 42.0), [6.0, 1.6, 1.6])), self.WRAK)
        s.voeg(sd_cilinder(draai_z(p, v3(7.0, 6.5, 42.0), 0.45), v3(7.0, 6.5, 42.0), 0.25, 5.0), self.WRAK)
        for vx, vy, vz, rood in self.vissen:
            c = v3(vx, vy, vz)
            lijf = sd_ellipsoide(p, c, np.array([0.55, 0.3, 0.12]))
            staart = sd_ellipsoide(p, c + v3(-0.6, 0, 0), np.array([0.18, 0.26, 0.05]))
            s.voeg(np.minimum(lijf, staart), self.VIS2 if rood else self.VIS)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        z = m == self.ZAND
        if z.any():
            kaus = ribbel(p[z, 0] * 0.9, p[z, 2] * 0.9, 2, 31)
            alb[z] = mix(pal(GRIJS, 0.9), pal(WIT), smooth(0.6, 0.85, kaus))
        r = m == self.ROTS
        if r.any():
            alb[r] = mix(pal(DGRIJS, 0.7), pal(GRIJS), smooth(0.35, 0.7, fbm(p[r, 0] * 1.5, p[r, 1] * 1.5 + p[r, 2], 4, 3)))
            boven = smooth(0.3, 0.8, n[r, 1])
            alb[r] = mix(alb[r], pal(PAARS), boven * smooth(0.45, 0.6, fbm(p[r, 0] * 2, p[r, 2] * 2, 2, 5)))
        b = m == self.BREIN
        if b.any():
            gr = np.abs(np.sin(p[b, 0] * 9 + 3 * fbm(p[b, 1] * 2, p[b, 2] * 2, 2, 9))) < 0.4
            alb[b] = np.where(gr[:, None], pal(GEEL), pal(ORANJE))
        for mm, kleur in ((self.BUIS, pal(ROZE)), (self.WIER, pal(GROEN)), (self.WAAIER, pal(PAARS)),
                          (self.WRAK, pal(DGRIJS, 0.6))):
            k = m == mm
            if k.any():
                alb[k] = kleur
        v = m == self.VIS
        if v.any():
            streep = np.abs(np.sin(p[v, 0] * 9)) > 0.75
            alb[v] = np.where(streep[:, None], pal(ZWART), pal(GEEL))
            emi[v] = alb[v] * 0.4
            glans[v] = 0.5
        v2 = m == self.VIS2
        if v2.any():
            streep = np.abs(np.sin(p[v2, 0] * 9)) > 0.75
            alb[v2] = np.where(streep[:, None], pal(WIT), pal(ORANJE))
            emi[v2] = alb[v2] * 0.4
            glans[v2] = 0.5
        return alb, emi, glans, spiegel, n

    def stralen(self, rd):
        u = rd[:, 0] / (rd[:, 1] + 1.6) * 7.0
        return smooth(0.55, 0.9, fbm(u, np.zeros_like(u) + 3.0, 3, 17)) * smooth(-0.3, 0.6, rd[:, 1])

    def hemel(self, rd):
        y = vlak(rd)
        c = palmap(y * 0.5 + 0.5, [(0.3, BLAUW, 0.35), (0.5, BLAUW), (0.62, LBLAUW), (0.78, CYAAN), (0.95, WIT)])
        opp = smooth(0.3, 0.6, y) * smooth(0.45, 0.75, ribbel(rd[:, 0] / np.maximum(y, 0.2) * 1.5,
                                                              rd[:, 2] / np.maximum(y, 0.2) * 1.5, 3, 4))
        return mix(c, pal(WIT), np.clip(opp * 0.8 + self.stralen(rd) * 0.3, 0, 1))

    def mistkleur(self, rd):
        y = vlak(rd)
        c = palmap(y * 0.5 + 0.5, [(0.3, BLAUW, 0.35), (0.5, BLAUW), (0.7, LBLAUW)])
        return mix(c, pal(LBLAUW), self.stralen(rd) * 0.3)


def onderwater():
    k = Onderwater()
    img, rd = k.render(W, H, v3(0.0, 2.8, 0.0), v3(0.0, 3.2, 14.0), 64)
    omzet = dict(ladders=["blauw", "ijs"],
                 per_mat={k.BREIN: "vuur", k.BUIS: "rood", k.WAAIER: "paars", k.WIER: "bos", k.VIS: "vuur",
                          k.VIS2: "vuur", k.WRAK: "blauw", k.ROTS: ["paars", "grijs", "blauw"], k.ZAND: ["grijs", "ijs"]},
                 licht_per={"vuur": 14, "rood": 14, "bos": 10, "paars": 8},
                 zacht_per={k.ZAND: dict(zacht=4, keer=3, sigma=0.8)},
                 silhouet=[k.BREIN, k.VIS, k.VIS2, k.WIER, k.BUIS, k.WAAIER])
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)


# ================================================================ 4. stad bij nacht
class Nachtstad(Wereld):
    zon = norm(v3(0.55, 0.45, 0.7))
    zonkleur = lin((150, 170, 230)) * 1.1
    hemelamb = lin((60, 70, 130)) * 0.7
    mist = lin((30, 35, 70))
    mist_dicht = 0.006
    tmax = 260.0
    ontspan = 0.85
    schaduw_k = 6.0
    WATER, KADE, GEBOUW, BRUG, LAMP, TOREN, KOEPEL = range(1, 8)

    def __init__(self):
        rng = np.random.default_rng(11)
        self.blokken = []
        x = -60.0
        while x < 60:
            b = rng.uniform(2.5, 5.0)
            hgt = rng.uniform(5, 16) * (1.0 + 0.6 * np.exp(-((x + 8) / 18) ** 2))
            zz = 46 + rng.uniform(0, 6)
            self.blokken.append((x + b, hgt, zz, b, rng.uniform(2.5, 4.5)))
            x += 2 * b + rng.uniform(0.2, 1.5)

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        s.voeg(p[:, 1], self.WATER)
        s.voeg(sd_doos(p, v3(0, 0.4, 44.0), [200, 1.2, 3.0]), self.KADE)
        for bx, hgt, bz, bb, bd in self.blokken:
            s.voeg(sd_doos(p, v3(bx, hgt / 2, bz + bd), [bb, hgt / 2, bd]), self.GEBOUW)
        # toren met spits en koepel
        t = v3(-9.0, 0, 52.0)
        s.voeg(sd_doos(p, t + v3(0, 14, 0), [2.6, 14, 2.6]), self.TOREN)
        s.voeg(sd_kegelstomp(p, t + v3(0, 32, 0), 2.2, 0.05, 4.0), self.TOREN)
        s.voeg(sd_bol(p, v3(14.0, 9.0, 56.0), 6.0), self.KOEPEL)
        # brug met bogen
        dek = sd_doos(p, v3(0, 3.4, 26.0), [80, 0.6, 1.4])
        pijlers = sd_doos(p, v3(0, 1.4, 26.0), [80, 1.5, 1.2])
        q = p.copy()
        q[:, 0] = (q[:, 0] + 6.0) % 12.0 - 6.0
        boog = np.hypot(q[:, 0], q[:, 1] - 0.2) - 4.6
        s.voeg(np.minimum(dek, np.maximum(pijlers, -boog)), self.BRUG)
        q2 = p.copy()
        q2[:, 0] = (q2[:, 0] + 3.0) % 6.0 - 3.0
        s.voeg(sd_bol(q2, v3(0, 5.0, 25.2), 0.28), self.LAMP)
        return s.d, s.m

    def ramen(self, p, n):
        langs_x = np.abs(n[:, 2]) > np.abs(n[:, 0])
        u = np.where(langs_x, p[:, 0], p[:, 2]) * 0.85
        v = p[:, 1] * 0.75
        raam = (np.abs(u % 1.0 - 0.5) < 0.3) & (np.abs(v % 1.0 - 0.5) < 0.28)
        aan = _hash(np.floor(u), np.floor(v), 7) > 0.55
        return raam, aan

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        w = m == self.WATER
        if w.any():
            n[w] = water_normaal(p[w], 0.7, 0.03)
            alb[w] = lin((10, 15, 35))
            spiegel[w] = 0.9
        for mm in (self.GEBOUW, self.TOREN):
            g = m == mm
            if g.any():
                raam, aan = self.ramen(p[g], n[g])
                alb[g] = lin((90, 100, 170)) if mm == self.GEBOUW else lin((120, 120, 170))
                emi[g] = np.where((raam & aan)[:, None], lin((255, 220, 90)) * 2.5, 0)
                alb[g] = np.where(raam[:, None], lin((20, 20, 35)), alb[g])
        for mm, kleur in ((self.KADE, (60, 55, 60)), (self.BRUG, (95, 90, 100)), (self.KOEPEL, (60, 120, 110))):
            k = m == mm
            if k.any():
                alb[k] = lin(kleur)
        lp = m == self.LAMP
        if lp.any():
            emi[lp] = lin((255, 230, 150)) * 3
        return alb, emi, glans, spiegel, n

    MAAN = norm(v3(0.38, 0.32, 1.0))

    def hemel(self, rd):
        y = vlak(rd)
        c = palmap(y * 2.0, [(0.0, PAARS, 0.55), (0.08, BLAUW, 0.6), (0.3, BLAUW, 0.25), (0.6, ZWART)])
        z = np.clip(dot(rd, self.MAAN), 0, 1)
        raak, nm, _ = hemelbol(rd, self.MAAN, 0.075)
        if raak.any():
            krater = fbm(nm[raak, 0] * 4, nm[raak, 1] * 4 + nm[raak, 2], 4, 2)
            licht = np.clip(dot(nm[raak], norm(v3(0.9, 0.3, -0.3))), 0, 1) * 0.9 + 0.1
            c[raak] = lin((235, 235, 220)) * (licht * (0.75 + 0.35 * krater))[:, None]
        dek, rand = wolken(rd, seed=21, dicht=0.58, schaal=0.45)
        wk = mix(lin((25, 25, 55)), lin((140, 140, 190)), np.clip(rand * 0.8 + z ** 8, 0, 1))
        return mix(c, wk, dek * 0.85)

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def nachtstad():
    k = Nachtstad()
    img, rd = k.render(W, H, v3(0.0, 1.8, 0.0), v3(0.0, 8.0, 50.0), 62)
    vast = sterpunten(img, rd, k.mat_kaart.reshape(H, W), 0.992)
    omzet = dict(ladders=["nachtblauw", "vuur", "grijs"],
                 per_mat={k.BRUG: "grijs", k.KADE: "grijs", k.LAMP: "vuur", k.KOEPEL: "zee",
                          k.GEBOUW: ["nachtblauw"], k.TOREN: ["nachtblauw"], k.WATER: ["nachtblauw"]},
                 gamma=0.6, punten=22, punt_mat=[k.GEBOUW, k.TOREN, k.WATER, k.LAMP], vast=vast,
                 zacht_per={k.WATER: dict(zacht=5, ry=0, keer=2, sigma=0.6)}, patroon_per={k.WATER: "lijn"})
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)


# ================================================================ 5. canyon in de avondzon
class Canyon(Wereld):
    zon = norm(v3(0.7, 0.3, -0.62))
    zonkleur = lin((255, 175, 110)) * 2.6
    hemelamb = lin((120, 90, 170)) * 0.55
    mist = lin((200, 140, 170))
    mist_dicht = 0.006
    tmax = 300.0
    ontspan = 0.7
    GROND, ROTS, CACTUS, BOOG = range(1, 5)
    TAFELS = [((-17, 0, 40), (8, 15, 6)), ((12, 0, 32), (3.0, 17, 3.0)), ((32, 0, 58), (10, 12, 8)),
              ((-48, 0, 85), (16, 11, 10)), ((60, 0, 100), (18, 9, 12))]

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        x, z = p[:, 0], p[:, 2]
        s.voeg(terrein_sdf(p, 0.6 * fbm(x * 0.07, z * 0.07, 3, 5) - 0.3, 0.7), self.GROND)
        for c, b in self.TAFELS:
            c = v3(*c)
            ero = (fbm(p[:, 0] * 0.35, p[:, 1] * 0.9 + p[:, 2] * 0.35, 4, 9) - 0.5) * 2.2
            d = sd_doos(p, c + v3(0, b[1] / 2, 0), [b[0], b[1] / 2, b[2]], 1.0) + ero
            voet = sd_kegelstomp(p, c + v3(0, b[1] * 0.18, 0), max(b[0], b[2]) * 1.35, max(b[0], b[2]) * 0.9, b[1] * 0.18)
            s.voeg(smin(d, voet + ero * 0.5, 2.0), self.ROTS)
        # natuurlijke boog
        q = p - v3(-1.0, 0.0, 22.0)
        q = np.stack([q[:, 0], q[:, 2], q[:, 1]], -1)
        boog = sd_torus(q, v3(0, 0, 0), 4.6, 1.25) + (fbm(p[:, 0] * 0.8, p[:, 1] * 0.8 + p[:, 2] * 0.5, 3, 4) - 0.5) * 0.8
        s.voeg(boog, self.BOOG)
        for cx, cz, ch in ((5.0, 11.0, 3.4), (-7.0, 15.0, 2.6), (9.0, 19.0, 2.2)):
            c = v3(cx, 0, cz)
            d = sd_cilinder(p, c + v3(0, ch / 2, 0), 0.32, ch / 2) - 0.08
            d = np.minimum(d, sd_cilinder(p, c + v3(0.75, ch * 0.62, 0), 0.22, ch * 0.18) - 0.06)
            d = np.minimum(d, sd_doos(p, c + v3(0.42, ch * 0.42, 0), [0.4, 0.16, 0.16], 0.12))
            d = np.minimum(d, sd_cilinder(p, c + v3(-0.68, ch * 0.7, 0), 0.2, ch * 0.14) - 0.05)
            d = np.minimum(d, sd_doos(p, c + v3(-0.38, ch * 0.55, 0), [0.36, 0.14, 0.14], 0.1))
            s.voeg(d, self.CACTUS)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        g = m == self.GROND
        if g.any():
            alb[g] = kleurmap(fbm(p[g, 0] * 0.5, p[g, 2] * 0.5, 3, 2), [(0.2, (170, 95, 55)), (0.8, (215, 150, 95))])
        for mm in (self.ROTS, self.BOOG):
            r = m == mm
            if r.any():
                laag = np.sin(p[r, 1] * 2.1 + 1.5 * fbm(p[r, 0] * 0.2, p[r, 2] * 0.2, 2, 3)) * 0.5 + 0.5
                alb[r] = kleurmap(laag, [(0.0, (150, 60, 35)), (0.5, (205, 105, 60)), (1.0, (230, 160, 110))])
        c = m == self.CACTUS
        if c.any():
            alb[c] = lin((60, 120, 50))
        return alb, emi, glans, spiegel, n

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.4, [(0.0, (250, 185, 150)), (0.1, (235, 140, 150)), (0.3, (170, 100, 180)),
                                (0.65, (90, 75, 200)), (1.0, (50, 55, 190))])
        dek, rand = wolken(rd, seed=31, dicht=0.62, schaal=0.4)
        wk = mix(lin((120, 70, 120)), lin((255, 170, 120)), np.clip(rand * 1.2, 0, 1))
        return mix(c, wk, dek * 0.9)

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def canyon():
    k = Canyon()
    img, rd = k.render(W, H, v3(0.0, 2.6, 0.0), v3(0.0, 9.5, 40.0), 64)
    omzet = dict(ladders=["avond", "violet", "warm"], per_mat={k.ROTS: "warm", k.BOOG: "warm", k.GROND: "woestijn",
                                                               k.CACTUS: "gras"},
                 silhouet=[k.CACTUS, k.BOOG, k.ROTS], silhouet_sprong=0.5)
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)


# ================================================================ 6. bergmeer
class Bergmeer(Wereld):
    zon = norm(v3(-0.65, 0.5, 0.35))
    zonkleur = lin((255, 245, 225)) * 2.4
    hemelamb = lin((120, 160, 225)) * 0.6
    mist = lin((175, 200, 235))
    mist_dicht = 0.0028
    tmax = 320.0
    ontspan = 0.55
    MEER, BERG, BOOM, HUT, DAK, OEVER = range(1, 7)

    def __init__(self):
        rng = np.random.default_rng(8)
        self.dennen = [(rng.uniform(-30, -9), rng.uniform(26, 42)) for _ in range(16)] + \
                      [(rng.uniform(10, 32), rng.uniform(24, 40)) for _ in range(13)] + \
                      [(rng.uniform(-14, -7), rng.uniform(12, 20)) for _ in range(5)]

    def hoogte(self, x, z):
        berg = smooth(38, 85, z) * (ribbel(x * 0.018, z * 0.018, 5, 3) * 48 - 6)
        oever = 1.2 * smooth(9, 3, np.abs(x) - (10 + 0.04 * z * z * 0.12)) * 0 + 0
        flank = smooth(6, 22, np.abs(x) - 4 - z * 0.12) * (3 + 6 * fbm(x * 0.06, z * 0.06, 3, 7))
        return np.maximum(berg, flank) - 0.6 + oever

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        s.voeg(p[:, 1], self.MEER)
        s.voeg(terrein_sdf(p, self.hoogte(p[:, 0], p[:, 2]), 0.45), self.BERG)
        for dx, dz in self.dennen:
            hb = self.hoogte(np.array([dx]), np.array([dz]))[0]
            if hb < -0.5:
                continue
            c = v3(dx, hb, dz)
            s.voeg(sd_kegelstomp(p, c + v3(0, 2.6, 0), 1.1, 0.05, 2.4), self.BOOM)
        h = v3(13.0, self.hoogte(np.array([13.0]), np.array([22.0]))[0] + 1.0, 22.0)
        s.voeg(sd_doos(p, h, [1.6, 1.0, 1.3], 0.05), self.HUT)
        q = draai_z(p, h + v3(0, 1.0, 0), np.pi / 4)
        s.voeg(np.maximum(sd_doos(q, h + v3(0, 1.0, 0), [1.3, 1.3, 1.5]), -(p[:, 1] - h[1] - 0.9)), self.DAK)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        w = m == self.MEER
        if w.any():
            n[w] = water_normaal(p[w], 2.0, 0.015)
            alb[w] = lin((20, 50, 70))
            spiegel[w] = 0.85
        b = m == self.BERG
        if b.any():
            y = p[b, 1]
            ruw = fbm(p[b, 0] * 0.4, p[b, 2] * 0.4 + y * 0.3, 4, 5)
            rots = kleurmap(ruw, [(0.2, (75, 75, 85)), (0.8, (140, 135, 140))])
            gras = kleurmap(ruw, [(0.2, (45, 90, 35)), (0.8, (100, 140, 50))])
            sneeuw = smooth(13, 17, y + ruw * 6) * smooth(0.35, 0.6, n[b, 1])
            laag = smooth(6, 3, y) * smooth(0.5, 0.8, n[b, 1])
            alb[b] = mix(mix(rots, gras, laag), lin((245, 248, 255)), sneeuw)
        d = m == self.BOOM
        if d.any():
            alb[d] = lin((25, 70, 35))
        for mm, kleur in ((self.HUT, (130, 85, 50)), (self.DAK, (160, 40, 30))):
            k = m == mm
            if k.any():
                alb[k] = lin(kleur)
        return alb, emi, glans, spiegel, n

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.0, [(0.0, (200, 220, 245)), (0.15, (130, 175, 240)), (0.5, (70, 115, 220)), (1.0, (45, 70, 205))])
        dek, rand = wolken(rd, seed=41, dicht=0.6, schaal=0.5)
        wk = mix(lin((150, 160, 190)), lin((255, 255, 255)), np.clip(rand * 1.4, 0, 1))
        return mix(c, wk, dek * 0.95)

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def bergmeer():
    k = Bergmeer()
    img, rd = k.render(W, H, v3(0.0, 2.4, 0.0), v3(0.0, 9.0, 60.0), 64)
    GRAS = 20
    mat = splits_groen(img, k.mat_kaart.reshape(H, W), k.BERG, GRAS)
    omzet = dict(ladders=["blauw", "ijs", "grijs"],
                 per_mat={k.BOOM: "bos", k.HUT: "aarde", k.DAK: "rood", k.BERG: "grijs", GRAS: "gras",
                          k.MEER: ["blauw", "ijs", "grijs", "gras"]},
                 zacht_per={k.MEER: dict(zacht=5, ry=0, keer=2, sigma=0.6)}, patroon_per={k.MEER: "lijn"},
                 silhouet=[k.BOOM, k.HUT, k.DAK, k.BERG], silhouet_sprong=0.4)
    return img, mat, dict(omzet, diepte=k.diepte_kaart)


# ================================================================ 7. vulkaan bij nacht
class Vulkaan(Wereld):
    zon = norm(v3(-0.5, 0.35, 0.6))
    zonkleur = lin((120, 110, 160)) * 0.5
    hemelamb = lin((170, 55, 30)) * 0.8
    mist = lin((60, 20, 25))
    mist_dicht = 0.006
    tmax = 300.0
    ontspan = 0.6
    schaduw_k = 6.0
    GROND, BERG, BOM = range(1, 4)
    TOP = v3(-6.0, 22.0, 80.0)

    def __init__(self):
        rng = np.random.default_rng(13)
        self.bommen = [self.TOP + v3(rng.normal(0, 6), rng.uniform(3, 14), rng.normal(0, 3)) for _ in range(9)]

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        x, z = p[:, 0], p[:, 2]
        s.voeg(terrein_sdf(p, 1.2 * fbm(x * 0.12, z * 0.12, 4, 2) - 0.6, 0.6), self.GROND)
        T = self.TOP
        r = np.hypot(p[:, 0] - T[0], p[:, 2] - T[2])
        kegel = T[1] - 2.0 - np.maximum(r - 6.0, 0) * 0.62 + 3.0 * fbm(p[:, 0] * 0.08, p[:, 2] * 0.08, 4, 6)
        krater = smooth(7, 3, r) * 4.0
        s.voeg(terrein_sdf(p, kegel - krater, 0.5), self.BERG)
        for b in self.bommen:
            s.voeg(sd_bol(p, b, 0.7), self.BOM)
        return s.d, s.m

    def lava(self, p):
        T = self.TOP
        r = np.hypot(p[:, 0] - T[0], p[:, 2] - T[2])
        hoek = np.arctan2(p[:, 0] - T[0], p[:, 2] - T[2])
        stroom = ribbel(hoek * 3.0 + 0.3 * fbm(p[:, 0] * 0.2, p[:, 2] * 0.2, 2, 3), r * 0.05, 3, 8)
        return np.clip((stroom - 0.62) * 5, 0, 1) * smooth(70, 10, r)

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        g = m == self.GROND
        if g.any():
            alb[g] = lin((45, 38, 40))
            barst = np.clip((ribbel(p[g, 0] * 0.35, p[g, 2] * 0.35, 3, 12) - 0.72) * 6, 0, 1)
            emi[g] = lin((255, 110, 20)) * (barst * 1.4)[:, None]
        b = m == self.BERG
        if b.any():
            alb[b] = kleurmap(fbm(p[b, 0] * 0.6, p[b, 1] * 0.6 + p[b, 2] * 0.3, 3, 4), [(0.2, (60, 45, 45)), (0.8, (120, 90, 80))])
            l = self.lava(p[b])
            T = self.TOP
            mond = smooth(5, 1, np.hypot(p[b, 0] - T[0], p[b, 2] - T[2]))
            gloed = np.clip(l + mond, 0, 1)
            emi[b] = mix(lin((200, 40, 10)), lin((255, 220, 80)), np.clip(gloed * 1.2 - 0.2, 0, 1)) * (gloed * 2.2)[:, None]
        bo = m == self.BOM
        if bo.any():
            emi[bo] = lin((255, 150, 40)) * 2.0
        return alb, emi, glans, spiegel, n

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.2, [(0.0, (150, 40, 20)), (0.06, (95, 22, 25)), (0.2, (30, 8, 25)), (0.5, (5, 5, 15))])
        T = norm(self.TOP - v3(0, 2.5, 0))
        dx = rd[:, 0] - T[0] * (rd[:, 2] / T[2])
        hoog = rd[:, 1] - T[1] / T[2] * rd[:, 2]
        breed = 0.05 + np.maximum(hoog, 0) * 0.9
        pluim = smooth(1.0, 0.4, np.abs(dx) / breed) * smooth(-0.01, 0.03, hoog)
        rook = fbm(rd[:, 0] * 14, rd[:, 1] * 14, 4, 23)
        pluim = pluim * smooth(0.3, 0.6, rook + 0.2) * smooth(0.45, 0.12, hoog)
        onder = smooth(0.35, 0.0, hoog)
        rk = mix(lin((40, 30, 35)), lin((230, 90, 30)), onder * rook)
        return mix(c, rk, np.clip(pluim, 0, 1))

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def vulkaan():
    k = Vulkaan()
    img, rd = k.render(W, H, v3(0.0, 3.0, 0.0), v3(-2.0, 10.0, 60.0), 60)
    vast = sterpunten(img, rd, k.mat_kaart.reshape(H, W), 0.995)
    omzet = dict(ladders=["lava", "vuur", "rood", "grijs"], per_mat={k.BERG: "vuur", k.GROND: "vuur", k.BOM: "lava",
                                                                     0: ["gloed", "vuur"]},
                 gamma=0.6, vast=vast, patroon_per={0: "lijn"})
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)


# ================================================================ 8. vreemde planeet
class Planeet(Wereld):
    zon = norm(v3(0.8, 0.32, 0.4))
    zonkleur = lin((255, 225, 200)) * 2.2
    hemelamb = lin((110, 70, 160)) * 0.6
    mist = lin((90, 60, 140))
    mist_dicht = 0.005
    tmax = 260.0
    ontspan = 0.65
    GROND, KRISTAL, ROTS, KRISTAL2 = range(1, 5)

    def __init__(self):
        rng = np.random.default_rng(21)
        self.kristallen = []
        for cx, cz, n in ((-7, 16, 5), (9, 22, 4), (-20, 40, 4), (22, 46, 3), (2, 34, 3)):
            for _ in range(n):
                self.kristallen.append((cx + rng.normal(0, 1.2), cz + rng.normal(0, 1.2), rng.uniform(2.0, 5.5),
                                        rng.uniform(-0.45, 0.45), rng.uniform(0, 3.1)))

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        x, z = p[:, 0], p[:, 2]
        duin = 1.4 * fbm(x * 0.05, z * 0.05, 3, 3) + 0.25 * np.sin(x * 0.4 + z * 0.15 + 2 * fbm(x * 0.1, z * 0.1, 2, 9))
        s.voeg(terrein_sdf(p, duin - 0.8, 0.6), self.GROND)
        for i, (kx, kz, kh, kant, draai) in enumerate(self.kristallen):
            c = v3(kx, 0, kz)
            q = draai_z(draai_y(p, c, draai), c, kant)
            q = (q - c) * np.array([1.0, 1.0 / (kh * 0.55), 1.0]) + c
            s.voeg(sd_octaeder(q, c + v3(0, 1.0, 0), 0.9) * 0.6, self.KRISTAL if i % 3 else self.KRISTAL2)
        for c, r in [((-28, 0, 60), (9, 6, 6)), ((30, 0, 70), (7, 9, 6))]:
            d = sd_ellipsoide(p, v3(*c), np.array(r)) + (fbm(p[:, 0] * 0.3, p[:, 1] * 0.3 + p[:, 2] * 0.3, 3, 5) - 0.5) * 3
            s.voeg(d, self.ROTS)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        g = m == self.GROND
        if g.any():
            vlek = fbm(p[g, 0] * 0.3, p[g, 2] * 0.3, 3, 2)
            rimpel = smooth(0.55, 0.8, ribbel(p[g, 0] * 0.35 + p[g, 2] * 0.1, p[g, 2] * 0.9, 2, 12))
            alb[g] = kleurmap(vlek * 0.7 + rimpel * 0.5, [(0.2, (110, 60, 130)), (0.6, (170, 100, 170)), (1.0, (235, 160, 190))])
        for mm, kleur in ((self.KRISTAL, (80, 220, 230)), (self.KRISTAL2, (120, 240, 140))):
            k = m == mm
            if not k.any():
                continue
            alb[k] = lin(kleur)
            emi[k] = alb[k] * 0.45
            glans[k] = 1.0
            spiegel[k] = 0.25
        r = m == self.ROTS
        if r.any():
            alb[r] = lin((70, 55, 90))
        return alb, emi, glans, spiegel, n

    PLANEET = norm(v3(-0.45, 0.33, 1.0))
    MAAN = norm(v3(0.42, 0.45, 1.0))
    LICHT = norm(v3(0.45, 0.35, -0.8))      # het licht op planeet en maan: van rechtsvoor

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.2, [(0.0, (200, 120, 170)), (0.15, (130, 70, 160)), (0.5, (45, 25, 95)), (1.0, (10, 5, 35))])
        C = self.PLANEET * 100
        raak, npl, tp = hemelbol(rd, self.PLANEET, 0.16)
        if raak.any():
            band = np.sin(npl[raak, 1] * 14 + 2 * fbm(npl[raak, 0] * 3, npl[raak, 1] * 8, 3, 6)) * 0.5 + 0.5
            kl = kleurmap(band, [(0.0, (170, 90, 45)), (0.5, (225, 160, 90)), (1.0, (245, 215, 160))])
            licht = np.clip(dot(npl[raak], self.LICHT), 0, 1) * 0.9 + 0.1
            c[raak] = kl * licht[:, None]
        # ring
        rn = norm(v3(0.15, 1.0, -0.35))
        tr = (C @ rn) / np.where(np.abs(rd @ rn) < 1e-6, 1e-6, rd @ rn)
        q = rd * tr[:, None] - C
        afst = np.linalg.norm(q, axis=1) / (100 * np.sin(0.16))
        ring = (afst > 1.35) & (afst < 2.15) & (tr > 0) & (~raak | (tr < tp))
        if ring.any():
            band = np.sin(afst[ring] * 28) * 0.5 + 0.5
            c[ring] = mix(c[ring], kleurmap(band, [(0.0, (150, 130, 120)), (1.0, (235, 225, 210))]),
                          np.full(ring.sum(), 0.85))
        raak2, nm, _ = hemelbol(rd, self.MAAN, 0.035)
        if raak2.any():
            c[raak2] = lin((180, 230, 240)) * (np.clip(dot(nm[raak2], self.LICHT), 0, 1) * 0.9 + 0.1)[:, None]
        return c

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def planeet():
    k = Planeet()
    img, rd = k.render(W, H, v3(0.0, 2.2, 0.0), v3(0.0, 6.5, 40.0), 64)
    vast = sterpunten(img, rd, k.mat_kaart.reshape(H, W), 0.992)
    omzet = dict(ladders=["violet", "warm", "grijs", "paars"],
                 per_mat={k.KRISTAL: "ijs", k.KRISTAL2: "gras", k.GROND: "paars", k.ROTS: "violet"},
                 licht_per={"paars": 8, "ijs": 10},
                 vast=vast,
                 silhouet=[k.KRISTAL, k.KRISTAL2], silhouet_sprong=0.4)
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)



# ================================================================ 0. titel: LUMEN in goud voor een zonsopkomst
class Titel(Wereld):
    zon = norm(v3(0.0, 0.05, 1.0))
    zonkleur = lin((255, 200, 140)) * 1.4
    hemelamb = lin((170, 120, 170)) * 0.7
    mist = lin((230, 150, 140))
    mist_dicht = 0.002
    tmax = 300.0
    ontspan = 0.8
    WATER, LETTER = range(1, 3)
    Z = 11.0

    def letters(self, p):
        """L U M E N uit afgeronde balken; hoogte 3, breedte 2.1, diepte 0.7"""
        h, b, d, r = 1.5, 1.05, 0.35, 0.12
        st = 0.34                                       # halve dikte van een haal
        y0 = 4.6
        res = np.full(len(p), 1e9)
        xs = [-6.4, -3.2, 0.0, 3.2, 6.4]

        def balk(cx, cy, hx, hy, hoek=0.0):
            c = v3(cx, cy, self.Z)
            q = draai_z(p, c, hoek) if hoek else p
            return sd_doos(q, c, [hx, hy, d], r)

        def staaf(a, e, dik):
            """rechte haal van punt a naar punt e (x, y), even dik als de balken"""
            dx, dy = e[0] - a[0], e[1] - a[1]
            lengte = math.hypot(dx, dy) / 2
            return balk((a[0] + e[0]) / 2, (a[1] + e[1]) / 2, dik, lengte + dik * 0.5, math.atan2(dx, dy))
        x = xs[0]   # L
        res = np.minimum(res, balk(x - b + st, y0, st, h))
        res = np.minimum(res, balk(x, y0 - h + st, b, st))
        x = xs[1]   # U
        res = np.minimum(res, balk(x - b + st, y0 + 0.3, st, h - 0.3))
        res = np.minimum(res, balk(x + b - st, y0 + 0.3, st, h - 0.3))
        q = p - v3(x, y0 - h + b, self.Z)
        boog = np.maximum(np.abs(np.hypot(q[:, 0], np.minimum(q[:, 1], 0)) - (b - st)) - st, np.abs(q[:, 2]) - d)
        res = np.minimum(res, np.maximum(boog, q[:, 1] - 0.01) - 0.0)
        x = xs[2]   # M: iets breder, de schuine halen lopen van de top van de poten tot diep in het midden
        bm = b + 0.2
        res = np.minimum(res, balk(x - bm + st, y0, st, h))
        res = np.minimum(res, balk(x + bm - st, y0, st, h))
        res = np.minimum(res, staaf((x - bm + st, y0 + h - st), (x, y0 - 0.45), st * 0.92))
        res = np.minimum(res, staaf((x + bm - st, y0 + h - st), (x, y0 - 0.45), st * 0.92))
        x = xs[3]   # E
        res = np.minimum(res, balk(x - b + st, y0, st, h))
        res = np.minimum(res, balk(x, y0 + h - st, b, st))
        res = np.minimum(res, balk(x - 0.1, y0, b - 0.1, st))
        res = np.minimum(res, balk(x, y0 - h + st, b, st))
        x = xs[4]   # N
        res = np.minimum(res, balk(x - b + st, y0, st, h))
        res = np.minimum(res, balk(x + b - st, y0, st, h))
        res = np.minimum(res, staaf((x - b + st, y0 + h - st), (x + b - st, y0 - h + st), st * 0.95))
        return res

    def sdf(self, p):
        s = Scene()
        s.start(len(p))
        s.voeg(p[:, 1], self.WATER)
        s.voeg(self.letters(p), self.LETTER)
        return s.d, s.m

    def materiaal(self, m, p, n, rd):
        alb, emi, glans, spiegel = lege(len(p))
        w = m == self.WATER
        if w.any():
            n[w] = water_normaal(p[w], 0.6, 0.035)
            alb[w] = lin((40, 30, 70))
            spiegel[w] = 0.9
        l = m == self.LETTER
        if l.any():
            y = (p[l, 1] - 3.1) / 3.0
            kl = kleurmap(y, [(0.0, (190, 70, 10)), (0.45, (255, 180, 40)), (0.75, (255, 235, 120)), (1.0, (255, 255, 230))])
            front = smooth(0.6, 0.95, -n[l, 2])
            alb[l] = kl * (0.35 + 0.65 * front)[:, None] * 0.6
            emi[l] = kl * (0.25 + 0.75 * front)[:, None] * 0.75
            glans[l] = 1.2
            spiegel[l] = 0.15
        return alb, emi, glans, spiegel, n

    def hemel(self, rd):
        y = vlak(rd)
        c = kleurmap(y * 2.4, [(0.0, (255, 225, 140)), (0.07, (250, 160, 110)), (0.22, (215, 100, 140)),
                                (0.5, (120, 60, 170)), (1.0, (45, 40, 150))])
        z = np.clip(dot(rd, self.zon), 0, 1)
        hoek = np.arctan2(rd[:, 0], rd[:, 1] - 0.05)
        stralen = smooth(0.55, 0.75, np.sin(hoek * 14) * 0.5 + 0.5) * smooth(0.0, 0.1, y)
        c = mix(c, lin((255, 190, 120)), stralen * (0.12 + 0.5 * smooth(0.55, 0.08, y)) * (0.6 + 0.4 * z ** 2))
        c = c + lin((255, 220, 150)) * (z ** 40 * 1.2 + z ** 400 * 3.0)[:, None]
        dek, rand = wolken(rd, seed=51, dicht=0.7, schaal=0.5)
        wk = mix(lin((190, 90, 140)), lin((255, 190, 130)), np.clip(rand + z ** 8, 0, 1))
        return mix(c, wk, dek * 0.6 * smooth(0.45, 0.1, y))

    def mistkleur(self, rd):
        return self.mist[None].repeat(len(rd), 0)


def titel():
    k = Titel()
    img, rd = k.render(W, H, v3(0.0, 1.6, 0.0), v3(0.0, 4.2, 11.0), 62)
    omzet = dict(ladders=["avond", "warm", "violet"], per_mat={k.LETTER: "vuur", k.WATER: ["avond", "violet"]},
                 omlijn=[k.LETTER], zacht_per={k.WATER: dict(zacht=6, ry=0, keer=2, sigma=0.6)},
                 patroon_per={k.WATER: "lijn"})
    return img, k.mat_kaart.reshape(H, W), dict(omzet, diepte=k.diepte_kaart)


SCENES = {"titel": titel, "kust": kust, "molen": molen, "onderwater": onderwater, "nachtstad": nachtstad, "canyon": canyon,
          "bergmeer": bergmeer, "vulkaan": vulkaan, "planeet": planeet}
