#!/usr/bin/env python3
"""speeltest.py — speelt LUMEN in VICE via de testbyte en legt elke mijlpaal vast.

De game leest naast joystick en toetsenbord de zeropage-byte `testinv` (zie build/lumen.vs): staat
daar iets anders dan 0, dan geldt (testinv & $1f) als invoer (bit0 op, 1 neer, 2 links, 3 rechts,
4 vuur); $80 = 'niets ingedrukt'. Dit script zet die byte via de remote monitor van VICE, laat de
C64 op echte snelheid lopen en leest de speltoestand terug.

    python3 tools/speeltest.py                 # standaardtest: titel, level 1, een vak claimen
    python3 tools/speeltest.py --uit /tmp/x    # map voor de screenshots (standaard build/test)
"""
import argparse
import math
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import c64run  # noqa: E402

OP, NEER, LINKS, RECHTS, VUUR, NIETS = 1, 2, 4, 8, 16, 0x80


def symbolen():
    """labels uit build/lumen.vs (al <naam> <adres>)"""
    out = {}
    for regel in (ROOT / "build" / "lumen.vs").read_text().splitlines():
        m = re.match(r"al C:([0-9a-f]+) \.(\S+)", regel)
        if m:
            out[m.group(2)] = int(m.group(1), 16)
    return out


class Spel:
    def __init__(self, uit):
        self.sym = symbolen()
        self.uit = Path(uit)
        self.uit.mkdir(parents=True, exist_ok=True)
        port = c64run.free_port()
        log = open(ROOT / "vice.log", "w")
        # de diskette: het spel laadt de levelbeelden zelf (L1..L8). Standaard met de snelle virtuele drive;
        # ECHTEDRIVE=1 emuleert de 1541 echt (trager, maar test het echte seriële laden).
        d64 = ROOT / "build" / "lumen.d64"
        drive = ["-drive8truedrive"] if os.environ.get("ECHTEDRIVE") else ["+drive8truedrive", "-trapdevice8"]
        self.vice = subprocess.Popen(
            [c64run.VICE, "-default", "+sound", "-logfile", str(ROOT / "vice.log"), "-remotemonitor",
             "-remotemonitoraddress", f"ip4://127.0.0.1:{port}"] + drive +
            ["-autostart", str(d64)], stdout=log, stderr=log, start_new_session=True)
        subprocess.Popen(["/bin/sh", "-c", f"sleep 300; kill -9 -{self.vice.pid} 2>/dev/null"],
                         start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(6)
        self.mon = c64run.Monitor(port)
        self.n = 0

    def lees(self, *namen):
        uit = {}
        for naam in namen:
            a = self.sym[naam]
            d = c64run.dump_bytes(self.mon.run([f"m {a:04x} {a + 2:04x}"]))
            uit[naam] = d.get(a)
            if naam in ("geclaimd", "spx"):
                uit[naam] = d.get(a, 0) | d.get(a + 1, 0) << 8
            if naam in ("score", "hi"):
                uit[naam] = f"{d.get(a + 2, 0):02x}{d.get(a + 1, 0):02x}{d.get(a, 0):02x}"
        return uit

    def zet(self, naam, *waarden):
        a = self.sym[naam]
        self.mon.run([f"> {a:04x} " + " ".join(f"{w:02x}" for w in waarden)])

    def invoer(self, waarde):
        self.mon.run([f"> {self.sym['testinv']:04x} {waarde:02x}"])

    def beelden(self, n):
        """wacht tot de C64 n beelden verder is (frame-teller in de zeropage)"""
        a = self.sym["frame"]
        start = c64run.dump_bytes(self.mon.run([f"m {a:04x} {a:04x}"])).get(a, 0)
        gedaan = 0
        while gedaan < n:
            time.sleep(min(0.5, max(0.04, (n - gedaan) / 60)))
            nu = c64run.dump_bytes(self.mon.run([f"m {a:04x} {a:04x}"])).get(a, 0)
            gedaan += (nu - start) & 0xFF
            start = nu

    def houd(self, waarde, n):
        self.invoer(waarde)
        self.beelden(n)

    def foto(self, naam):
        self.n += 1
        pad = (self.uit / f"{self.n:02d}-{naam}.png").resolve()
        self.mon.run([f'screenshot "{pad}" 2'])
        time.sleep(0.5)
        print(f"foto: {pad}")
        return pad

    def stop(self):
        try:
            self.mon.s.sendall(b"quit\n")
        except OSError:
            pass
        time.sleep(0.5)
        try:
            os.killpg(self.vice.pid, 9)
        except OSError:
            pass


def hoekbuur(spel):
    """$9000, de buur schuin rechtsonder van cel (79, 45): hoort altijd BEZET te zijn (zie is_rand)"""
    a = VELD + KH * KW + KW
    return c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a:04x}"])).get(a)


def ringschrijf(spel):
    """waar de vulling ophield met schrijven in de ringbuffer (zp_qw)"""
    d = c64run.dump_bytes(spel.mon.run(["m 000a 000b"]))
    return d.get(0x0A, 0) | d.get(0x0B, 0) << 8


def standaard(spel):
    """titel, level 1, een vak claimen, over de nieuwe rand naar een tweede vak, de lont. De kern staat
    stil rechts, vonken en jager uit, en de speler zet precies de bedoelde stappen (stappen()). De eerste
    vulling loopt één keer de ringbuffer rond ($9100-$9fff): daarna moet $9000 nog BEZET zijn."""
    toestand = ("px", "py", "tekent", "slen", "levens", "pct", "geclaimd", "score", "laadfout")
    controles = []

    def controle_s(wat, ok, info=""):
        controles.append(ok)
        print(f"{wat}: {'goed' if ok else 'FOUT'} {info}")

    spel.beelden(60)
    spel.foto("titel")
    start_level(spel)
    spel.houd(NIETS, 20)
    spel.foto("klaar-voor-start")
    spel.houd(NIETS, 110)
    vijanden_stil(spel)
    spel.beelden(2)
    t = spel.lees(*toestand)
    controle_s("start", (t["px"], t["py"], t["geclaimd"], t["laadfout"]) == (40, 45, 0, 0) and
               hoekbuur(spel) == BEZET, f"{t}, $9000 = {hoekbuur(spel)}")
    # vak 1 linksonder: kolom 24-40, rij 33-44 = 17 x 12 = 204 cellen (lijn meegeteld)
    stappen(spel, VUUR | OP, 12)                       # (40, 33)
    stappen(spel, LINKS, 16)                           # (24, 33)
    spel.beelden(4)
    spel.foto("snijden")
    stappen(spel, NEER, 12)                            # (24, 45): dicht
    spel.houd(NIETS, 60)
    t = spel.lees(*toestand)
    rest = KW * KH - 2 * (KW + KH - 2) - 204           # zoveel cellen vult de kern: elk één keer in de rij
    verwacht = 0x9100 + (2 * rest) % (0xA000 - 0x9100)
    qw = ringschrijf(spel)
    controle_s("vak 1", (t["px"], t["py"], t["slen"], t["tekent"], t["geclaimd"]) == (24, 45, 0, 0, 204),
               str(t))
    controle_s("ringbuffer", qw == verwacht and hoekbuur(spel) == BEZET,
               f"{rest} cellen gevuld, schrijfwijzer ${qw:04x} (verwacht ${verwacht:04x}), $9000 = {hoekbuur(spel)}")
    spel.foto("geclaimd")
    # over de nieuwe rand om het vak heen naar (58, 45); de onderrand eronder is geen rand meer
    stappen(spel, OP, 12)                              # (24, 33)
    stappen(spel, RECHTS, 16)                          # (40, 33)
    stappen(spel, NEER, 12)                            # (40, 45)
    stappen(spel, RECHTS, 18)                          # (58, 45)
    # vak 2 rechtsonder: kolom 58-76, rij 31-44 = 19 x 14 = 266 cellen
    stappen(spel, VUUR | OP, 14)                       # (58, 31)
    stappen(spel, RECHTS, 18)                          # (76, 31)
    stappen(spel, NEER, 14)                            # (76, 45): dicht
    spel.houd(NIETS, 60)
    t = spel.lees(*toestand)
    controle_s("vak 2", (t["px"], t["py"], t["slen"], t["geclaimd"]) == (76, 45, 0, 470), str(t))
    spel.foto("tweede-vak")
    # stilstaan tijdens het snijden: de lont brandt over de lijn, een leven kwijt, terug naar (77, 45)
    levens = t["levens"]
    stappen(spel, RECHTS, 1)                           # (77, 45): kolom 76 is nu zelf rand
    stappen(spel, VUUR | OP, 6)                        # (77, 39)
    spel.beelden(64)
    spel.foto("lont")
    print("lont:", spel.lees("px", "py", "slen", "lontaan", "lontpos"))
    tot(spel, "slen", 0, 30)
    spel.houd(NIETS, 150)
    t = spel.lees(*toestand)
    controle_s("na de lont", (t["px"], t["py"], t["slen"], t["tekent"], t["levens"], t["geclaimd"]) ==
               (77, 45, 0, 0, levens - 1, 470), str(t))
    spel.foto("na-lont")
    print(f"{sum(controles)} van de {len(controles)} controles goed")


def overgang(spel):
    """level gehaald -> level 2; daarna de lont en game over"""
    toestand = ("px", "py", "tekent", "slen", "levens", "pct", "geclaimd", "score", "level", "gewonnen", "lontaan",
                "laadfout")
    spel.beelden(60)
    spel.houd(VUUR, 4)
    spel.houd(NIETS, 130)
    spel.zet("jag_aan", 0)
    doel = 2574 - 20
    spel.zet("geclaimd", doel & 0xFF, doel >> 8)          # bijna 75 %: het volgende vak haalt het
    spel.houd(LINKS, 2 * 34)                               # langs de onderrand naar links
    spel.houd(VUUR | OP, 2 * 6)
    spel.houd(LINKS, 2 * 8)
    spel.houd(NEER, 2 * 8)
    spel.houd(NIETS, 6)
    print("na het vak:", spel.lees(*toestand))
    spel.foto("onthullen")
    spel.beelden(60)
    spel.foto("level-gehaald")
    spel.houd(VUUR, 4)
    spel.houd(NIETS, 60)
    print("level 2:", spel.lees(*toestand))
    spel.foto("level-2")
    spel.zet("jag_aan", 0)
    spel.beelden(80)
    spel.zet("levens", 1)
    spel.houd(VUUR | OP, 2 * 5)                             # snijden en dan stilstaan
    spel.houd(NIETS, 70)
    print("lont:", spel.lees(*toestand))
    spel.foto("lont")
    spel.houd(NIETS, 120)
    print("na de lont:", spel.lees(*toestand))
    spel.foto("game-over")
    spel.houd(NIETS, 300)
    spel.foto("terug-op-titel")


def groot(spel):
    """vijanden stil, kern links; een snede op kolom 30 claimt de hele rechterkant: hoe lang duurt dat?"""
    spel.beelden(60)
    spel.houd(VUUR, 4)
    spel.houd(NIETS, 130)
    spel.zet("vij_aan", 1, 0, 0, 0, 0)
    spel.zet("vij_snel", 0)
    spel.zet("jag_aan", 0)
    spel.zet("vij_xlo", 20)
    spel.zet("vij_xhi", 0)
    spel.houd(LINKS, 2 * 10)
    spel.houd(VUUR | OP, 2 * 43)
    spel.invoer(NIETS)
    print("voor de laatste stap:", spel.lees("px", "py", "slen", "tekent"))
    a = spel.sym["frame"]
    voor = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a:04x}"])).get(a)
    spel.invoer(OP)
    # wacht tot het claimen klaar is: pct wordt pas aan het eind berekend
    while True:
        t = spel.lees("pct", "geclaimd")
        if t["pct"]:
            break
        time.sleep(0.05)
    na = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a:04x}"])).get(a)
    spel.invoer(NIETS)
    print(f"geclaimd: {t['geclaimd']} cellen, ongeveer {(na - voor) & 0xFF} beelden (incl. meetvertraging)")
    print(spel.lees("pct", "score", "vultijd"))
    spel.foto("grote-vulling")


def meting(spel):
    """alleen bij een build met -define METING: de TOD-stempels van snel_laden als tijden vanaf de start"""
    if "meting" not in spel.sym:
        return ""
    a = spel.sym["meting"]
    d = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a + 9:04x}"]))
    t = []
    for n in range(5):
        sec, tien = d.get(a + 2 * n, 0), d.get(a + 2 * n + 1, 0)
        t.append((sec >> 4) * 10 + (sec & 15) + (tien & 15) / 10)
    namen = ["upload", "bezig", "1e sector", "klaar"]
    uit = "  meting: " + ", ".join(f"{nm} {(t[i + 1] - t[0]) % 60:.1f}" for i, nm in enumerate(namen))
    if "vmeting" in spel.sym:
        # schijf_vooruit (bij "level gehaald"): drie KERNAL-stappen, elk net na de raster-IRQ (lijn ~251);
        # rasterlijnen van begin en eind (laag byte), en hoeveel IRQ's in een stap vielen (via de KERNAL)
        a = spel.sym["vmeting"]
        v = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a + 6:04x}"]))
        v = [v.get(a + i, 0) for i in range(7)]
        stappen = " ".join(f"{v[2 * i]}-{v[2 * i + 1]}" for i in range(3))
        uit += f"; vooruit: stappen op lijn {stappen}, {v[6]} IRQ via KERNAL"
    return uit


def laden(spel):
    """titel -> level 1: hoe lang duurt het laden, klopt de laadbuffer byte voor byte, en een foto
    tijdens en na het laden. Tijdens het laden staat de raster-IRQ uit ($d01a = 0): daaraan meten we."""
    spel.beelden(60)
    spel.invoer(VUUR)
    time.sleep(0.3)
    spel.invoer(NIETS)
    t0 = time.time()
    while irq_aan(spel) and time.time() - t0 < 10:
        time.sleep(0.05)
    t0 = time.time()
    time.sleep(1.0)
    spel.foto("tijdens-laden")
    while not irq_aan(spel) and time.time() - t0 < 90:
        time.sleep(0.05)
    print(f"laden duurde {time.time() - t0:.1f} s:", spel.lees("laadfout", "level", "levens", "geensnel"))
    # klopt de laadbuffer byte voor byte met het bestand? (in stukken van 1 KB uit de monitor)
    prg = (ROOT / "data" / "lumen" / "l1.prg").read_bytes()
    begin = prg[0] | prg[1] << 8
    d = {}
    for a in range(begin, begin + len(prg) - 2, 1024):
        d.update(c64run.dump_bytes(spel.mon.run([f"m {a:04x} {min(a + 1023, begin + len(prg) - 3):04x}"])))
    fout = [(hex(begin + i), hex(b), hex(d[begin + i])) for i, b in enumerate(prg[2:])
            if begin + i in d and d[begin + i] != b]
    mist = sum(1 for i in range(len(prg) - 2) if begin + i not in d)
    print(f"laadbuffer: {len(prg) - 2} bytes, {len(fout)} verschillen {fout[:8]}, {mist} niet uitgelezen")
    spel.beelden(150)
    spel.foto("na-laden")


def irq_aan(spel):
    """tijdens het laden staat de raster-IRQ uit ($d01a = 0)"""
    return c64run.dump_bytes(spel.mon.run(["m d01a d01a"])).get(0xD01A, 1) & 1


def ts_tabel(spel):
    a = spel.sym["ts_tabel"]
    d = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a + 15:04x}"]))
    return [d.get(a + i, 0) for i in range(16)]


def start_level(spel):
    spel.invoer(VUUR)
    time.sleep(0.3)
    spel.invoer(NIETS)


def geladen(spel, n, wat=""):
    """wacht tot het laden van Ln begint en klaar is, vergelijk de laadbuffer met het bestand"""
    t0 = time.time()
    while irq_aan(spel) and time.time() - t0 < 15:
        time.sleep(0.05)
    t0 = time.time()
    while not irq_aan(spel) and time.time() - t0 < 60:
        time.sleep(0.05)
    duur = time.time() - t0
    prg = (ROOT / "data" / "lumen" / f"l{n}.prg").read_bytes()
    begin = prg[0] | prg[1] << 8
    d = {}
    for a in range(begin, begin + len(prg) - 2, 1024):
        d.update(c64run.dump_bytes(spel.mon.run([f"m {a:04x} {min(a + 1023, begin + len(prg) - 3):04x}"])))
    fout = sum(1 for i, b in enumerate(prg[2:]) if d.get(begin + i) != b)
    t = spel.lees("laadfout", "level", "geensnel", "drive_bekend")
    print(f"L{n}{wat}: {duur:.1f} s, {len(prg) - 2} bytes, {fout} verschillen, {t}{meting(spel)}")
    return fout == 0 and t["laadfout"] == 0


def level_halen(spel, n):
    """het lopende level meteen halen (vijanden stil, bijna 75 % geclaimd); daarna laadt Ln"""
    spel.beelden(130)
    spel.zet("vij_snel", 0, 0, 0, 0, 0)
    spel.zet("vij_aan", 1, 0, 0, 0, 0)
    spel.zet("jag_aan", 0)
    spel.zet("vij_xlo", 230)
    spel.zet("vij_xhi", 0)
    spel.zet("level", n - 2)                            # na "level gehaald" wordt dit n - 1: bestand Ln
    doel = 2574 - 20
    spel.zet("geclaimd", doel & 0xFF, doel >> 8)
    spel.houd(LINKS, 2 * 34)
    spel.houd(VUUR | OP, 2 * 6)
    spel.houd(LINKS, 2 * 8)
    spel.houd(NEER, 2 * 8)
    spel.houd(NIETS, 66)


def alle(spel):
    """alle acht levels achter elkaar van de schijf: na elk laden de laadbuffer vergelijken met het
    bestand, dan het level meteen halen en door naar het volgende. Om en om de melding "level gehaald"
    met vuur overslaan of helemaal uitzitten (de 1541-motor wordt op twee momenten aangezet)."""
    spel.beelden(60)
    print(f"opstarten: {spel.lees('drive_bekend', 'geensnel')}{meting(spel)}")
    start_level(spel)
    goed = geladen(spel, 1)
    for n in range(2, AANTAL + 1):
        level_halen(spel, n)
        if n % 2:
            start_level(spel)
        goed += geladen(spel, n, " (vuur)" if n % 2 else " (gewacht)")
    print(f"{goed} van de {AANTAL} levels goed geladen")
    spel.beelden(100)
    spel.foto("laatste-level")


def terugval(spel):
    """de snellader als er iets mis is (ECHTEDRIVE=1): een verkeerde plek in ts_tabel (de 1541 moet zelf
    in de directory zoeken), een reset van de 1541 tijdens de melding "level gehaald" (de motor is dan al
    aangezet, daarna zijn code en schijf-ID weg) en een reset ervoor (schijf_vooruit vindt de code niet)"""
    spel.beelden(60)
    print(f"opstarten: {spel.lees('drive_bekend', 'geensnel')} tabel {ts_tabel(spel)}")
    start_level(spel)
    goed = geladen(spel, 1, " (gewoon)")
    level_halen(spel, 2)
    spel.mon.run([f"> {spel.sym['ts_tabel'] + 2:04x} 12 00"])   # L2 op 18/0: de BAM, geen levelbestand
    start_level(spel)
    goed += geladen(spel, 2, " (tabel fout)")
    print(f"   tabel nu {ts_tabel(spel)}")
    level_halen(spel, 3)
    spel.mon.run(["reset 8"])
    time.sleep(3)
    start_level(spel)
    goed += geladen(spel, 3, " (1541 gereset tijdens de melding)")
    spel.beelden(60)
    spel.mon.run(["reset 8"])
    time.sleep(3)
    level_halen(spel, 4)
    print(f"   na schijf_vooruit: {spel.lees('drive_bekend')}")
    goed += geladen(spel, 4, " (1541 gereset voor de melding, uitgezeten)")
    level_halen(spel, 5)
    start_level(spel)
    goed += geladen(spel, 5, " (gewoon)")
    print(f"{goed} van de 5 levels goed geladen")


# ---- het scherm beeldpunt voor beeldpunt nalezen (scenario spoor) --------------------------------------
VELD, KUNST, BITMAP, SCHERM, KLEURRAM, KOPIE = 0x8150, 0xA000, 0xE000, 0xC000, 0xD800, 0x7A00   # src/kaart.asm
KW, KH, OPEN, BEZET, SPOOR, WIT = 80, 46, 0, 1, 2, 1


def _lab():
    """de Lab-waarden zoals src/veld.asm ze heeft (zelfde afronding als Kick Assembler)"""
    tekst = (ROOT / "src" / "veld.asm").read_text()
    return [[float(x) for x in re.search(rf"\.var lab{k} = List\(\)\.add\(([^)]*)\)", tekst).group(1).split(",")]
            for k in "LAB"]


LAB = None


def afstand(k1, k2):
    """zelfde afstand als de tabel `afstand` in src/veld.asm (Kick rondt .5 naar boven af)"""
    global LAB
    LAB = LAB or _lab()
    dl, da, db = (LAB[i][k1] - LAB[i][k2] for i in range(3))
    return min(255, math.floor((dl * dl + 0.6 * da * da + 0.6 * db * db) ** 0.5 + 0.5))


def geheugen(spel):
    """bitmap, beeld, scherm-RAM, kleur-RAM, kleurkopie en veld in één stop van de C64"""
    cmds = []
    for a, n in ((BITMAP, 23 * 320), (KUNST, 23 * 320), (SCHERM, 920), (KLEURRAM, 920), (KOPIE, 920),
                 (VELD, KW * KH)):
        for b in range(a, a + n, 1024):
            cmds.append(f"m {b:04x} {min(b + 1023, a + n - 1):04x}")
    d = c64run.dump_bytes(spel.mon.run(cmds))
    return lambda a: d[a]


def controle(m, wat):
    """elke cel: licht = het beeld, donker = zwart, lijn = wit. Waar de lijn door een vakje loopt, tonen
    lichte beeldpunten met code %11 wit of de naaste andere kleur van dat vakje, wat het dichtst bij ligt
    (vervanger in src/veld.asm)."""
    fout = {"wit": 0, "anders": 0, "donker": 0, "lijn": 0}
    benaderd = witgelaten = mogelijk = 0
    for r in range(KH):
        for c in range(KW):
            st = m(VELD + r * KW + c)
            v = (r // 2) * 40 + c // 2
            sch, kl, kk = m(SCHERM + v), m(KLEURRAM + v) & 15, m(KOPIE + v) & 15
            kleuren = [0, sch >> 4, sch & 15]
            for y in range(4):
                a = (r // 2) * 320 + (r & 1) * 4 + (c // 2) * 8 + y
                bt, bk = m(BITMAP + a), m(KUNST + a)
                for x in range(2):
                    sh = 6 - 2 * ((c & 1) * 2 + x)
                    code, kcode = bt >> sh & 3, bk >> sh & 3
                    getoond = (kleuren + [kl])[code]
                    if st == BEZET:
                        verwacht = (kleuren + [kk])[kcode]
                        onder_lijn = kcode == 3 and kl == WIT and kk != WIT
                        if onder_lijn:
                            mogelijk += 1
                            keus = min(range(4), key=lambda i: ([afstand(kk, WIT)] +
                                                                [afstand(kk, k) for k in kleuren])[i])
                            if keus == 0 and code == 3:
                                witgelaten += 1
                                continue
                            if keus > 0 and code == keus - 1:
                                benaderd += 1
                                continue
                        if getoond == verwacht:
                            continue
                        fout["wit" if getoond == WIT else "anders"] += 1
                    elif st == OPEN and getoond != 0:
                        fout["donker"] += 1
                    elif st == SPOOR and getoond != WIT:
                        fout["lijn"] += 1
    goed = not any(fout.values())
    print(f"{wat}: {'goed' if goed else 'FOUT'}, fouten {fout}; onder de lijn {benaderd} benaderd,"
          f" {witgelaten} wit gelaten (zonder deze keus {mogelijk} wit)")
    return goed


def tot(spel, naam, waarde, s=10):
    t0 = time.time()
    while spel.lees(naam)[naam] != waarde and time.time() - t0 < s:
        pass
    return spel.lees(naam)[naam] == waarde


def stappen(spel, invoer, n, daarna=NIETS):
    """precies n stappen met `invoer`, dan `daarna`: de C64 stopt (monitor) elke keer dat de speler
    verplaatst; bij de n-de stop wordt de invoer al omgezet, die stap zelf gebeurt nog"""
    t = spel.sym["testinv"]
    spel.mon.run([f"> {t:04x} {invoer:02x}"] + [f"until {spel.sym['verplaats']:04x}"] * n +
                 [f"> {t:04x} {daarna:02x}"])


def spoor(spel, level=1):
    """de snijlijn naast lichte cellen: die delen hun vakjes met de lijn en mogen niet wit worden, behalve
    waar wit het dichtst bij de beeldkleur ligt. Eerst langs de onderrand en de linkerrand (daarna wist de
    lont de lijn), dan een vak en een lijn die op de rand sluit, dan de linkerhelft claimen en een lijn
    pal naast dat stuk beeld. Na elke stap moet elk beeldpunt kloppen."""
    spel.beelden(60)
    start_level(spel)
    if level > 1:
        geladen(spel, 1)
        level_halen(spel, level)
        geladen(spel, level)
    spel.houd(NIETS, 130)
    vijanden_stil(spel)
    spel.beelden(2)
    print("start:", spel.lees("level", "px", "py", "slen", "geclaimd"))
    goed = controle(geheugen(spel), "voor het snijden")
    stappen(spel, VUUR | OP, 1)                        # (40, 44)
    stappen(spel, LINKS, 39)                           # (1, 44)
    stappen(spel, OP, 24)                              # (1, 20)
    spel.beelden(4)
    print("lijn:", spel.lees("px", "py", "slen", "tekent"))
    goed += controle(geheugen(spel), "lijn langs de rand")
    spel.foto("lijn-langs-rand")
    spel.beelden(60)
    tot(spel, "slen", 0, 30)
    spel.houd(NIETS, 120)
    print("na de lont:", spel.lees("px", "py", "slen", "levens"))
    goed += controle(geheugen(spel), "lijn gewist")
    stappen(spel, RECHTS, 4)                           # langs de rand naar (44, 45)
    stappen(spel, VUUR | OP, 10)
    stappen(spel, RECHTS, 10)
    stappen(spel, NEER, 10)                            # (54, 45): vak dicht
    spel.houd(NIETS, 60)
    print("vak geclaimd:", spel.lees("px", "py", "slen", "geclaimd", "pct"))
    goed += controle(geheugen(spel), "vak geclaimd")
    stappen(spel, RECHTS, 2)                           # (56, 45)
    stappen(spel, VUUR | OP, 1)
    stappen(spel, RECHTS, 10)
    stappen(spel, NEER, 1)                             # terug op de rand: alleen de lijn wordt licht
    spel.houd(NIETS, 30)
    print("op de rand gesloten:", spel.lees("px", "py", "slen", "geclaimd", "pct"))
    goed += controle(geheugen(spel), "lijn op de rand gesloten")
    stappen(spel, RECHTS, 13)                          # (79, 45)
    stappen(spel, OP, 45)                              # (79, 0)
    stappen(spel, LINKS, 47)                           # (32, 0)
    stappen(spel, VUUR | NEER, 45)                     # (32, 45): de linkerhelft wordt licht
    spel.houd(NIETS, 90)
    print("linkerhelft:", spel.lees("px", "py", "slen", "geclaimd", "pct"))
    goed += controle(geheugen(spel), "linkerhelft geclaimd")
    stappen(spel, OP, 45)                              # langs de nieuwe rand naar (32, 0)
    stappen(spel, RECHTS, 1)                           # (33, 0)
    stappen(spel, VUUR | NEER, 44)                     # (33, 44): kolom 33 deelt de vakjes met kolom 32
    spel.beelden(4)
    print("lijn naast het beeld:", spel.lees("px", "py", "slen", "tekent"))
    goed += controle(geheugen(spel), "lijn naast het beeld")
    spel.foto("lijn-naast-beeld")
    stappen(spel, NEER, 1)                             # (33, 45): sluiten
    spel.houd(NIETS, 30)
    print("gesloten:", spel.lees("px", "py", "slen", "geclaimd", "pct"))
    goed += controle(geheugen(spel), "lijn naast het beeld gesloten")
    spel.foto("gesloten")
    print(f"{goed} van de 8 controles goed")


def vijanden_stil(spel):
    """de kern stil rechts (kolom 57-67, rij 15-24), vonken uit"""
    spel.zet("vij_snel", 0, 0, 0, 0, 0)
    spel.zet("vij_aan", 1, 0, 0, 0, 0)
    spel.zet("jag_aan", 0)
    spel.zet("vij_xlo", 230)
    spel.zet("vij_xhi", 0)
    spel.zet("vij_y", 60)


# ---- de jager (scenario jager) -----------------------------------------------------------------------
VRIJ = 6                                               # src/jager.asm


def veld(spel):
    cmds = [f"m {b:04x} {min(b + 1023, VELD + KW * KH - 1):04x}" for b in range(VELD, VELD + KW * KH, 1024)]
    d = c64run.dump_bytes(spel.mon.run(cmds))
    return lambda c, r: d[VELD + r * KW + c] if 0 <= c < KW and 0 <= r < KH else BEZET


def is_rand(v, c, r):
    return v(c, r) == BEZET and any(v(c + dx, r + dy) == OPEN for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                                    if dx or dy)


def jager_pos(spel):
    t = spel.lees("jag_aan", "jx", "jy", "jsnel")
    return t["jx"], t["jy"]


def jager_volg(spel, n, tot_dood=False):
    """volg de jager n stappen (de C64 stopt telkens vlak voor jager_naar); elke plek moet een randcel zijn
    en naast de vorige liggen. Met tot_dood: stop zodra hij de speler heeft (levens omlaag)."""
    v = veld(spel)
    a, naar = spel.sym["jx"], spel.sym["jager_naar"]
    levens = spel.lees("levens")["levens"]
    plekken, fout, gedaan = [], [], 0
    while gedaan < n:
        uit = spel.mon.run([c for _ in range(10) for c in (f"until {naar:04x}", f"m {a:04x} {a + 1:04x}")])
        for m in re.finditer(rf">C:{a:04x}\s+([0-9a-f]{{2}})\s+([0-9a-f]{{2}})", uit):
            plekken.append((int(m.group(1), 16), int(m.group(2), 16)))
        gedaan += 10
        if tot_dood and spel.lees("levens")["levens"] < levens:
            break
    for i, (c, r) in enumerate(plekken):
        if i and abs(c - plekken[i - 1][0]) + abs(r - plekken[i - 1][1]) > 1:
            if tot_dood:                               # gesprongen na de vangst: daar houdt het pad op
                return plekken[:i], fout, plekken[i]
            fout.append(f"sprong {plekken[i - 1]} -> {c},{r}")
        if not is_rand(v, c, r):
            fout.append(f"geen rand {c},{r}")
    return plekken, fout, None


def cycli_van(spel, routine, aanroeper, invoer=None):
    """C64-cycli van `routine`, gemeten van zijn begin tot de terugkeer in `aanroeper` (de instructie na
    jsr routine), met de stopwatch van de monitor. Met invoer: eerst nog één stap van de speler."""
    a, r = spel.sym[aanroeper], spel.sym[routine]
    code = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a + 255:04x}"]))
    terug = next(x + 3 for x in range(a, a + 253) if [code[x], code[x + 1], code[x + 2]] == [0x20, r & 255, r >> 8])
    t = spel.sym["testinv"]
    voor = [f"> {t:04x} {invoer:02x}", f"until {spel.sym['verplaats']:04x}", f"> {t:04x} {NIETS:02x}"] if invoer else []
    uit = spel.mon.run(voor + [f"until {r:04x}", "sw reset", f"until {terug:04x}", "sw"])
    regels = [x for x in uit.splitlines() if re.search(r"\d", x)]
    getal = re.findall(r"\d+", regels[-1].replace(",", "").replace(".", "")) if regels else []
    print(f"   (stopwatch: {regels[-1].strip() if regels else '?'})")
    return int(max(getal, key=len)) if getal else 0


def verste(v, px, py):
    """zoals jager_zoek met jver = $ff: de randcel het verst van de speler (eerste bij gelijk)"""
    best, plek = 0xFF, None
    for r in range(KH):
        for c in range(KW):
            if v(c, r) != BEZET:
                continue
            d = abs(c - px) + abs(r - py)
            if d ^ 0xFF < best and d >= VRIJ and is_rand(v, c, r):
                best, plek = d ^ 0xFF, (c, r)
    return plek


def jager(spel):
    """de jager over de rand. 1. Hij jaagt op de speler die stilstaat: elke stap op een randcel, naast
    de vorige, tot hij hem heeft; dan staat de speler nog op zijn plek en springt de jager naar de
    verste randcel. 2. Een vak dat zijn stuk rand opslokt: hij springt naar de dichtstbijzijnde randcel
    van de lijn. 3. De speler loopt zelf tegen hem aan. 4. Verder over de nieuwe rand, met hoeken.
    5. Het zoeken na een leven kwijt als het veld grotendeels licht is: hoe lang, en de goede plek?"""
    spel.beelden(60)
    start_level(spel)
    spel.houd(NIETS, 130)
    vijanden_stil(spel)
    spel.zet("jag_aan", 1)
    goed = 0
    t = spel.lees("px", "py", "levens", "jsnel", "jr")
    print("start:", t, "jager op", jager_pos(spel))
    plekken, fout, weg = jager_volg(spel, 200, tot_dood=True)
    na = spel.lees("px", "py", "levens", "dood")
    print(f"1. {len(plekken)} stappen van {plekken[0]} tot {plekken[-1]}; fouten {fout[:5]}; daarna {na}")
    spel.foto("jager-heeft-je")
    spel.houd(NIETS, 60)
    verwacht = verste(veld(spel), t["px"], t["py"])
    na = spel.lees("px", "py", "levens")
    ok = not fout and na["levens"] == t["levens"] - 1 and (na["px"], na["py"]) == (t["px"], t["py"])
    print(f"   na een leven kwijt: speler {na['px']},{na['py']}, jager naar {weg} (verwacht {verwacht})")
    goed += ok and weg == verwacht
    print(f"   {'goed' if ok and weg == verwacht else 'FOUT'}")
    # 2. jager stil op de linkerrand; een vak linksonder (kolom 1-9, rij 11-44) maakt daar alles licht
    spel.zet("levens", 9)
    spel.zet("jsnel", 0)
    spel.zet("jx", 0, 20)
    stappen(spel, LINKS, 30)                           # (10, 45)
    stappen(spel, VUUR | OP, 35)                       # (10, 10)
    stappen(spel, LINKS, 9)                            # (1, 10)
    c1 = cycli_van(spel, "jager_na_claim", "sluit_spoor", LINKS)   # de stap naar (0, 10): dicht
    spel.houd(NIETS, 60)
    v = veld(spel)
    pos = jager_pos(spel)
    t = spel.lees("px", "py", "pct")
    ok = pos == (10, 20) and is_rand(v, *pos)
    print(f"2. vak geclaimd {t}: jager van (0, 20) naar {pos}, randcel {is_rand(v, *pos)}"
          f" (verwacht (10, 20)): {'goed' if ok else 'FOUT'}; jager_na_claim {c1} cycli voor 44 lijncellen")
    goed += ok
    spel.foto("jager-na-vak")
    # 3. de speler loopt tegen de stilstaande jager aan: jager op (0, 7), de speler omhoog langs de rand
    spel.zet("jx", 0, 7)
    stappen(spel, OP, 2)                               # (0, 8)
    l0 = spel.lees("levens")["levens"]
    stappen(spel, OP, 1)                               # (0, 7): daar staat hij
    spel.houd(NIETS, 150)
    t = spel.lees("px", "py", "levens")
    ok = t["levens"] == l0 - 1
    print(f"3. tegen de jager aan gelopen: {t}, levens {l0} -> {t['levens']}, jager nu {jager_pos(spel)}:"
          f" {'goed' if ok else 'FOUT'}")
    goed += ok
    # 4. verder over de rand, zo snel als de speler; de kortste weg naar hem is 117 stappen
    spel.zet("jsnel", 8)
    plekken, fout, _ = jager_volg(spel, 100)
    hoeken = sum(1 for i in range(1, len(plekken) - 1)
                 if (plekken[i][0] - plekken[i - 1][0], plekken[i][1] - plekken[i - 1][1]) !=
                 (plekken[i + 1][0] - plekken[i][0], plekken[i + 1][1] - plekken[i][1]))
    t = spel.lees("levens", "px", "py")
    ok = not fout
    print(f"4. {len(plekken)} stappen, {hoeken} bochten, fouten {fout[:5]}, {t}: {'goed' if ok else 'FOUT'}")
    goed += ok
    spel.foto("jager-onderweg")
    # 5. hoe lang zoekt jager_zoek als het veld grotendeels licht is? Linkerkant claimen (kern rechts),
    # dan een leven kwijt laten gaan (dood = 1) en de C64 tellen van jager_zoek tot zijn rts
    spel.zet("jsnel", 0)
    spel.zet("jx", 79, 30)
    stappen(spel, OP, 7)                               # (0, 0)
    stappen(spel, RECHTS, 45)                          # (45, 0)
    stappen(spel, VUUR | NEER, 45)                     # (45, 45): links van kolom 45 wordt licht
    spel.houd(NIETS, 90)
    t = spel.lees("px", "py", "pct", "levens")
    spel.zet("dood", 1)
    cycli = [cycli_van(spel, "jager_weg", "doodgaan")]
    spel.houd(NIETS, 150)
    pos, verwacht = jager_pos(spel), verste(veld(spel), t["px"], t["py"])
    ok = pos == verwacht
    print(f"5. {t['pct']} % licht: jager_zoek {cycli[0]} cycli = {cycli[0] / 19656:.1f} beelden; jager naar {pos}"
          f" (verwacht {verwacht}): {'goed' if ok else 'FOUT'}")
    goed += ok
    print(f"{goed} van de 5 controles goed")


AANTAL = 8


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--uit", default=str(ROOT / "build" / "test"))
    ap.add_argument("--level", type=int, default=1, help="scenario spoor: op dit level (1-8)")
    ap.add_argument("--scenario", default="standaard", choices=["standaard", "overgang", "groot", "laden", "alle", "terugval", "spoor",
                                                         "jager"])
    a = ap.parse_args()
    spel = Spel(a.uit)
    try:
        {"standaard": standaard, "overgang": overgang, "groot": groot, "laden": laden, "alle": alle,
         "terugval": terugval, "spoor": lambda s: spoor(s, a.level), "jager": jager}[a.scenario](spel)
    finally:
        spel.stop()


if __name__ == "__main__":
    main()
