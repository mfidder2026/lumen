#!/usr/bin/env python3
"""render3d.py — kleine ray-marcher in numpy voor de beelden van LUMEN.

Alles hier is eigen code: afstandsvelden (SDF) voor bollen, kegels, cilinders en dozen, ruis voor terrein
en wolken, zon + hemel + zachte schaduw + omgevingsocclusie + mist, en water dat spiegelt.
Er komt een RGB-beeld (sRGB 0..255, float) uit; tools/maakkunst.py zet dat om naar de C64.

Coördinaten: y omhoog, de camera kijkt langs +z. Afstanden in 'meters'.
"""
import numpy as np

PAR = 0.94          # C64-beeldpuntverhouding (breedte/hoogte) in PAL


# ---------------------------------------------------------------- vectoren
def v3(x, y, z):
    return np.array([x, y, z], dtype=np.float64)


def norm(v):
    n = np.linalg.norm(v, axis=-1, keepdims=True)
    return v / np.maximum(n, 1e-9)


def dot(a, b):
    return (a * b).sum(-1)


def lin(c):
    """sRGB-kleur (0..255) naar lineair licht"""
    c = np.asarray(c, dtype=np.float64) / 255.0
    return np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)


def srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c > 0.0031308, 1.055 * c ** (1 / 2.4) - 0.055, 12.92 * c) * 255.0


def mix(a, b, t):
    t = np.asarray(t)[..., None] if np.ndim(t) else t
    return a * (1 - t) + b * t


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- ruis
def _hash(ix, iy, seed):
    h = (ix.astype(np.int64) * 374761393 + iy.astype(np.int64) * 668265263 + seed * 982451653) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    h = h ^ (h >> 16)
    return (h & 0xFFFFFF) / float(0xFFFFFF)


def ruis(x, y, seed=0):
    """waarderuis 0..1, glad (quintic)"""
    ix = np.floor(x)
    iy = np.floor(y)
    fx = x - ix
    fy = y - iy
    ux = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
    uy = fy * fy * fy * (fy * (fy * 6 - 15) + 10)
    a = _hash(ix, iy, seed)
    b = _hash(ix + 1, iy, seed)
    c = _hash(ix, iy + 1, seed)
    d = _hash(ix + 1, iy + 1, seed)
    return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy


def fbm(x, y, oct=5, seed=0, lac=2.0, gain=0.5):
    s = 0.0
    a = 0.5
    tot = 0.0
    # gedraaide octaven tegen rasterpatronen
    for i in range(oct):
        s = s + a * ruis(x, y, seed + i * 17)
        tot += a
        x, y = (x * 0.8 - y * 0.6) * lac + 1.7, (x * 0.6 + y * 0.8) * lac + 9.2
        a *= gain
    return s / tot


def ribbel(x, y, oct=5, seed=0):
    """'ridged' fbm: scherpe bergkammen"""
    s = 0.0
    a = 0.5
    tot = 0.0
    w = 1.0
    for i in range(oct):
        n = 1 - np.abs(ruis(x, y, seed + i * 31) * 2 - 1)
        n = n * n * w
        w = np.clip(n * 2, 0, 1)
        s = s + a * n
        tot += a
        x, y = (x * 0.8 - y * 0.6) * 2.0 + 3.1, (x * 0.6 + y * 0.8) * 2.0 - 4.7
        a *= 0.5
    return s / tot


# ---------------------------------------------------------------- vormen (afstandsvelden)
def sd_bol(p, c, r):
    return np.linalg.norm(p - c, axis=-1) - r


def sd_doos(p, c, b, r=0.0):
    q = np.abs(p - c) - (np.asarray(b) - r)
    return np.linalg.norm(np.maximum(q, 0), axis=-1) + np.minimum(q.max(-1), 0) - r


def sd_cilinder(p, c, r, h):
    """rechtop, midden c, straal r, halve hoogte h"""
    q = p - c
    d = np.stack([np.hypot(q[:, 0], q[:, 2]) - r, np.abs(q[:, 1]) - h], -1)
    return np.minimum(d.max(-1), 0) + np.linalg.norm(np.maximum(d, 0), axis=-1)


def sd_kegelstomp(p, c, r1, r2, h):
    """rechtop, onderkant straal r1 op c.y - h, bovenkant r2 op c.y + h"""
    q = p - c
    rq = np.hypot(q[:, 0], q[:, 2])
    y = q[:, 1]
    k1 = np.array([r2, h])
    k2 = np.array([r2 - r1, 2 * h])
    qx = rq
    ca = np.stack([qx - np.minimum(qx, np.where(y < 0, r1, r2)), np.abs(y) - h], -1)
    kk = np.stack([qx, y], -1)
    t = np.clip(((k1 - kk) * k2).sum(-1) / (k2 * k2).sum(), 0, 1)
    cb = kk - k1 + k2 * t[:, None]
    s = np.where((cb[:, 0] < 0) & (ca[:, 1] < 0), -1.0, 1.0)
    return s * np.sqrt(np.minimum((ca * ca).sum(-1), (cb * cb).sum(-1)))


def sd_ellipsoide(p, c, r):
    q = (p - c) / r
    k0 = np.linalg.norm(q, axis=-1)
    k1 = np.linalg.norm(q / r, axis=-1)
    return k0 * (k0 - 1) / np.maximum(k1, 1e-9)


def sd_torus(p, c, R, r):
    q = p - c
    return np.hypot(np.hypot(q[:, 0], q[:, 2]) - R, q[:, 1]) - r


def sd_octaeder(p, c, s):
    q = np.abs(p - c)
    return (q.sum(-1) - s) * 0.57735027


def draai_y(p, c, hoek):
    q = p - c
    ca, sa = np.cos(hoek), np.sin(hoek)
    return np.stack([q[:, 0] * ca - q[:, 2] * sa, q[:, 1], q[:, 0] * sa + q[:, 2] * ca], -1) + c


def draai_z(p, c, hoek):
    q = p - c
    ca, sa = np.cos(hoek), np.sin(hoek)
    return np.stack([q[:, 0] * ca - q[:, 1] * sa, q[:, 0] * sa + q[:, 1] * ca, q[:, 2]], -1) + c


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - h) + a * h - k * h * (1 - h)


class Scene:
    """Verzamelt vormen met een materiaalnummer: union met materiaal."""

    def __init__(self):
        self.d = None
        self.m = None

    def start(self, n):
        self.d = np.full(n, 1e9)
        self.m = np.zeros(n, dtype=np.int32)

    def voeg(self, d, mat):
        beter = d < self.d
        self.d = np.where(beter, d, self.d)
        self.m = np.where(beter, mat, self.m)


# ---------------------------------------------------------------- camera en marchen
def camera_stralen(W, H, oog, doel, fov=50.0, rol=0.0):
    f = norm(doel - oog)
    r = norm(np.cross(v3(np.sin(rol), np.cos(rol), 0), f))
    u = np.cross(f, r)
    t = np.tan(np.radians(fov) / 2)
    xs = (np.arange(W) + 0.5 - W / 2) / (H / 2) * PAR * t
    ys = (H / 2 - np.arange(H) - 0.5) / (H / 2) * t
    X, Y = np.meshgrid(xs, ys)
    rd = X[..., None] * r + Y[..., None] * u + f
    return norm(rd.reshape(-1, 3))


def march(ro, rd, sdf, tmax=200.0, stappen=160, eps=0.0015, ontspan=0.9, tmin=0.0):
    """Geeft t (afstand, inf = mis) en materiaal per straal."""
    n = len(rd)
    t = np.full(n, tmin)
    mat = np.full(n, -1, dtype=np.int32)
    actief = np.arange(n)
    ro = np.broadcast_to(ro, rd.shape) if ro.ndim == 1 else ro
    for _ in range(stappen):
        if len(actief) == 0:
            break
        p = ro[actief] + rd[actief] * t[actief, None]
        d, m = sdf(p)
        raak = d < eps * np.maximum(t[actief], 1.0)
        mat[actief[raak]] = m[raak]
        t[actief] += d * ontspan
        weg = raak | (t[actief] > tmax)
        actief = actief[~weg]
    mis = mat < 0
    t[mis] = np.inf
    return t, mat


def normaal(p, sdf, e=0.002):
    dx = v3(e, 0, 0)
    dy = v3(0, e, 0)
    dz = v3(0, 0, e)
    n = np.stack([sdf(p + dx)[0] - sdf(p - dx)[0], sdf(p + dy)[0] - sdf(p - dy)[0], sdf(p + dz)[0] - sdf(p - dz)[0]], -1)
    return norm(n)


def schaduw(p, l, sdf, k=12.0, tmax=60.0, stappen=48):
    n = len(p)
    res = np.ones(n)
    t = np.full(n, 0.05)
    actief = np.arange(n)
    for _ in range(stappen):
        if len(actief) == 0:
            break
        q = p[actief] + l * t[actief, None]
        d, _ = sdf(q)
        res[actief] = np.minimum(res[actief], k * d / t[actief])
        t[actief] += np.clip(d, 0.02, 2.0)
        weg = (res[actief] < 0.001) | (t[actief] > tmax)
        actief = actief[~weg]
    return np.clip(res, 0, 1)


def occlusie(p, n, sdf):
    occ = np.zeros(len(p))
    s = 1.0
    for i in range(1, 6):
        h = 0.04 + 0.12 * i
        d, _ = sdf(p + n * h)
        occ += (h - d) * s
        s *= 0.75
    return np.clip(1 - 2.0 * occ, 0, 1)


def wolken(rd, hoogte_schaal=1.0, seed=1, dicht=0.55, schaal=0.9, oct=6):
    """2D-wolkenlaag op een vlak boven de camera: dekking 0..1 en een schaduwkant (voor belichting)"""
    y = np.maximum(rd[:, 1], 0.02)
    u = rd[:, 0] / y * schaal
    v = rd[:, 2] / y * schaal
    n = fbm(u, v * 1.0, oct, seed)
    dek = smooth(dicht, dicht + 0.25, n)
    # belichting: verschil met een verschoven monster (licht van 'onder/voren')
    n2 = fbm(u + 0.08, v + 0.15, oct, seed)
    rand = np.clip((n - n2) * 6 + 0.5, 0, 1)
    vervaag = smooth(0.0, 0.25, rd[:, 1])
    return dek * vervaag, rand


def vlak(rd):
    """hoogte aan de hemel zonder de kromming van een breed beeldveld: rd.y gemeten in het y-z-vlak.
    Daarmee lopen kleurverlopen in de lucht in rechte banden over het scherm, zoals een tekenaar ze zet."""
    return rd[:, 1] / np.maximum(np.hypot(rd[:, 1], rd[:, 2]), 1e-6)


def gladmaken(img, k=1):
    """zachte 3x3-box (zonder scipy)"""
    out = img.copy()
    for _ in range(k):
        p = np.pad(out, ((1, 1), (1, 1), (0, 0)), mode="edge")
        out = sum(p[dy:dy + out.shape[0], dx:dx + out.shape[1]] for dy in range(3) for dx in range(3)) / 9.0
    return out


# ---------------------------------------------------------------- belichting
class Wereld:
    """Een scène: sdf(p) -> (d, mat), materiaal(...) -> albedo/emissie/glans/spiegel/normaal, hemel(rd).
    Kleuren lineair. Subklassen vullen sdf, materiaal en hemel in."""
    zon = norm(v3(0.3, 0.4, 1.0))
    zonkleur = lin((255, 230, 200)) * 2.2
    hemelamb = lin((120, 140, 190)) * 0.6
    mist = lin((180, 190, 210))
    mist_dicht = 0.0
    belichting = 1.0
    toon = "exp"
    tmax = 200.0
    stappen = 180
    ontspan = 0.9
    schaduw_k = 10.0

    def sdf(self, p):
        raise NotImplementedError

    def materiaal(self, m, p, n, rd):
        k = len(p)
        return np.full((k, 3), 0.5), np.zeros((k, 3)), np.zeros(k), np.zeros(k), n

    def hemel(self, rd):
        return mix(lin((200, 210, 230)), lin((60, 90, 160)), np.clip(rd[:, 1], 0, 1))

    def mistkleur(self, rd):
        return np.broadcast_to(self.mist, rd.shape)

    def kleur(self, ro, rd, diepte=1):
        ro = np.broadcast_to(ro, rd.shape) if np.ndim(ro) == 1 else ro
        t, mat = march(ro, rd, self.sdf, self.tmax, self.stappen, ontspan=self.ontspan)
        if diepte == 1:
            self.mat_kaart = np.where(np.isfinite(t), mat, 0).astype(np.int64)   # 0 = hemel
            self.diepte_kaart = t.copy()                                          # inf = hemel
        col = self.hemel(rd)
        raak = np.isfinite(t)
        if raak.any():
            r_o, r_d, tt, m = ro[raak], rd[raak], t[raak], mat[raak]
            p = r_o + r_d * tt[:, None]
            n = normaal(p, self.sdf)
            alb, emi, glans, spiegel, n = self.materiaal(m, p, n, r_d)
            sh = schaduw(p + n * 0.03, self.zon, self.sdf, self.schaduw_k)
            dif = np.clip(dot(n, self.zon), 0, 1) * sh
            ao = occlusie(p, n, self.sdf)
            amb = (0.6 + 0.4 * n[:, 1]) * ao
            c = alb * (self.zonkleur * dif[:, None] + self.hemelamb * amb[:, None]) + emi
            h = norm(self.zon - r_d)
            c = c + self.zonkleur * (np.clip(dot(n, h), 0, 1) ** 40 * glans * sh)[:, None]
            if diepte > 0 and (spiegel > 0).any():
                s = spiegel > 0
                rr = r_d[s] - 2 * dot(r_d[s], n[s])[:, None] * n[s]
                rr[:, 1] = np.abs(rr[:, 1])
                rc = self.kleur(p[s] + n[s] * 0.05, norm(rr), diepte - 1)
                fr = spiegel[s] * (0.25 + 0.75 * (1 + np.clip(dot(r_d[s], n[s]), -1, 0)) ** 5)
                c[s] = c[s] * (1 - fr[:, None]) + rc * fr[:, None]
            if self.mist_dicht > 0:
                f = 1 - np.exp(-tt * self.mist_dicht)
                c = c * (1 - f[:, None]) + self.mistkleur(r_d) * f[:, None]
            col = col.copy()
            col[raak] = c
        return col

    def render(self, W, H, oog, doel, fov=50.0):
        rd = camera_stralen(W, H, oog, doel, fov)
        col = self.kleur(oog, rd, 1)
        if self.toon == "knip":
            col = np.clip(col * self.belichting, 0, 1)        # kleuren zoals bedacht (C64-palet), licht knipt
        else:
            col = 1 - np.exp(-col * self.belichting)
        return srgb(col).reshape(H, W, 3), rd.reshape(H, W, 3)
