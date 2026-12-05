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


def standaard(spel):
    toestand = ("px", "py", "tekent", "slen", "levens", "pct", "geclaimd", "score", "dood", "gewonnen", "laadfout")
    spel.beelden(60)
    spel.foto("titel")
    spel.houd(VUUR, 4)
    spel.houd(NIETS, 20)
    spel.foto("klaar-voor-start")
    spel.beelden(110)
    print("start:", spel.lees(*toestand))
    # een vak links onderin: omhoog, links, omlaag (de kern start in het midden)
    spel.houd(VUUR | OP, 2 * 12)
    print("na omhoog:", spel.lees(*toestand))
    spel.houd(LINKS, 2 * 16)
    print("na links:", spel.lees(*toestand))
    spel.foto("snijden")
    spel.houd(NEER, 2 * 14)
    spel.houd(NIETS, 10)
    print("na omlaag:", spel.lees(*toestand))
    spel.foto("geclaimd")
    # langs de rand naar rechts en een tweede vak rechts
    spel.houd(RECHTS, 2 * 34)
    spel.houd(VUUR | OP, 2 * 14)
    spel.houd(RECHTS, 2 * 18)
    spel.houd(NEER, 2 * 16)
    spel.houd(NIETS, 10)
    print("tweede vak:", spel.lees(*toestand))
    spel.foto("tweede-vak")
    # stilstaan tijdens het snijden: de lont moet branden
    spel.houd(VUUR | OP, 2 * 6)
    spel.houd(NIETS, 40)
    spel.foto("lont")
    spel.houd(NIETS, 150)
    print("na lont:", spel.lees(*toestand))
    spel.foto("na-lont")


def overgang(spel):
    """level gehaald -> level 2; daarna de lont en game over"""
    toestand = ("px", "py", "tekent", "slen", "levens", "pct", "geclaimd", "score", "level", "gewonnen", "lontaan",
                "laadfout")
    spel.beelden(60)
    spel.houd(VUUR, 4)
    spel.houd(NIETS, 130)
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
    spel.zet("vij_aan", 1, 0, 0, 0, 0, 0)
    spel.zet("vij_snel", 0)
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


def laden(spel):
    """titel -> level 1: een foto tijdens het laden (met ECHTEDRIVE=1 duurt dat lang genoeg) en daarna.
    Tijdens het laden staat de IRQ uit, dus de beeldteller staat stil: hier wachten we op de klok."""
    spel.beelden(60)
    spel.invoer(VUUR)
    time.sleep(0.3)
    spel.invoer(NIETS)
    time.sleep(1.5)
    spel.foto("tijdens-laden")
    a = spel.sym["frame"]
    start = time.time()
    vorige = None
    while time.time() - start < 90:
        time.sleep(1.0)
        nu = c64run.dump_bytes(spel.mon.run([f"m {a:04x} {a:04x}"])).get(a)
        if vorige is not None and nu != vorige:
            break
        vorige = nu
    print(f"laden klaar na ongeveer {time.time() - start + 1.8:.0f} s:", spel.lees("laadfout", "level", "levens"))
    spel.beelden(150)
    spel.foto("na-laden")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--uit", default=str(ROOT / "build" / "test"))
    ap.add_argument("--scenario", default="standaard", choices=["standaard", "overgang", "groot", "laden"])
    a = ap.parse_args()
    spel = Spel(a.uit)
    try:
        {"standaard": standaard, "overgang": overgang, "groot": groot, "laden": laden}[a.scenario](spel)
    finally:
        spel.stop()


if __name__ == "__main__":
    main()
